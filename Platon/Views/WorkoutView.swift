import SwiftUI
import SwiftData
import UIKit
import ImageIO
import TipKit

// MARK: - Week schedule
//
// The week is read from the ACTIVE TrainingProgram (persisted), so
// workouts are created once and saved — never rebuilt from scratch
// each week. A day's template exercises ride along in the plan so
// opening the workout preloads them. With no program, days fall
// back to recorded sessions (Sunday rest), exactly as before.

/// Patch 730: where a schedule day's assignment came
/// from, decided once in `buildWeekIfNeeded` (and kept
/// current by the in-place override paths below).
/// Display only: nothing persists it and no scheduling
/// logic reads it — the schedule row's quiet
/// "This week only" chip is its only consumer.
enum WeekDayPlanSource {
    /// The active program's repeating template, as
    /// written (or a plain empty/rest fallback day with
    /// nothing to label).
    case template
    /// A date-scoped override that diverges from the
    /// template for that weekday: a replaces-template
    /// record (drag reorder), a day-only name, day-only
    /// exercises, or a date-scoped superset-link
    /// override. An override that happens to match the
    /// template exactly reads `.template` — there is
    /// nothing to warn about.
    case thisWeekOnly
    /// No program day for the weekday, so the row's
    /// name comes from the recorded session that day.
    case recorded
}

struct WeekDayPlan: Identifiable {
    let id = UUID()
    var date: Date
    var workoutName: String
    var isRest: Bool
    var exercises: [ProgramExercise] = []
    /// Patch 730: see `WeekDayPlanSource`. Defaults to
    /// `.template` so drafts/copies that only move an
    /// assignment around keep compiling unchanged;
    /// `buildWeekIfNeeded` always sets it explicitly.
    var source: WeekDayPlanSource = .template
}

/// Patch 679: whole weeks from the current week to a
/// picked day's week (0 = current, negative = past),
/// capped at the current week — the Dashboard 654
/// jump maths, shared by the Workout pager and its
/// Dashboard hand-off. File scope so tests can pin it.
func workoutWeekOffset(pickedDay: Date, today: Date, weekStart: WeekStart) -> Int {
    let calendar = Calendar.current
    let pickedWeek = calendar.startOfWeek(for: pickedDay, weekStart: weekStart)
    let thisWeek = calendar.startOfWeek(for: today, weekStart: weekStart)
    let days = calendar.dateComponents([.day], from: thisWeek, to: pickedWeek).day ?? 0
    return min(0, days / 7)
}

/// Patch 481 (mockup 3A): the schedule row shows the workout
/// name only — "Pull A", not "Pull A (Back, Shoulder &
/// Biceps)". Display only; the stored name is untouched and
/// still titles the preview and recorded sessions.
func scheduleDisplayName(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let paren = trimmed.range(of: " (") else { return trimmed }
    let head = String(trimmed[..<paren.lowerBound])
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return head.isEmpty ? trimmed : head
}

// MARK: - Superset grouping persists to the program (Patch 385)
//
// Creating a superset in a live (or recorded) workout used to
// live only in that session: next week the same workout
// opened ungrouped and the superset had to be recreated.
// The program day already carries the same forward links
// (`ProgramExercise.isSupersetWithNext`, Patch 99.6) and the
// preview/day-editor grouping already wrote them — only the
// live/recorded grouping never did. These helpers close
// that gap: grouping (or ungrouping) writes through to the
// active program's matching day — or the matching accessory
// routine — in the same checked save, so the grouping is
// simply there next week. Members with no program row
// (added live, swapped in, day-only additions) cannot be
// written into the repeating program and stay session-only.

/// Program rows carrying the live grouping (see
/// `ExerciseReorder.groupedProgram`). Member set counts pad
/// to the group's round count — the plan-grouping rule
/// (Patch 248) — only when the grouping actually changes
/// the rows, so an unchanged finish never re-pads sets the
/// day editor deliberately set unequal.
func supersetSyncedProgramExercises(
    _ rows: [ProgramExercise], live: [LoggedExercise]
) -> [ProgramExercise] {
    let result = ExerciseReorder.groupedProgram(
        programIds: rows.map(\.exerciseId),
        programLinked: rows.map(\.isSupersetWithNext),
        liveIds: live.map(\.exerciseId),
        liveLinked: live.map(\.isSupersetWithNext))
    var synced = result.order.enumerated().map { position, oldIndex in
        var row = rows[oldIndex]
        row.isSupersetWithNext = result.linked[position]
        return row
    }
    if synced != rows {
        for group in result.groups {
            let rounds = group.map { synced[$0].sets }.max() ?? 0
            for position in group { synced[position].sets = rounds }
        }
    }
    return synced
}

/// Patch 650: a fresh live template's superset members
/// seed equal rounds. Patch 674: the mesocycle cuts
/// ride the same seeding — equalize to rounds first,
/// then deload/readiness cut the rounds (see
/// `ExerciseReorder.seededSetCounts`) — on every
/// fresh-seed surface, so an accessory routine, a
/// repeat, or a second workout in a deload week seeds
/// the cut count the program day already seeded, not
/// the full count. Rows are fresh templates (blank
/// sets), so trimming to the seeded count loses
/// nothing; recorded sessions are never passed here.
func seededSupersetTemplate(
    _ rows: [LoggedExercise],
    deloadSetsPct: Double?, readinessCut: Bool
) -> [LoggedExercise] {
    let counts = ExerciseReorder.seededSetCounts(
        linkedWithNext: rows.map(\.isSupersetWithNext),
        setCounts: rows.map { $0.sets.count },
        deloadSetsPct: deloadSetsPct,
        readinessCut: readinessCut)
    return rows.enumerated().map { index, row in
        var row = row
        while row.sets.count < counts[index] { row.sets.append(LoggedSet()) }
        while row.sets.count > counts[index] { row.sets.removeLast() }
        return row
    }
}

/// Write the live grouping into the program day matching
/// `date`'s weekday + `workoutName` (the name guard keeps a
/// day-only or renamed workout from writing into the wrong
/// repeating day; a rest day never takes it). No change =
/// no save, so finishing an already-grouped workout is
/// silent.
func persistSupersetGroupingToProgram(
    _ program: TrainingProgram?, date: Date, workoutName: String,
    live: [LoggedExercise], context: ModelContext,
    originatingWeekday: Int? = nil
) {
    guard let program else { return }
    let weekday = originatingWeekday
        ?? Calendar.current.component(.weekday, from: date)
    var days = program.days
    guard let index = days.firstIndex(where: {
        $0.weekday == weekday
            && ExerciseReorder.programDayMatches(
                dayWeekday: $0.weekday, dayName: $0.workoutName,
                isRest: $0.isRest, workoutName: workoutName,
                originatingWeekday: originatingWeekday)
    }) else { return }
    let synced = supersetSyncedProgramExercises(days[index].exercises, live: live)
    guard synced != days[index].exercises else { return }
    days[index].exercises = synced
    program.days = days
    context.platonSaveChecked()
}

/// Accessory counterpart: the routine matching the live
/// workout's name carries the grouping to its next launch.
func persistSupersetGroupingToAccessoryRoutine(
    _ program: TrainingProgram?, workoutName: String,
    live: [LoggedExercise], context: ModelContext
) {
    guard let program else { return }
    var routines = program.accessoryRoutines
    guard let index = routines.firstIndex(where: { $0.name == workoutName }) else { return }
    let synced = supersetSyncedProgramExercises(routines[index].exercises, live: live)
    guard synced != routines[index].exercises else { return }
    routines[index].exercises = synced
    program.accessoryRoutines = routines
    context.platonSaveChecked()
}

/// Ungrouping persists too: clear the claimed program row's
/// forward link and the link into it (the live
/// `removeFromSuperset` rule over program rows), leaving
/// the rest of its group grouped.
func persistSupersetUngroupToProgram(
    _ program: TrainingProgram?, date: Date, workoutName: String,
    live: [LoggedExercise], liveIndex: Int, isAccessory: Bool,
    context: ModelContext, originatingWeekday: Int? = nil
) {
    guard let program, live.indices.contains(liveIndex) else { return }
    func ungrouped(_ rows: [ProgramExercise]) -> [ProgramExercise]? {
        let claims = ExerciseReorder.claimedProgramIndices(
            programIds: rows.map(\.exerciseId), liveIds: live.map(\.exerciseId))
        guard let claimed = claims[liveIndex] else { return nil }
        var result = rows
        result[claimed].isSupersetWithNext = false
        if claimed > 0 { result[claimed - 1].isSupersetWithNext = false }
        return result == rows ? nil : result
    }
    if isAccessory {
        var routines = program.accessoryRoutines
        guard let index = routines.firstIndex(where: { $0.name == workoutName }),
              let synced = ungrouped(routines[index].exercises) else { return }
        routines[index].exercises = synced
        program.accessoryRoutines = routines
        context.platonSaveChecked()
        return
    }
    let weekday = originatingWeekday
        ?? Calendar.current.component(.weekday, from: date)
    var days = program.days
    guard let index = days.firstIndex(where: {
        $0.weekday == weekday
            && ExerciseReorder.programDayMatches(
                dayWeekday: $0.weekday, dayName: $0.workoutName,
                isRest: $0.isRest, workoutName: workoutName,
                originatingWeekday: originatingWeekday)
    }), let synced = ungrouped(days[index].exercises) else { return }
    days[index].exercises = synced
    program.days = days
    context.platonSaveChecked()
}

struct WorkoutView: View {
    @Environment(\.modelContext) private var modelContext
    // Patch 265: fetchLimit 1 — this tab only reads
    // `profiles.first` (the singleton profile), so the query
    // never needs more than one row and edits to any stray
    // duplicate row no longer invalidate the tab.
    @Query(WorkoutView.profileProbeDescriptor) private var profiles: [Profile]

    private static var profileProbeDescriptor: FetchDescriptor<Profile> {
        var descriptor = FetchDescriptor<Profile>()
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    /// Patch 99.11: day-only exercise additions, merged into
    /// each date's plan at build (see `buildWeekIfNeeded`).
    @Query private var dayAdditions: [DayPlanAddition]
    /// Patch 100: day-only workout names, keyed by date (the
    /// Add Workout pick / +New builder name store). The
    /// `DayPlanName` model and its Schema entry are added by
    /// another agent (see the Patch 100 report).
    @Query private var dayNames: [DayPlanName]

    /// Patch 712: value signature of the date-keyed name
    /// records, for the week-rebuild `onChange` in
    /// `scheduleChainStage4`. Computed here, outside the
    /// staged modifier chain, so the chain type-checks a
    /// plain `[String]` (Patch 549).
    private var dayNamesSignature: [String] {
        dayNames.map {
            "\($0.date.timeIntervalSince1970)|\($0.name)|\($0.replacesTemplate ?? false)|\($0.isRestOverride ?? false)"
        }
    }

    @State private var weekPlans: [WeekDayPlan] = []
    @State private var builtWeekStart: Date?
    @State private var expandedDay: Date?
    @State private var showAddActivity = false
    @State private var addActivityDay: Date = Date()
    /// Patch 134 (F66): the log being edited, or nil when the
    /// Add Activity form opens for a new log. Cleared whenever
    /// the form dismisses.
    @State private var editingActivity: ActivityLog?
    /// Patch 718: activity awaiting delete confirmation
    /// from the row's press-and-hold menu.
    @State private var activityPendingDelete: ActivityLog?
    @State private var showLiveWorkout = false
    /// Patch 84 (W-56): every-4th-completion Quick Optimization
    /// check-in, gated at START per the reference (`woStartBtn`
    /// → `qoDue` → `openQO` before the live session). The sheet
    /// presents first; Start Workout defers the start until the
    /// sheet dismisses (see `qoPendingStartDate`).
    @State private var qoCheckInDate: Date?
    @State private var qoCheckInRows: [OptimizationRow] = []
    @State private var qoCheckInBuildingCount: Int = 0
    @State private var qoPendingStartDate: Date?
    @State private var liveWorkoutName = ""
    @State private var liveIsAccessory = false
    /// Patch 505: the program weekday the live template was
    /// built from (nil for accessory / unknown origin), so
    /// superset grouping can save for future sessions even
    /// when a day-only name renames the workout for one
    /// date and the name no longer matches the program day.
    @State private var liveProgramWeekday: Int?
    /// Patch 543: see LiveWorkoutView.suppressSaveScopeAsk.
    @State private var liveSuppressSaveScope = false
    @State private var liveWorkoutDate: Date = Date()
    @State private var liveWorkoutTemplate: [LoggedExercise] = []
    @State private var liveSessionToReview: WorkoutSession?
    /// Patch 183: the snapshot a resumed workout opens from
    /// (nil = fresh start). Cleared when the live cover
    /// dismisses.
    @State private var liveResumeSnapshot: InProgressWorkoutSnapshot?
    /// Patch 183.3 (F124): the fresh workout held while the
    /// overwrite warning is up (name + date + template, the
    /// exact values the fresh branch was about to assign).
    /// Nil = no start is pending. The stored snapshot is
    /// read live from `inProgressSnapshot` when the dialog
    /// acts, so no snapshot is duplicated here.
    @State private var pendingOverwriteWorkout: (name: String, date: Date, template: [LoggedExercise], isAccessory: Bool, programWeekday: Int?, suppressSaveScope: Bool)?
    /// Patch 183.3 (F124): whether the overwrite warning is
    /// up. Cleared, with the pending open, on every dismiss
    /// path (Resume / Discard / Cancel / scrim / X).
    @State private var showOverwriteWarning = false
    /// Patch 183: the saved in-progress workout, if any (JSON
    /// string; "" = none). Shared with the live view, which
    /// writes it as the user edits; this tab reads it for the
    /// resume bar.
    @AppStorage("platon.inProgressWorkout.v1") private var inProgressWorkoutJSON = ""
    /// Patch 261: decoded-snapshot cache keyed by the exact
    /// stored JSON (reference box: filling it during render
    /// must not invalidate the view — same memo-box pattern as
    /// DashboardView's task-days memo).
    @State private var inProgressSnapshotCache = InProgressSnapshotCache()
    /// Patch 512: schedule PR-count memo (see
    /// `weekPRCounts`) — same reference-box pattern.
    @State private var weekPRCountsCache = WeekPRCountsCache()
    /// Date of the day whose workout preview is pushed (Patch 68).
    /// Nil = no preview. Set by "Open workout" / "Review"; cleared
    /// when the live workout it started is dismissed.
    @State private var previewDate: Date?
    @State private var showLibrary = false
    @State private var swapDay: WeekDayPlan?
    /// Patch 264: day held while the Delete Workout
    /// confirmation is up (nil = no confirmation). Delete used
    /// to fire on the menu tap itself, one mis-tap from wiping
    /// the day's session, template, and snapshot.
    @State private var pendingDeletePlan: WeekDayPlan?
    /// Date the Add Workout menu sheet (Patch 100) is open
    /// for: the menu/builder reads this date and never picks
    /// one silently. Set by the rest-day "Add workout"
    /// action; the sheet below presents
    /// `AddWorkoutMenuView` from it.
    @State private var addWorkoutMenuDate: Date?
    /// Date to start after the Add Workout sheet dismisses
    /// (builder Start): deferred so the sheet is gone before
    /// the live cover presents (see the sheet's onDismiss).
    @State private var pendingMenuStartDate: Date?
    /// Patch 547: second-workout mode for the Add workout
    /// sheet (completed day) + the fresh start deferred
    /// until the sheet dismisses, and the exact session a
    /// Preview/Review was opened for (twins apart).
    @State private var addWorkoutMenuIsSecond = false
    @State private var pendingSecondStart: (name: String, date: Date, template: [LoggedExercise])?
    @State private var previewSessionID: UUID?
    @State private var showPrograms = false
    @State private var showProgramWizard = false
    /// Reports pushed-ness to MainTabView (Patch 570 #10):
    /// the bar persists while a pushed destination is open;
    /// this drives the bottom clearance under it. Defaults
    /// to always-false so standalone/preview construction
    /// is unaffected.
    var pushedPage: Binding<Bool> = .constant(false)

    /// Whether the tab's NavigationStack currently has a pushed
    /// page (Patch 93.3): any of the seven `isPresented`
    /// destinations on this stack — program wizard, day
    /// editor, Add activity, library, preview, reorder, swap.
    /// Sheets and full-screen covers are NOT pushes: they
    /// cover the bar already.
    private var isPushed: Bool {
        showProgramWizard || editingProgram != nil || showAddActivity
            || showLibrary || previewDate != nil || swapDay != nil
    }
    @State private var showReviews = false
    @State private var showEvolves = false
    @State private var showAccessory = false
    /// Patch 275: accessory routine to launch on sheet dismiss.
    @State private var pendingAccessoryRoutine: AccessoryRoutine?
    @State private var editingProgram: TrainingProgram?
    @State private var editingWeekday: Int = 2
    /// Originating date the day editor was opened from on
    /// the schedule (Patch 100), passed through as
    /// `originatingDate` so the footer pills can appear.
    /// Nil in template contexts (no editor open).
    @State private var editingDate: Date?
    /// Date to start after the day editor pops (its Start
    /// pill): deferred so the pop finishes before the live
    /// cover presents (see the `editingProgram` onChange).
    @State private var pendingEditorStartDate: Date?
    /// Which program the current week plans were built from
    /// (SwiftData identity, nil = no program). `savePlanEdits`
    /// must never write assignments built from one program into
    /// a different program — see its guard.
    @State private var builtForProgramID: PersistentIdentifier?
    /// Fatigue suggestion inputs (Patch 253): the check-in
    /// itself moved to the Dashboard checklist as a daily row
    /// (user design Dec 15, 2026); this card is status-only
    /// plus, when TODAY's recorded check-in produces one, the
    /// suggestion box with Apply/Dismiss — the pre-workout
    /// application point is preserved. The suggestion is
    /// DERIVED from today's recorded check-in on every render,
    /// never stored: no check-in today means no suggestion, so
    /// stale soreness/sleep can never fire one.
    @AppStorage(mesocycleCheckInDaysStorageKey) private var mesocycleCheckInDaysRaw = ""
    /// Persisted fatigue inputs (written by the check-in
    /// sheet, which reads the same AppStorage keys).
    @AppStorage("platon.fatigue.soreness") private var fatigueSoreness = 3
    @AppStorage("platon.fatigue.sleep") private var fatigueSleep = "Good"
    /// Apply/Dismiss suppression, day-scoped (Patch 253):
    /// `mesocycleCheckInConditionKey` values, so the same
    /// answers tomorrow are a fresh condition. The applied
    /// suggestion's raw value is kept for the confirm copy,
    /// because applying "bring deload forward" flips the
    /// phase and the re-derived suggestion type with it.
    @AppStorage("platon.fatigue.dismissedCondition") private var fatigueDismissedCondition = ""
    @AppStorage("platon.fatigue.appliedCondition") private var fatigueAppliedCondition = ""
    @AppStorage("platon.fatigue.appliedSuggestion") private var fatigueAppliedSuggestionRaw = ""
    /// Patch 275: dated daily check-in history + readiness
    /// Apply/Dismiss (day-key scoped, tap-to-apply only).
    @AppStorage(dailyCheckInHistoryStorageKey) private var dailyCheckInHistoryRaw = ""
    @AppStorage("platon.fatigue.readinessAppliedDay") private var readinessAppliedDay = ""
    @AppStorage("platon.fatigue.readinessDismissedDay") private var readinessDismissedDay = ""
    /// Patch 553: simple hold-and-drag on the Schedule —
    /// hold a collapsed day card, drag it onto another
    /// day, let go and the two assignments trade (this
    /// week only, Patch 529's scope). No reorder mode,
    /// no Done pill, no menu page. True only while a
    /// card is lifted (scroll freeze).
    @State private var scheduleReorderDragging = false
    /// Draft held while the recorded-day confirmation
    /// is up; cancelling leaves the week untouched.
    @State private var pendingScheduleReorderDraft: [WeekDayPlan]?
    /// Patch 530: the one-time TipKit tip teaching drag
    /// reorder, anchored to the first workout day card
    /// below. One stored instance so the invalidation at
    /// each reorder entry point acts on the tip on screen.
    @State private var scheduleReorderTip = ScheduleReorderTip()
    /// Patch 679: weeks stepped back from the current
    /// week (0 = current, negative = past; forward caps
    /// at the current week, Dashboard Patch 654 rule).
    /// Before this the schedule only ever built the
    /// current week, so a workout missed last week
    /// could not be backdated from the GUI at all.
    @State private var weekOffset = 0
    /// Patch 679: tap the week range to pick any past
    /// day from the shared calendar (Dashboard 654).
    @State private var showWeekJumpCalendar = false

    private var profile: Profile? { profiles.first }

    /// The active program, if one is saved. At most one program is
    /// active: activating one deactivates the rest (see ProgramsView).
    /// No fallback to `programs.first`: a saved-but-inactive
    /// program (e.g. "Save to library") is NOT the active program,
    /// and nil means the setup card, not a silent program.
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    /// Patch 679: the DISPLAYED week's start — the
    /// current week stepped by `weekOffset`. Every
    /// consumer (build, rebuild check) already keyed
    /// off this, so stepping rebuilds that week's
    /// plans from the same template + date records.
    private var weekStart: Date {
        let calendar = Calendar.current
        let current = calendar.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        return calendar.date(byAdding: .day, value: weekOffset * 7, to: current) ?? current
    }

    /// Patch 679: pager title/range, Dashboard 654
    /// wording ("This week" / "Last week" / "Week of …").
    private var scheduleWeekTitle: String {
        if weekOffset == 0 { return "This week" }
        if weekOffset == -1 { return "Last week" }
        return "Week of \(weekStart.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var scheduleWeekRangeLabel: String {
        let calendar = Calendar.current
        guard let last = calendar.date(byAdding: .day, value: 6, to: weekStart) else { return "" }
        let firstLabel = weekStart.formatted(.dateTime.month(.abbreviated).day())
        if calendar.isDate(weekStart, equalTo: last, toGranularity: .month) {
            return "\(firstLabel) – \(last.formatted(.dateTime.day()))"
        }
        return "\(firstLabel) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// Patch 679: step the displayed week; forward
    /// never passes the current week. The day cards
    /// collapse (every Workout day starts collapsed)
    /// and the stepped week rebuilds from the store.
    private func stepScheduleWeek(by delta: Int) {
        guard weekOffset + delta <= 0 else { return }
        PlatonHaptics.selection()
        weekOffset += delta
        expandedDay = nil
        buildWeekIfNeeded()
    }

    /// Patch 679: jump straight to a picked past day —
    /// its week builds and that day expands, so Add
    /// workout / Preview / Add activity for the
    /// backdate are one tap away. Future days never
    /// land here (the calendar mutes them).
    private func jumpScheduleToDay(_ day: Date) {
        weekOffset = workoutWeekOffset(
            pickedDay: day, today: Date(),
            weekStart: profile?.weekStart ?? .monday)
        buildWeekIfNeeded()
        expandedDay = Calendar.current.startOfDay(for: day)
        PlatonHaptics.selection()
    }

    /// Patch 679: the Dashboard 654 pager, same
    /// chevrons + tappable range + calendar, plus
    /// Back to this week while browsing the past.
    private var scheduleWeekPager: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            Text(scheduleWeekTitle)
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            if weekOffset < 0 {
                Button("Back to this week") {
                    PlatonHaptics.selection()
                    weekOffset = 0
                    expandedDay = nil
                    buildWeekIfNeeded()
                }
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .frame(minHeight: PlatonLayout.hitTarget)
                .contentShape(Rectangle())
                .buttonStyle(PlatonPressOpacityStyle())
            }
            Button { stepScheduleWeek(by: -1) } label: {
                Image(systemName: "chevron.left")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Previous week")
            Button { showWeekJumpCalendar = true } label: {
                Text(scheduleWeekRangeLabel)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Pick a day, showing \(scheduleWeekRangeLabel)")
            .popover(isPresented: $showWeekJumpCalendar, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                DayJumpCalendarPopover(selectedDate: expandedDay ?? (weekOffset == 0 ? Date() : weekStart)) { day in
                    showWeekJumpCalendar = false
                    jumpScheduleToDay(day)
                }
                .presentationCompactAdaptation(.popover)
                .presentationBackground(PlatonColor.sheetBg)
            }
            Button { stepScheduleWeek(by: 1) } label: {
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(weekOffset == 0 ? PlatonColor.muted : PlatonColor.accent)
                    .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .disabled(weekOffset == 0)
            .accessibilityLabel("Next week")
        }
        // Patch 740: pager row is 44pt of hit frames
        // around ~18pt of text; -4 vertical reclaims
        // 8pt of layout height for the one-window
        // schedule fit (see scheduleWeekList) while
        // every control keeps its 44pt hit frame.
        .padding(.vertical, -4)
    }

    /// Day targets for the Library "Add to workout" flow (Patch 99),
    /// snapshotted from the current `weekPlans`. The add itself
    /// re-resolves the day by weekday at tap time.
    private var libraryDayOptions: [LibraryDayOption] {
        weekPlans.map { plan in
            let weekday = Calendar.current.component(.weekday, from: plan.date)
            return LibraryDayOption(
                weekday: weekday,
                title: Calendar.current.weekdaySymbols[weekday - 1],
                subtitle: plan.isRest ? "Rest day" : (plan.workoutName.isEmpty ? "Workout" : plan.workoutName),
                exerciseCount: plan.exercises.count,
                isRest: plan.isRest
            )
        }
    }

    /// Patch 201: the workout-preview destination binding, hoisted out
    /// of the `.navigationDestination` call so the Release compiler
    /// type-checks it once, with an explicit `Binding<Bool>` type,
    /// instead of solving the inline `Binding(get:set:)` jointly with
    /// the destination's large body (CI: "unable to type-check this
    /// expression in reasonable time"). Behavior-identical: dismissing
    /// the preview clears `previewDate`.
    private var previewDestinationBinding: Binding<Bool> {
        Binding(
            get: { previewDate != nil },
            set: { isPresented in if !isPresented { previewDate = nil } }
        )
    }

    /// Patch 201 (preemptive — same inference shape as the preview
    /// binding, not flagged by the compiler yet): the Review-cover
    /// destination binding, hoisted for the same reason.
    /// Behavior-identical: dismissing the Review cover clears the
    /// review session, the expanded day, the preview date, and the
    /// resume snapshot, and ends the rest Live Activity.
    private var reviewDestinationBinding: Binding<Bool> {
        Binding(
            get: { liveSessionToReview != nil },
            set: { isPresented in if !isPresented { liveSessionToReview = nil; expandedDay = nil; previewDate = nil; liveResumeSnapshot = nil; RestLiveActivity.end() } }
        )
    }

    /// Patch 206 (F147): the Add Workout menu sheet binding,
    /// hoisted like the Patch 201 bindings above.
    private var addWorkoutMenuBinding: Binding<Bool> {
        Binding(
            get: { addWorkoutMenuDate != nil },
            set: { if !$0 { addWorkoutMenuDate = nil } }
        )
    }

    /// Patch 206 (F147): the day-editor push binding, hoisted.
    private var editingProgramBinding: Binding<Bool> {
        Binding(
            get: { editingProgram != nil },
            set: { if !$0 { editingProgram = nil } }
        )
    }

    /// Patch 206 (F147): the QO check-in sheet binding, hoisted.
    private var qoCheckInBinding: Binding<Bool> {
        Binding(
            get: { qoCheckInDate != nil },
            set: { if !$0 { qoCheckInDate = nil } }
        )
    }

    var body: some View {
        // Patch 549: the schedule root's modifier chain
        // (sheets, destinations, covers, onChange handlers,
        // overlays) had grown into one expression the
        // compiler timed out type-checking, even after the
        // Patch 548 extractions. The chain is now staged:
        // each stage below is its own function applying the
        // next slice of the SAME modifiers in the SAME
        // order to the previous stage, all inside the
        // navigation stack exactly as before. Layout,
        // presentation, and state handling are identical;
        // only the type-checking is split.
        PlatonInstantNavigationStack {
            scheduleChainStage4(
                scheduleChainStage3(
                    scheduleChainStage2(
                        scheduleChainStage1(scheduleScrollContent))))
        }
    }

    /// Patch 573: the schedule kebab, moved verbatim
    /// from the old header row into the pinned
    /// large-title bar (mockups B/C) — same Menu, same
    /// glyph, same label; only its home changed, so it
    /// stays reachable while the schedule is scrolled.
    private var scheduleHeaderMenu: some View {
        // Patch 563 (Apple-feel #8): a native Menu on
        // the kebab — system morph and drag-through,
        // descriptions as item subtitles. (Patch 100
        // avoided Menu because it never presented from
        // pushed pages; Patch 556 removed the
        // presentation swizzle behind that.)
        Menu {
            headerMenuItems
        } label: {
            // Patch 206 (F224/F235): the shared kebab
            // glyph at its own 36pt hit frame — no
            // outer 44pt frame.
            PlatonKebabGlyph()
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Schedule options")
    }

    // Patch 549: scroll content + background + first
    // onAppear, verbatim from `body` (see above).
    private var scheduleScrollContent: some View {
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Tab header (Patch 91.12): the shared
                    // `PlatonTabHeader` — the kebab opens the
                    // Patch 100 anchored popover; the inline "Workout"
                    // navigation title is gone (it duplicated the
                    // header). Patch 300: the header is FIRST
                    // on this tab, like every other tab — the
                    // mesocycle / no-program cards used to sit
                    // above it, pushing the title (and the
                    // first day row) far below the shared
                    // tab-top line. They now follow the
                    // header, so whichever card is first
                    // starts at the same Y as the other tabs.
                    // Patch 573: large title in the
                    // content (mockup B); the kebab moved
                    // to the pinned bar above it and stays
                    // there scrolled (mockup C) — see
                    // `scheduleHeaderMenu` below.
                    PlatonTabHeader(title: weekOffset == 0 ? "This Week's Schedule" : "Workout Schedule")
                        // Patch 717 (Michael, Jan 1, 2027, mockup C):
                        // tighten only the title -> week-pager gap by
                        // 2pt (stack gap 9.5pt -> 7.5pt) so the card
                        // window sits better. Every other stack gap
                        // on this tab keeps PlatonLayout.gap.
                        .padding(.bottom, -2)

                    // Patch 679: week pager (Dashboard
                    // 654 pattern) — backdating before
                    // the current week starts here.
                    scheduleWeekPager

                    // Patch 738 (Michael): Program caption removed.

                    // Patch 679: the mesocycle card is
                    // CURRENT-cycle status (today's
                    // suggestion); on a past week it
                    // would read as that week's phase,
                    // so it stands down while browsing.
                    if weekOffset == 0,
                       profile?.mesocycleEnabled == true, let profile {
                        mesocycleBlock(profile: profile)
                    }

                    scheduleSetupCard
                    scheduleWeekList
                }
                .padding(.horizontal, PlatonLayout.margin)
                // Patch 573: large title rests under the
                // pinned bar (see `tabRootTopInset`).
                .padding(.top, PlatonLayout.tabRootTopInset)
                .padding(.bottom, PlatonLayout.margin)
                // Patch 209 (user video, Dec 13, 2026): the
                // Workout root keeps the full bottom clearance.
                // Patch 206 (F170) cut it to the page margin on
                // the theory that the tab bar's safe-area inset
                // already reserves its height — on this tab it
                // does not reach the scroll content, so the
                // last schedule card could never scroll
                // clear of the floating tab bar. Restored to
                // the pre-206 value; the other tab roots keep
                // the margin (their content fits / clears).
                // Patch 733: margin only here — the shell
                // owns the 106pt clearance (MainTabView,
                // total 118pt).
                // Patch 479: expanding/collapsing a day is an
                // instant cut, never an implicit animation —
                // no cross-fade ghost of the collapsed card
                // over the expanded one (or the reverse).
                .animation(nil, value: expandedDay)
                // Patch 562: re-tap scroll-to-top anchor.
                .id(PlatonTabRetap.topAnchorID)
            }
            // Patch 573: pinned large-title bar; the
            // schedule kebab rides it.
            .platonLargeTitleBar { scheduleHeaderMenu }
            // Patch 740: expanding a late-week day
            // (Sat/Sun) left its actions behind the
            // tab pill — Add activity half-hidden,
            // Open/Preview below it. Scroll the
            // expanded card to 72% of the viewport
            // so its actions rest clear above the
            // pill; early-week days are already
            // above that line and the scroll clamps
            // at the top, so they do not move.
            // Async so the expanded layout lands
            // before the scroll measures it.
            .onChange(of: expandedDay) { _, newDay in
                guard let newDay,
                      let plan = weekPlans.first(where: {
                          $0.date.isSameDay(as: newDay)
                      }) else { return }
                DispatchQueue.main.async {
                    withAnimation(PlatonMotion.spring) {
                        scrollProxy.scrollTo(
                            plan.id,
                            anchor: UnitPoint(x: 0.5, y: 0.72))
                    }
                }
            }
            // Patch 562 (Apple-feel #7): re-tapping the
            // Workout tab pops this stack to the schedule,
            // or scrolls the schedule to the top. This tab's
            // pushes are `isPresented` destinations (the
            // `isPushed` set), so popping clears exactly
            // those — sheets/covers (Programs, Reviews, the
            // live workout) are not pushes and stay as they
            // are; the bar is covered while they are up.
            .platonTabRetap(tag: 3) { reduceMotion in
                if isPushed, !PlatonInteractivePopGuard.Center.isActive {
                    // Patch 570 (#10): never pop a guarded
                    // page (program wizard) by re-tap.
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                        showProgramWizard = false
                        editingProgram = nil
                        showAddActivity = false
                        showLibrary = false
                        previewDate = nil
                        swapDay = nil
                    }
                } else if !isPushed {
                    PlatonTabRetap.scrollToTop(scrollProxy, reduceMotion: reduceMotion)
                }
            }
            }
            .background(PlatonField())
            // Patch 553: scroll freezes only while a day
            // card is lifted for hold-and-drag.
            .scrollDisabled(scheduleReorderDragging)
            // No toolbar menu: the overflow menu lives in the
            // "This Week's Schedule" title row (Patch 41).
            .onAppear {
                buildWeekIfNeeded()
                // Collapsed by default whenever the tab is opened.
                expandedDay = nil
            }
    }

    // Patch 549: chain stage 1 of 4 — programs sheet,
    // program wizard, reviews, evolves, accessory sheet.
    private func scheduleChainStage1<Content: View>(_ content: Content) -> some View {
        content
            // RETAINED as sheets (Patch 28, flagged): ProgramsView,
            // ProgressReviewsView, PlanEvolvesView, and
            // AccessoryWorkoutsView each own their own
            // NavigationStack in ProgramViews.swift (out of scope
            // here), so pushing them would nest stacks. They stay
            // the flow's one sheet each until that file gains the
            // `isPushed` dual mode the wizard/day editor already
            // have; see the Patch 28 report.
            // Patch 563: the day ⋯ menu is a native Menu on
            // the kebab (`dayMenu(plan:)`), not a sheet.
            // Patch 253: no fatigue check-in sheet here — the
            // daily check-in lives on the Dashboard checklist;
            // this tab only renders today's suggestion (if
            // any) inside the mesocycle card.
            .sheet(isPresented: $showPrograms, onDismiss: {
                // Program switches, activations, and deletions
                // happen inside ProgramsView: rebuild the week
                // from whichever program is active now.
                builtWeekStart = nil
                buildWeekIfNeeded()
                // Collapsed by default on return to the schedule.
                expandedDay = nil
            }) {
                ProgramsView()
            }
            .platonInstantTransition(value: showPrograms) // Patch 324
            // PUSHED (Patch 28): the wizard renders without its own
            // stack when `isPushed` (the Programs/Accessory
            // precedent), so it pushes onto this tab's single
            // NavigationStack instead of stacking a sheet. The
            // onChange below replaces the old sheet onDismiss
            // rebuild: popping the push clears the binding.
            .navigationDestination(isPresented: $showProgramWizard) {
                ProgramSetupWizardView(isPushed: true, footerClearsTabBar: true) { _ in } // Patch 728: tab push clears the pill
            }
            .onChange(of: showProgramWizard) { _, isShowing in
                // The wizard may have created/started a program:
                // rebuild the week from the active program now.
                if !isShowing {
                    builtWeekStart = nil
                    buildWeekIfNeeded()
                    expandedDay = nil
                }
            }
            .sheet(isPresented: $showReviews, onDismiss: {
                // Reviews can apply changes to the saved program
                // templates: rebuild the week from them.
                builtWeekStart = nil
                buildWeekIfNeeded()
                expandedDay = nil
            }) {
                ProgressReviewsView()
            }
            .platonInstantTransition(value: showReviews) // Patch 324
            .sheet(isPresented: $showEvolves, onDismiss: { expandedDay = nil }) {
                PlanEvolvesView()
            }
            .platonInstantTransition(value: showEvolves) // Patch 324
            .sheet(isPresented: $showAccessory, onDismiss: {
                expandedDay = nil
                // Patch 275: launch the picked routine live.
                if let routine = pendingAccessoryRoutine {
                    pendingAccessoryRoutine = nil
                    liveWorkoutName = routine.name.isEmpty ? "Accessory workout" : routine.name
                    liveIsAccessory = true
                    liveProgramWeekday = nil
                    // Patch 550: an accessory routine keeps
                    // its save-scope ask (routine rows are
                    // its program rows, Patch 505) — reset
                    // the flag a second-workout start set.
                    liveSuppressSaveScope = false
                    liveWorkoutDate = Date()
                    // Patch 674: an accessory routine seeds
                    // the same deload/readiness cuts as the
                    // program day — it used to open full
                    // count in a deload week.
                    let accessoryCuts = mesocycleSetCuts(for: liveWorkoutDate)
                    liveWorkoutTemplate = seededSupersetTemplate(routine.exercises.map { item in
                        LoggedExercise(
                            exerciseId: item.exerciseId,
                            // Patch 512: entry(forId:) resolves removed/
                            // merged ids too — a routine holding a
                            // Patch 510-removed exercise showed its
                            // raw slug (dumbbell-curl), not its name.
                            exerciseName: ExerciseLibrary.entry(forId: item.exerciseId)?.name ?? item.exerciseId,
                            sets: Array(repeating: LoggedSet(), count: max(1, item.sets)),
                            note: item.note,
                            isSupersetWithNext: item.isSupersetWithNext)
                    }, deloadSetsPct: accessoryCuts.deloadSetsPct,
                       readinessCut: accessoryCuts.readinessCut)
                    // Patch 275: same overwrite warning as a
                    // normal fresh start — never silently
                    // replace a saved unfinished workout.
                    if let snapshot = inProgressSnapshot,
                       !snapshot.matches(workoutName: liveWorkoutName,
                                         date: liveWorkoutDate,
                                         isAccessory: true,
                                         reviewedSessionDate: nil) {
                        // Patch 550: suppressSaveScope
                        // joined the tuple in Patch 543;
                        // this accessory assignment never
                        // gained it, so the tuple mismatched
                        // and `nil` lost its contextual type.
                        pendingOverwriteWorkout = (name: liveWorkoutName,
                                                   date: liveWorkoutDate,
                                                   template: liveWorkoutTemplate,
                                                   isAccessory: true,
                                                   programWeekday: nil,
                                                   suppressSaveScope: false)
                        showOverwriteWarning = true
                    } else {
                        // Patch 522: a MATCHING accessory
                        // snapshot resumes, the same rule
                        // the fresh main start got in Patch
                        // 206 (F148). This branch used to
                        // pass nil, so relaunching the
                        // routine opened it fresh and the
                        // first edit silently overwrote the
                        // saved accessory sets instead of
                        // resuming them. No snapshot still
                        // passes nil — a plain fresh start.
                        liveResumeSnapshot = inProgressSnapshot
                        showLiveWorkout = true
                    }
                }
            }) {
                AccessoryWorkoutsView { routine in
                    pendingAccessoryRoutine = routine
                }
            }
            .platonInstantTransition(value: showAccessory) // Patch 324
    }

    // Patch 549: chain stage 2 of 4 — Add Workout sheet,
    // day editor, add activity, live workout cover.
    private func scheduleChainStage2<Content: View>(_ content: Content) -> some View {
        content
            // Patch 100: Add Workout menu as a sheet.
            // Patch 657: large only — the old
            // [.fraction(0.8), .large] left a clipped
            // schedule peek above the sheet and the
            // search keyboard jumped it full-height,
            // then it shrank back. One height, the
            // height it stays at. `onSaved` rebuilds the
            // week for the pick path; `onDismiss` rebuilds too,
            // covering the +New builder path (whose save flows
            // through the menu, not this callback) and plain
            // dismissal. A builder Start defers through
            // `pendingMenuStartDate` so the sheet dismisses
            // before the live cover presents.
            .sheet(
                isPresented: addWorkoutMenuBinding,
                onDismiss: {
                    builtWeekStart = nil
                    buildWeekIfNeeded()
                    expandedDay = nil
                    addWorkoutMenuIsSecond = false
                    if let pending = pendingSecondStart {
                        pendingSecondStart = nil
                        startSecondWorkout(name: pending.name, date: pending.date, template: pending.template)
                    } else if let pending = pendingMenuStartDate {
                        pendingMenuStartDate = nil
                        startWorkoutFromPreview(date: pending)
                    }
                }
            ) {
                if let date = addWorkoutMenuDate {
                    AddWorkoutMenuView(
                        date: date,
                        onSaved: {
                            builtWeekStart = nil
                            buildWeekIfNeeded()
                        },
                        onStartWorkout: {
                            pendingMenuStartDate = date
                            addWorkoutMenuDate = nil
                        },
                        repeatWorkoutName: addWorkoutMenuIsSecond
                            ? session(for: date).map { $0.workoutName.isEmpty ? "Workout" : $0.workoutName }
                            : nil,
                        onRepeatWorkout: {
                            if let recorded = session(for: date) {
                                // Patch 674: a repeat seeds
                                // today's cuts over the
                                // recorded counts, rounds
                                // first — repeating a full
                                // workout in a deload week
                                // no longer re-seeds it full.
                                let repeatCuts = mesocycleSetCuts(for: date)
                                pendingSecondStart = (
                                    name: recorded.workoutName.isEmpty ? "Workout" : recorded.workoutName,
                                    date: date,
                                    template: seededSupersetTemplate(recorded.exercises.map { exercise in
                                        LoggedExercise(
                                            exerciseId: exercise.exerciseId,
                                            exerciseName: exercise.exerciseName,
                                            sets: Array(repeating: LoggedSet(), count: max(1, exercise.sets.count)),
                                            note: exercise.note,
                                            isSupersetWithNext: exercise.isSupersetWithNext)
                                    }, deloadSetsPct: repeatCuts.deloadSetsPct,
                                       readinessCut: repeatCuts.readinessCut))
                            }
                            addWorkoutMenuDate = nil
                        },
                        onStartSecondWorkout: addWorkoutMenuIsSecond ? { (name: String, exercises: [ProgramExercise]) in
                            // Patch 674: a second workout
                            // seeds the same cuts as the
                            // first — deload/readiness
                            // included, rounds first.
                            let secondCuts = mesocycleSetCuts(for: date)
                            pendingSecondStart = (
                                name: name,
                                date: date,
                                template: seededSupersetTemplate(exercises.map { exercise in
                                    LoggedExercise(
                                        exerciseId: exercise.exerciseId,
                                        exerciseName: ExerciseLibrary.entry(forId: exercise.exerciseId)?.name ?? exercise.exerciseId,
                                        sets: Array(repeating: LoggedSet(), count: max(1, exercise.sets)),
                                        note: exercise.note,
                                        isSupersetWithNext: exercise.isSupersetWithNext)
                                }, deloadSetsPct: secondCuts.deloadSetsPct,
                                   readinessCut: secondCuts.readinessCut))
                            addWorkoutMenuDate = nil
                        } : nil
                    )
                    .presentationDetents([.large]) // Patch 657: large only (see above)
                    .presentationDragIndicator(.visible)
                }
            }
            .platonInstantTransition(value: addWorkoutMenuBinding.wrappedValue) // Patch 324
            // PUSHED (Patch 28): the day editor renders without its
            // own stack when `isPushed`, so it pushes onto this
            // tab's single NavigationStack. Its Cancel/Save
            // dismiss pops the push; the binding setter clears
            // the edited program.
            .navigationDestination(isPresented: editingProgramBinding) {
                if let program = editingProgram {
                    ProgramDayEditorView(
                        program: program,
                        weekday: editingWeekday,
                        isPushed: true,
                        originatingDate: editingDate,
                        onStartWorkout: {
                            // Patch 100: the editor persists the
                            // draft and forwards the tap; this
                            // caller pops the editor and starts
                            // deferred (see the `editingProgram`
                            // onChange below) so the pop finishes
                            // before the live cover presents and
                            // the QO gate in
                            // `startWorkoutFromPreview` runs.
                            if let date = editingDate {
                                pendingEditorStartDate = date
                            }
                            editingProgram = nil
                        },
                        // Patch 613: pushed under the
                        // floating tab bar — the footer
                        // pills get their 84pt floor.
                        footerClearsTabBar: true
                    ) {
                        // Patch 100 (day-update bug): the editor
                        // saved into the program — rebuild the
                        // week from it. This runs in `onDisappear`,
                        // which can precede the @Query refresh, so
                        // the `onChange(of: activeProgram?.days)`
                        // handler below is the backstop: when the
                        // refreshed program lands, the week
                        // rebuilds again from the saved days.
                        builtWeekStart = nil
                        buildWeekIfNeeded()
                    }
                }
            }
            // PUSHED (Patch 28): AddActivityView is defined in this
            // file with no own NavigationStack anymore, so it
            // pushes onto this tab's single NavigationStack.
            // Popping it (back arrow or Cancel) collapses the day
            // again, per the collapsed-by-default rule.
            .navigationDestination(isPresented: $showAddActivity) {
                AddActivityView(date: addActivityDay, editing: editingActivity)
            }
            .onChange(of: showAddActivity) { _, isShowing in
                if !isShowing { expandedDay = nil; editingActivity = nil }
            }
            .fullScreenCover(isPresented: $showLiveWorkout) {
                LiveWorkoutView(workoutName: liveWorkoutName, date: liveWorkoutDate, existingSession: nil, profile: profile, templateExercises: liveWorkoutTemplate, resumeSnapshot: liveResumeSnapshot, isAccessory: liveIsAccessory, programWeekday: liveProgramWeekday, suppressSaveScopeAsk: liveSuppressSaveScope)
                    // Patch 271: opaque presentation background so
                    // nothing behind the cover can show through
                    // during the slide (ghost round 2).
                    .presentationBackground(PlatonColor.sheetBg)
                    // Patch 733: cover over the tab pill.
                    .platonPresentedBottomClearanceReset()
            }
            .platonInstantTransition(value: showLiveWorkout) // Patch 324
    }

    // Patch 549: chain stage 3 of 4 — review cover,
    // check-in sheet, library and preview destinations.
    private func scheduleChainStage3<Content: View>(_ content: Content) -> some View {
        content
            // Patch 183.1 (F125): the Review cover takes the
            // same resume snapshot the fresh cover takes, so a
            // Review edited and left unfinished reopens with
            // its edits. The snapshot is resolved at entry in
            // `startWorkoutFromPreview` and cleared here on
            // dismiss, mirroring the fresh cover's
            // `showLiveWorkout` handler. Patch 195: dismissing
            // the Review cover ends the rest Live Activity too
            // (the second dismiss choke point, mirroring the
            // fresh cover's `onChange` handler).
            .fullScreenCover(isPresented: reviewDestinationBinding) {
                if let session = liveSessionToReview {
                    LiveWorkoutView(workoutName: session.workoutName, date: session.date, existingSession: session, profile: profile, templateExercises: liveWorkoutTemplate, resumeSnapshot: liveResumeSnapshot, programWeekday: liveProgramWeekday, suppressSaveScopeAsk: liveSuppressSaveScope)
                        .presentationBackground(PlatonColor.sheetBg)
                        // Patch 733: cover over the tab pill.
                        .platonPresentedBottomClearanceReset()
                }
            }
            .platonInstantTransition(value: reviewDestinationBinding.wrappedValue) // Patch 324
            // Patch 84 (W-56): the Start-gate check-in sheet.
            // Presented as a sheet over the schedule (the
            // reference QO is a sheet over the preview); Start
            // Workout dismisses it and the deferred start below
            // opens the live session, avoiding a
            // sheet-dismiss + full-screen-cover race.
            .sheet(isPresented: qoCheckInBinding) {
                if let qoDate = qoCheckInDate,
                   let plan = weekPlans.first(where: { $0.date.isSameDay(as: qoDate) }) {
                    let workoutName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
                    QuickOptimizationsView(
                        workoutName: workoutName,
                        summary: nil,
                        rows: qoCheckInRows,
                        hasSavedProgram: activeProgram != nil,
                        buildingCount: qoCheckInBuildingCount,
                        onStartWorkout: {
                            qoCheckInDate = nil
                            qoPendingStartDate = qoDate
                        }
                    ) { row, confirmed in
                        // Patch 187 (F126): NO consumption
                        // re-check here, deliberately. This
                        // sheet was already gated before it
                        // was presented, and the first applied
                        // Confirm in this sheet consumes the
                        // block below — re-checking here would
                        // block the second and later rows of
                        // the same presented block. The gate
                        // above is the guard against a consumed
                        // block re-firing; rows of a block
                        // presented while unconsumed still
                        // apply in this visit, mirroring the
                        // Reviews list's in-visit exception.
                        if confirmed {
                            guard let change = row.change else { return false }
                            let count = sessions.filter { $0.workoutName == workoutName }.count
                            if applyOptimizationChange(change, row: row, workoutName: workoutName, program: activeProgram, context: modelContext, weekday: Calendar.current.component(.weekday, from: qoDate)) {
                                markReviewConsumed(workoutName: workoutName, count: count)
                                return true
                            }
                            return false
                        }
                        return true
                    }
                }
            }
            .platonInstantTransition(value: qoCheckInBinding.wrappedValue) // Patch 324
            .onChange(of: qoCheckInDate) { _, newValue in
                // Deferred start: the gate already marked this
                // count shown, so re-entering
                // `startWorkoutFromPreview` proceeds straight
                // to the live session.
                if newValue == nil, let pending = qoPendingStartDate {
                    qoPendingStartDate = nil
                    startWorkoutFromPreview(date: pending)
                }
            }
            // PUSHED (Patch 28): the library and the reorder page are
            // defined in this file with no own NavigationStack
            // anymore, so they push onto this tab's single
            // NavigationStack. The live-workout covers below stay
            // fullScreenCover by design (a full-screen flow, the
            // same treatment as accessory live workouts).
            .navigationDestination(isPresented: $showLibrary) {
                ExerciseLibraryView(dayOptions: libraryDayOptions, onAddToDays: { weekdays, entry in
                    addLibraryExercise(entry, toWeekdays: weekdays)
                })
            }
            // PUSHED (Patch 68): the workout preview — the native
            // counterpart of the reference workout-detail sheet
            // (`woSheet`). The plan is re-derived from the live
            // `weekPlans` on every evaluation, so edits saved in
            // the day editor refresh the preview (no stale
            // snapshots); the session is re-derived from the
            // live `@Query` the same way.
            .navigationDestination(isPresented: previewDestinationBinding) {
                schedulePreviewDestination
            }
            .onChange(of: previewDate) { _, newValue in
                // Patch 147 (F-30 / P-05 residual): returning
                // from Preview via the back chevron clears
                // `previewDate` in the binding setter, with no
                // handler — collapse the day here, like the
                // other pushed destinations' onChange handlers. Setting a preview date changes
                // nothing; only the return to nil collapses.
                if newValue == nil { expandedDay = nil }
            }
            .onChange(of: showLibrary) { _, isShowing in
                if !isShowing { expandedDay = nil }
            }
    }

    // Patch 549: chain stage 4 of 4 — reorder destination,
    // change/receive handlers, menu and dialog overlays.
    private func scheduleChainStage4<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: swapDay?.id) { _, newId in
                // Collapsed by default on return from Swap (P-05).
                if newId == nil { expandedDay = nil }
            }
            .onChange(of: editingProgram == nil) { _, isNil in
                // Collapsed by default on return from the day
                // editor (P-05).
                if isNil {
                    expandedDay = nil
                    editingDate = nil
                    // Patch 100: deferred editor Start (see the
                    // destination's `onStartWorkout`): the pop
                    // has finished, so starting now presents
                    // the live cover cleanly, QO gate included.
                    if let pending = pendingEditorStartDate {
                        pendingEditorStartDate = nil
                        startWorkoutFromPreview(date: pending)
                    }
                }
            }
            .onChange(of: activeProgram?.days) { _, _ in
                // Patch 100 (day-update bug backstop): the
                // program's days changed (day-editor save,
                // Library add, review apply) — rebuild the
                // week from the saved days, even if an
                // earlier rebuild ran before the @Query
                // refresh landed. Rebuilding never writes
                // back to the program, so this cannot loop;
                // every mutation persists before the days
                // value changes, so the rebuild restores it.
                builtWeekStart = nil
                buildWeekIfNeeded()
            }
            .onChange(of: dayNamesSignature) { _, _ in
                // Patch 712: a date-keyed name record changed
                // (Edit day rename syncing the originating
                // date's record, Add workout pick, reorder
                // override) — rebuild the week from the
                // refreshed records, the same backstop as
                // `activeProgram?.days` above. The editor's
                // `onSaved` rebuild can run before this
                // @Query refresh lands, which left Schedule /
                // Preview showing the pre-rename name.
                // Rebuilding never writes, so no loop.
                builtWeekStart = nil
                buildWeekIfNeeded()
            }
            .onChange(of: showLiveWorkout) { _, isShowing in
                // Collapsed by default on return from a workout.
                // The preview stays pushed under the live cover
                // and pops when the workout is dismissed, so the
                // user lands back on the schedule (Patch 68).
                // Patch 195: dismissing the live cover also ends
                // the rest Live Activity — the in-app countdown
                // is destroyed with the cover (Patch 183), so
                // the island must not outlive it. Ending here
                // and in the Review setter below are the two
                // dismiss choke points; `end()` is idempotent,
                // so the `finish()` end below is harmless here.
                if !isShowing { expandedDay = nil; previewDate = nil; liveResumeSnapshot = nil; RestLiveActivity.end() }
            }
            // Patch 195: tap-back from the rest Live Activity
            // (see `handleRestActivityTap`). Observed here, on
            // the tab that owns the snapshot and the covers.
            .onReceive(NotificationCenter.default.publisher(for: .platonOpenRestWorkout)) { _ in
                handleRestActivityTap()
            }
            // Patch 295: Dashboard past-day hand-off —
            // expand the viewed day. Patch 679: any past
            // week now has a schedule page, so the
            // hand-off jumps to that week instead of
            // landing on the current one.
            .onReceive(NotificationCenter.default.publisher(for: .platonOpenWorkoutTab)) { note in
                if let day = note.object as? Date {
                    jumpScheduleToDay(day)
                }
            }
            // Patch 93.3: hide the floating tab bar on any
            // pushed page — the seven destinations above all
            // report through the single `isPushed` signal, so
            // no existing onChange handler is touched. Also
            // onAppear, so returning to this tab with a pushed
            // page (or at root) reports the current depth, not
            // a stale one.
            .onChange(of: isPushed) { _, pushed in pushedPage.wrappedValue = pushed }
            .onAppear { pushedPage.wrappedValue = isPushed }
            // Patch 529/553: recorded-day swap confirmation
            // for a hold-drag trade (no mode, no Done).
            .overlay { scheduleReorderOverlay }
            // Patch 270: the resume bar moved to MainTabView
            // as the floating return-to-workout bar (every
            // tab, above the tab bar); this tab no longer
            // stacks its own.
            // Patch 183.3 (F124): the overwrite warning, on the
            // fresh-start path only. Patch 568: a native
            // three-way alert; Cancel drops the pending open
            // and nothing changes. The snapshot is read live
            // here, so the alert always
            // names the stored workout; Resume calls the
            // resume-bar flow exactly, and Discard clears only
            // the old snapshot (the Finish/trash/183.2 idiom)
            // before opening the pending workout.
            .overlay {
                scheduleOverwriteDialog
                activityDeleteDialog
            }
            // Patch 264: Delete Workout confirmation, naming the
            // day. The menu row only stages `pendingDeletePlan`;
            // the destructive `deleteWorkout` runs from here.
            .overlay {
                scheduleDeleteDialog
            }
    }


    // Patch 548: destination + dialogs extracted from
    // `body` for the same type-check split; identical.
    @ViewBuilder
    private var schedulePreviewDestination: some View {
        if let date = previewDate,
           let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }) {
            WorkoutPreviewView(
                plan: plan,
                session: session(for: date, id: previewSessionID),
                onStart: { startWorkoutFromPreview(date: date, sessionID: previewSessionID) },
                onEdit: {
                    if let dayPlan = weekPlans.first(where: { $0.date.isSameDay(as: date) }) {
                        openDayEditor(for: dayPlan)
                    }
                },
                onOpenLibrary: { showLibrary = true },
                // Patch 99.6: kebab-menu actions — mutate
                // the live week plan and persist, so the
                // preview re-derives from the new state.
                onRemovePlanExercise: { index in
                    removePlanExercise(at: index, date: date)
                },
                onSwapPlanExercise: { index, replacement in
                    swapPlanExercise(at: index, with: replacement, date: date)
                },
                onEditPlanSets: { index, sets, lower, upper in
                    editPlanSets(at: index, sets: sets, lower: lower, upper: upper, date: date)
                },
                onGroupPlanSuperset: { source, partner in
                    groupPlanSuperset(source: source, partner: partner, date: date)
                },
                onUngroupPlanExercise: { index in
                    ungroupPlanExercise(at: index, date: date)
                },
                // Patch 99.10: session-row menu actions
                // — mutate the recorded session and
                // persist, so the preview re-derives.
                onRemoveSessionExercise: { index in
                    removeSessionExercise(at: index, date: date, sessionID: previewSessionID)
                },
                onSwapSessionExercise: { index, replacement in
                    swapSessionExercise(at: index, with: replacement, date: date, sessionID: previewSessionID)
                },
                onEditSessionSets: { index, sets, reps in
                    editSessionSets(at: index, sets: sets, reps: reps, date: date, sessionID: previewSessionID)
                },
                onGroupSessionSuperset: { source, partner in
                    groupSessionSuperset(source: source, partner: partner, date: date, sessionID: previewSessionID)
                },
                onUngroupSessionExercise: { index in
                    ungroupSessionExercise(at: index, date: date, sessionID: previewSessionID)
                },
                // Patch 99.11: the `+` picker — adds to
                // this day only, never the template.
                onAddDayExercise: { entry in
                    addDayExercise(entry, date: date)
                },
                // Patch 269: accessibility step reorder
                // (plan rows move the plan, recorded
                // rows move the recorded session).
                // Patch 543/553: a hold-drag release
                // commits a whole permutation through
                // the same checked saves.
                onStepPlanExercise: { index, direction in
                    stepPlanExercise(at: index, direction: direction, date: date)
                },
                onStepSessionExercise: { index, direction in
                    stepSessionExercise(at: index, direction: direction, date: date, sessionID: previewSessionID)
                },
                onCommitPlanReorder: { order, linked in
                    applyPlanReorder((order: order, linked: linked), date: date)
                },
                onCommitSessionReorder: { order, linked in
                    applySessionReorder((order: order, linked: linked), date: date, sessionID: previewSessionID)
                }
            )
        }
    }

    /// Patch 568: three-way native alert — Resume /
    /// Discard & start (red) / Cancel. No scrim tap can
    /// answer it; the message names the stored workout,
    /// read live exactly as the pop did.
    /// Patch 718: confirm before deleting a logged
    /// activity from its row menu; Undo pill after.
    private var activityDeleteDialog: some View {
        Color.clear.platonDialogHost()
            // Patch 728: scoped accent tint — Cancel blue.
            .tint(PlatonColor.accent)
            .alert("Delete activity?", isPresented: Binding(
                get: { activityPendingDelete != nil },
                set: { if !$0 { activityPendingDelete = nil } }
            )) {
                Button("Delete", role: .destructive) {
                    if let log = activityPendingDelete {
                        deleteActivityLog(log)
                    }
                    activityPendingDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    activityPendingDelete = nil
                }
            } message: {
                Text("\(activityPendingDelete?.displayLabel ?? "This activity") will be removed from that day.")
            }
    }

    /// Patch 718: same snapshot/Undo delete as the
    /// editor's (Patch 558), from the schedule row.
    private func deleteActivityLog(_ log: ActivityLog) {
        let context = modelContext
        let label = log.displayLabel
        let date = log.date
        let kind = log.kind
        let customText = log.customText
        let durationMinutes = log.durationMinutes
        let calories = log.calories
        let distance = log.distance
        let distanceUnit = log.distanceUnit
        let avgWatts = log.avgWatts
        let avgSpeed = log.avgSpeed
        let incline = log.incline
        let avgHR = log.avgHR
        let note = log.note
        let source = log.source
        let pelotonWorkoutId = log.pelotonWorkoutId
        let maxWatts = log.maxWatts
        let avgCadence = log.avgCadence
        let maxCadence = log.maxCadence
        let maxHR = log.maxHR
        let avgResistance = log.avgResistance
        let resistance = log.resistance
        let maxResistance = log.maxResistance
        let totalWorkKJ = log.totalWorkKJ
        modelContext.delete(log)
        guard modelContext.platonSaveChecked() else { return }
        PlatonUndoCenter.shared.show(message: "Deleted \(label)") {
            context.insert(ActivityLog(
                date: date, kind: kind, customText: customText,
                durationMinutes: durationMinutes, calories: calories,
                distance: distance, distanceUnit: distanceUnit,
                avgWatts: avgWatts, avgSpeed: avgSpeed,
                incline: incline, avgHR: avgHR, note: note,
                source: source, pelotonWorkoutId: pelotonWorkoutId,
                maxWatts: maxWatts, avgCadence: avgCadence,
                maxCadence: maxCadence, maxHR: maxHR,
                avgResistance: avgResistance,
                resistance: resistance,
                maxResistance: maxResistance,
                totalWorkKJ: totalWorkKJ
            ))
            return context.platonSaveChecked()
        }
    }

    private var scheduleOverwriteDialog: some View {
        Color.clear.platonDialogHost()
            // Patch 728: scoped accent tint — Cancel/Done
            // reads Apple's blue, not the global volt.
            .tint(PlatonColor.accent)
            .alert("Unfinished workout saved", isPresented: $showOverwriteWarning) {
                Button("Resume saved workout") {
                    if let snapshot = inProgressSnapshot {
                        pendingOverwriteWorkout = nil
                        showOverwriteWarning = false
                        // Patch 568: let the alert finish
                        // dismissing before the live cover
                        // presents, or the system drops one.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            resumeInProgressWorkout(snapshot)
                        }
                    }
                }
                Button("Discard & start this workout", role: .destructive) {
                    if let pending = pendingOverwriteWorkout {
                        pendingOverwriteWorkout = nil
                        showOverwriteWarning = false
                        liveResumeSnapshot = nil
                        inProgressWorkoutJSON = ""
                        liveWorkoutName = pending.name
                        liveWorkoutDate = pending.date
                        liveWorkoutTemplate = pending.template
                        liveIsAccessory = pending.isAccessory
                        liveProgramWeekday = pending.programWeekday
                        liveSuppressSaveScope = pending.suppressSaveScope
                        // Patch 568: alert-dismissal sequencing
                        // (see Resume above).
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            showLiveWorkout = true
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingOverwriteWorkout = nil
                    showOverwriteWarning = false
                }
            } message: {
                Text(inProgressSnapshot.map {
                    "\($0.workoutName) · \($0.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())). Starting this workout will replace it."
                } ?? "")
            }
    }

    /// Patch 568: native destructive confirm, naming the day.
    private var scheduleDeleteDialog: some View {
        Color.clear.platonDialogHost()
            .platonNativeConfirm(
                isPresented: platonAlertBinding($pendingDeletePlan),
                title: pendingDeletePlan.map {
                    "Delete \($0.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))'s workout?"
                } ?? "Delete workout?",
                message: pendingDeletePlan.map { plan in
                    // Patch 295: name everything that goes
                    // (and what stays).
                    deleteWorkoutWarning(
                        plan: plan,
                        dayName: plan.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()),
                        workoutLabel: plan.workoutName.isEmpty ? "this workout" : "\(plan.workoutName)")
                } ?? "",
                confirmLabel: "Delete workout",
                destructive: true,
                onConfirm: {
                    if let plan = pendingDeletePlan {
                        deleteWorkout(for: plan)
                    }
                },
                clear: { pendingDeletePlan = nil })
    }

    // Patch 548: schedule sections extracted from `body`
    // so each type-checks as its own expression (the giant
    // body timed out the compiler). Layout, gating, and
    // state reads are identical; only the split is new.
    @ViewBuilder
    private var scheduleSetupCard: some View {
        if activeProgram == nil {
            // Patch 206 (F165): the shared `PlatonCard`
            // (was the bespoke `.pgm-setup` surface).
            // Title title3 bold; subtitle sub medium
            // muted; the 4pt stack spacing is the
            // title/subtitle gap. No bottom margin
            // added: the parent stack's gap already
            // provides the separation.
            PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                Text("No workout program yet")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingRow)
                Text(programs.isEmpty
                    ? "Your week is built from a program you create — answer a few questions and the app builds your training days around your schedule, your equipment and any injuries. Until then, every day is a rest day."
                    : "You have saved programs, but none is active — this week has no plan until one is. Activate a saved program, or build a new one.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                Button("Set up your program") { showProgramWizard = true }
                    .platonPrimary()
                    .padding(.top, PlatonLayout.space10)
                if !programs.isEmpty {
                    // Patch 206 (F166): the shared
                    // secondary geometry (was a ~76pt
                    // bespoke ghost button).
                    Button("See all programs") { showPrograms = true }
                        .platonSecondary()
                        .padding(.top, PlatonLayout.space6)
                }
            }
            }
        }
    }

    @ViewBuilder
    private var scheduleWeekList: some View {
        if weekPlans.isEmpty {
            // Patch 100 Delta 3 (beauty #11): avatar
            // form. The program-setup card above is
            // the existing action for the no-program
            // case — no destination invented here.
            PlatonEmptyState(icon: "philosopher", title: "No workouts this week", message: "No workouts scheduled this week.")
        } else {
            // Patch 419 (speed 6): bucket the week's
            // sessions/activities once per render —
            // each day row used to rescan the full
            // history three times (21 scans).
            let scheduleData = scheduleDayData
            // Patch 447: PR counts for the week's
            // completed days, one history pass for
            // the whole schedule (Patch 264's
            // counter), so each Complete card can
            // carry its trophy count again.
            let weekPRCounts = weekPRCounts(
                sessions: scheduleData.values.flatMap(\.sessions),
                allSessions: sessions)
            // Patch 553: the real day cards, hold and
            // drag in place. Dates are fixed slots;
            // dropping on another day trades the two
            // assignments, this week only. The tip
            // anchors to the first workout day card.
            let tipAnchorID = weekPlans.first(where: { !$0.isRest })?.id
            // Patch 740: schedule-only density so the
            // whole week (mesocycle card + Mon-Sun)
            // fits one window at rest — Sunday Rest
            // sat half behind the tab pill, washed by
            // the bottom fade (Jan 2 Simulator). List
            // spacing 9.5 -> 6.5, collapsed card
            // vertical padding 6.5 -> 4.5 (dayRow),
            // pager -4 vertical (scheduleWeekPager):
            // ~54pt reclaimed, uniform on every day,
            // type/margin/tab order untouched.
            HoldDragReorderList(
                items: weekPlans,
                spacing: 6.5,
                shiftsNeighbours: false,
                isDraggable: { plan in
                    expandedDay == nil
                        || !Calendar.current.isDate(plan.date, inSameDayAs: expandedDay ?? plan.date)
                },
                accessibilityName: { plan in
                    plan.workoutName.isEmpty
                        ? (plan.isRest ? "Rest day" : "Workout")
                        : scheduleDisplayName(plan.workoutName)
                },
                onDraggingChanged: { dragging in
                    scheduleReorderDragging = dragging
                    if dragging {
                        scheduleReorderTip.invalidate(reason: .actionPerformed)
                    }
                },
                onCommit: { from, to, _ in
                    commitScheduleHoldDrag(from: from, to: to)
                },
                // Patch 699: handle on the day body only —
                // whole pill except chevron/kebab drags.
                gestureOnWholeRow: false
            ) { plan, _, handle in
                let dayData = scheduleData[plan.date.dayStart]
                if plan.id == tipAnchorID {
                    dayRow(plan, data: dayData, prCounts: weekPRCounts, dragHandle: handle)
                        .popoverTip(scheduleReorderTip, arrowEdge: .top) { _ in
                            scheduleReorderTip.invalidate(reason: .actionPerformed)
                        }
                } else {
                    dayRow(plan, data: dayData, prCounts: weekPRCounts, dragHandle: handle)
                }
            }
        }
    }

    /// Patch 100 (M28): the session for a date, preferring
    /// the record that actually holds exercises. Two
    /// sessions can share a day (the M28 duplicate); every
    /// first-match lookup must prefer the non-empty one, so
    /// an empty record never masks the finished workout or
    /// the plan count. Falls back to the only record when
    /// every same-day session is empty.
    private func session(for date: Date) -> WorkoutSession? {
        // Patch 279 (QA W1): accessory sessions never mask
        // the day's main workout.
        let sameDay = sessions.filter { $0.date.isSameDay(as: date) && $0.isAccessoryWorkout != true }
        return sameDay.first(where: { !$0.exercises.isEmpty }) ?? sameDay.first
    }

    /// Patch 547: the exact session a Preview/Review was
    /// opened for, by stable identity (Patch 522). Nil id
    /// keeps the ordinary one-session resolution.
    private func session(for date: Date, id: UUID?) -> WorkoutSession? {
        guard let id else { return session(for: date) }
        return sessions.first { $0.sessionUUID == id && $0.date.isSameDay(as: date) }
            ?? session(for: date)
    }

    /// Patch 547: start a second workout on a completed
    /// day. Fresh live session only — existingSession nil,
    /// so Finish inserts its own record (Patch 522) and
    /// the morning session is never touched. Program
    /// weekday nil + save-scope ask suppressed: this-day
    /// only by nature, the repeating program never
    /// changes. Overwrite warning reuses the fresh-start
    /// dialog; a matching in-progress snapshot resumes.
    private func startSecondWorkout(name: String, date: Date, template: [LoggedExercise]) {
        if let snapshot = inProgressSnapshot,
           !snapshot.matches(workoutName: name, date: date,
                             isAccessory: false, reviewedSessionDate: nil) {
            pendingOverwriteWorkout = (name: name, date: date, template: template, isAccessory: false, programWeekday: nil, suppressSaveScope: true)
            showOverwriteWarning = true
            return
        }
        liveWorkoutName = name
        liveIsAccessory = false
        liveSuppressSaveScope = true
        liveProgramWeekday = nil
        liveWorkoutDate = date
        liveWorkoutTemplate = template
        if let snapshot = inProgressSnapshot,
           snapshot.matches(workoutName: name, date: date,
                            isAccessory: false, reviewedSessionDate: nil) {
            liveResumeSnapshot = snapshot
        } else {
            liveResumeSnapshot = nil
        }
        showLiveWorkout = true
    }

    private func buildWeekIfNeeded() {
        // Rebuild when the week rolls over or the week-start
        // preference changes; otherwise the schedule goes stale
        // (the view stays alive across tab switches). Rebuilding
        // also resets the week's reorder/swap/delete edits, which
        // is correct for a new week — edits are persisted into the
        // program by savePlanEdits, so a rebuild restores them.
        guard weekPlans.isEmpty || builtWeekStart != weekStart else { return }
        builtWeekStart = weekStart
        builtForProgramID = activeProgram?.persistentModelID
        let calendar = Calendar.current
        weekPlans = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: weekStart) else { return nil }
            let weekday = calendar.component(.weekday, from: date)
            let session = session(for: date)
            // Patch 99.11: day-only additions for this date,
            // appended after the template exercises in
            // insertion order, flagged so `savePlanEdits`
            // never writes them into the program. The row id
            // survives rebuilds (it is the store record's id),
            // so menu actions keep addressing the same row.
            let dayOnlyPairs = dayAdditions
                .filter { calendar.startOfDay(for: $0.date).isSameDay(as: date) }
                .sorted { $0.orderIndex < $1.orderIndex }
                .map { addition -> (planIndex: Int?, row: ProgramExercise) in
                    var row = ProgramExercise(
                        exerciseId: addition.exerciseId,
                        sets: addition.sets,
                        repRangeLower: addition.repRangeLower,
                        repRangeUpper: addition.repRangeUpper,
                        note: addition.note,
                        isSupersetWithNext: addition.isSupersetWithNext,
                        isDayOnly: true
                    )
                    row.id = addition.rowId
                    return (addition.planIndex, row)
                }
            // Patch 269: a day-only row carrying a full-plan
            // position (`planIndex`, written by the schedule
            // sync) rebuilds in that spot — a day-only
            // exercise dragged between template exercises
            // stays there. Rows without one (the +New builder,
            // saved-workout pick, pre-269 records) keep the
            // old rule: appended after the template in
            // insertion order. Positioned rows insert in
            // ascending plan order, which reconstructs the
            // exact plan they were synced from.
            func mergedPlan(
                template: [ProgramExercise],
                storedTemplateIds: Set<UUID> = []
            ) -> [ProgramExercise] {
                var result = template
                // Patch 505: a record whose row id is a
                // template row's id is a date-scoped link
                // override, not an extra exercise — it
                // carries the template row's superset link
                // for THIS date when it differs from the
                // repeating template (a group spanning
                // template + day-only rows). Without it,
                // `savePlanEdits` cleared that link in the
                // template and the rebuild broke the group
                // the moment it was created.
                let additions = dayOnlyPairs.filter {
                    !storedTemplateIds.contains($0.row.id)
                }
                let positioned = additions
                    .filter { $0.planIndex != nil }
                    .sorted { ($0.planIndex ?? 0) < ($1.planIndex ?? 0) }
                for pair in positioned {
                    let index = min(max(pair.planIndex ?? 0, 0), result.count)
                    result.insert(pair.row, at: index)
                }
                for pair in additions where pair.planIndex == nil {
                    result.append(pair.row)
                }
                for pair in dayOnlyPairs
                where storedTemplateIds.contains(pair.row.id) {
                    if let index = result.firstIndex(where: {
                        $0.id == pair.row.id && !$0.isDayOnly
                    }) {
                        result[index].isSupersetWithNext =
                            pair.row.isSupersetWithNext
                    }
                }
                return result
            }
            // Patch 100: a day-only name (Add Workout pick /
            // +New builder) wins over the template name for
            // this date only, and turns a rest day into a
            // training day for this date only. The repeating
            // template is untouched.
            let dayNameRecord = dayNames.first { $0.date.isSameDay(as: date) }
            let dayOnlyName = dayNameRecord?.name
            // Patch 529: a replaces-template record is the
            // date's whole assignment (drag reorder, this
            // week only) — template name/rest/exercises are
            // ignored for this date, and the date's
            // day-only rows are its exercises, in plan
            // order. Next week has no such record, so the
            // program stands as written.
            if let dayNameRecord, dayNameRecord.replacesTemplate == true {
                // planIndex is the written order; rows
                // without one keep insertion order after.
                let ordered = dayOnlyPairs.filter { $0.planIndex != nil }
                    .sorted { ($0.planIndex ?? 0) < ($1.planIndex ?? 0) }
                    .map(\.row)
                    + dayOnlyPairs.filter { $0.planIndex == nil }.map(\.row)
                // Patch 730: this-week-only only when
                // the override actually diverges from
                // the template assignment for the
                // weekday (name/rest/exercises by
                // content — `sameAssignment`). An
                // override dragged back to exactly the
                // template reads as template, no chip.
                // With no template day at all, the
                // date assignment stands alone and
                // does not repeat, so it is labelled.
                var plan = WeekDayPlan(
                    date: date,
                    workoutName: dayNameRecord.name,
                    isRest: dayNameRecord.isRestOverride ?? false,
                    exercises: ordered,
                    source: .thisWeekOnly
                )
                if let day = activeProgram?.day(forWeekday: weekday),
                   sameAssignment(plan, templateAssignment(day, date: date)) {
                    plan.source = .template
                }
                return plan
            }
            if let day = activeProgram?.day(forWeekday: weekday) {
                // Patch 331: a rest day's stored exercises
                // are hidden template rows — merging them
                // leaked them into day-only workouts and
                // the rest card's count.
                let merged = mergedPlan(
                    template: day.isRest ? [] : day.exercises,
                    storedTemplateIds: Set(day.exercises.map(\.id)))
                // Patch 730: the template day diverges
                // for this date only when a day-only
                // name renames it (or turns a rest day
                // into a training day), day-only
                // exercises ride along, or a
                // date-scoped superset-link override
                // (Patch 505) differs from the stored
                // template link. Otherwise the row is
                // the repeating template as written.
                let storedTemplateIds = Set(day.exercises.map(\.id))
                let linkOverrideDiverges = dayOnlyPairs.contains { pair in
                    storedTemplateIds.contains(pair.row.id)
                        && day.exercises.first(where: { $0.id == pair.row.id })?.isSupersetWithNext != pair.row.isSupersetWithNext
                }
                let nameDiverges = dayOnlyName != nil
                    && (day.isRest || dayOnlyName != day.workoutName)
                let diverges = nameDiverges
                    || merged.contains(where: { $0.isDayOnly })
                    || linkOverrideDiverges
                return WeekDayPlan(
                    date: date,
                    workoutName: dayOnlyName ?? (day.isRest ? "" : day.workoutName),
                    isRest: dayOnlyName == nil && day.isRest,
                    exercises: merged,
                    source: diverges ? .thisWeekOnly : .template
                )
            }
            // Patch 730: no program day for this
            // weekday. A day-only name or day-only
            // exercises are a this-week-only assignment;
            // otherwise the row's name is the recorded
            // session's, and a plain empty/rest day
            // has nothing to label.
            let merged = mergedPlan(template: [])
            let fallbackSource: WeekDayPlanSource =
                (dayOnlyName != nil || merged.contains(where: { $0.isDayOnly }))
                ? .thisWeekOnly
                : (session != nil ? .recorded : .template)
            return WeekDayPlan(date: date, workoutName: dayOnlyName ?? session?.workoutName ?? "", isRest: dayOnlyName == nil && session == nil && weekday == 1, exercises: merged, source: fallbackSource)
        }
    }

    /// Rewrites the day-only addition store from the live
    /// `weekPlans` (Patch 99.11): every plan mutation ends
    /// here alongside `savePlanEdits`, so the store always
    /// matches what the schedule shows. Replace-all per date
    /// (delete the date's records, re-insert the day's
    /// day-only rows) — mutations are atomic per handler,
    /// so no merge is needed. Guarded on a built week: an
    /// empty `weekPlans` means "not built yet", never "no
    /// additions", and must not wipe the store.
    /// Patch 269: returns the checked save's result so the
    /// reorder handler can roll the in-memory week back on
    /// failure (the plain failure alert is
    /// `platonSaveChecked`'s). Existing callers ignore it.
    @discardableResult
    private func syncDayOnlyAdditions() -> Bool {
        guard !weekPlans.isEmpty else { return true }
        let calendar = Calendar.current
        for plan in weekPlans {
            let dayStart = calendar.startOfDay(for: plan.date)
            for record in dayAdditions where calendar.startOfDay(for: record.date) == dayStart {
                modelContext.delete(record)
            }
            for (offset, row) in plan.exercises.enumerated() where row.isDayOnly {
                modelContext.insert(DayPlanAddition(
                    date: dayStart,
                    rowId: row.id,
                    exerciseId: row.exerciseId,
                    sets: row.sets,
                    repRangeLower: row.repRangeLower,
                    repRangeUpper: row.repRangeUpper,
                    note: row.note,
                    isSupersetWithNext: row.isSupersetWithNext,
                    orderIndex: offset,
                    // Patch 269: the row's full-plan
                    // position, so the next rebuild keeps a
                    // dragged day-only row where it landed.
                    planIndex: offset
                ))
            }
            // Patch 505: date-scoped link overrides (see
            // `mergedPlan`) — a template row whose plan
            // link differs from the stored template link
            // (grouped with a day-only row, or ungrouped
            // for this date only) records that link under
            // its own row id, so the rebuild restores the
            // group instead of breaking it.
            let weekday = calendar.component(.weekday, from: plan.date)
            if let stored = activeProgram?.day(forWeekday: weekday)?.exercises {
                for (offset, row) in plan.exercises.enumerated()
                where !row.isDayOnly {
                    guard let storedRow = stored.first(where: { $0.id == row.id }),
                          storedRow.isSupersetWithNext != row.isSupersetWithNext
                    else { continue }
                    modelContext.insert(DayPlanAddition(
                        date: dayStart,
                        rowId: row.id,
                        exerciseId: row.exerciseId,
                        sets: row.sets,
                        repRangeLower: row.repRangeLower,
                        repRangeUpper: row.repRangeUpper,
                        note: row.note,
                        isSupersetWithNext: row.isSupersetWithNext,
                        orderIndex: offset,
                        planIndex: offset
                    ))
                }
            }
        }
        return modelContext.platonSaveChecked()
    }

    /// Persists the current week plans back into the active program,
    /// matched by weekday. Called after reorder/swap/delete so the
    /// next rebuild (new week, relaunch) restores the edits.
    /// Guard: the week plans were built from one program
    /// (`builtForProgramID`); if a different program is active
    /// now, the plans are stale and must never be written into
    /// it — rebuild from the current program instead. No model
    /// change is involved: identity comes from SwiftData's
    /// `persistentModelID` on the existing model.
    /// Patch 206 (F150): `ignoringDayOnlyNameFor` forces the
    /// template write for one date even when a day-only name
    /// record exists for it — `deleteWorkout` passes its date,
    /// because it deletes the day-only record in the same
    /// unsaved context (the @Query still shows it) and the
    /// cleared name/rest MUST reach the template.
    /// Patch 269: returns the checked save's result (see
    /// `syncDayOnlyAdditions`). No program / stale-program
    /// rebuild both report true: nothing was written and the
    /// rebuilt week already stands, so a caller must not
    /// roll it back.
    @discardableResult
    private func savePlanEdits(ignoringDayOnlyNameFor forcedDate: Date? = nil, skippingDates: Set<Date> = []) -> Bool {
        guard let program = activeProgram else { return true }
        guard activeProgram?.persistentModelID == builtForProgramID else {
            builtWeekStart = nil
            buildWeekIfNeeded()
            return true
        }
        var days = program.days
        for plan in weekPlans {
            // Patch 529: a replaces-template date (drag
            // reorder, this week only) never writes the
            // repeating template — name, rest and exercises
            // all belong to the date override, so an
            // unrelated schedule edit cannot make the
            // one-week move permanent.
            if skippingDates.contains(Calendar.current.startOfDay(for: plan.date))
                || dayNames.contains(where: {
                    $0.date.isSameDay(as: plan.date) && $0.replacesTemplate == true
                }) {
                continue
            }
            let weekday = Calendar.current.component(.weekday, from: plan.date)
            // Patch 99.11: day-only rows never reach the
            // template — only the repeating rows are written
            // back. A template row whose forward superset link
            // pointed at a day-only row has its link cleared,
            // or the template would carry a dangling link to
            // a row it does not contain.
            // Patch 269: the link repair covers every
            // template row, not only the last — a superset
            // group spanning template + day-only rows (now
            // reachable mid-plan by dragging the group as a
            // unit) must not leave a template link pointing
            // at the next template row, which was never in
            // the group.
            // Patch 505: template links re-derive over the
            // template survivors of each plan group. A
            // weekly group with a day-only row between its
            // members keeps its weekly link (any unrelated
            // plan edit used to clear it), while a group
            // whose other member is day-only only clears —
            // that date's link rides the override record
            // `syncDayOnlyAdditions` writes instead.
            let templateIndices = plan.exercises.indices.filter {
                !plan.exercises[$0].isDayOnly
            }
            let templateLinks = ExerciseReorder.relinkedAfterRemoval(
                linkedWithNext: plan.exercises.map(\.isSupersetWithNext),
                keptIndices: templateIndices)
            var templateRows: [ProgramExercise] = []
            for (position, rowIndex) in templateIndices.enumerated() {
                var templateRow = plan.exercises[rowIndex]
                templateRow.isSupersetWithNext = templateLinks[position]
                templateRows.append(templateRow)
            }
            // Patch 206 (F150): a date carrying a day-only name
            // (`DayPlanName`) folded that one-off name/rest into
            // the plan at build time — writing them back here
            // made the one-off workout permanent every week on
            // ANY unrelated edit. For such a date only the
            // template exercises are written; the template's
            // own name/rest stand. A missing template day for a
            // day-only date is appended as a rest day carrying
            // the template rows, never the day-only name.
            let hasDayOnlyName = dayNames.contains { $0.date.isSameDay(as: plan.date) }
                && !(forcedDate?.isSameDay(as: plan.date) ?? false)
            if let index = days.firstIndex(where: { $0.weekday == weekday }) {
                if !hasDayOnlyName {
                    // Patch 264: a rest plan carries an empty name
                    // at build time (the stored name is hidden,
                    // not deleted — see the day editor's
                    // `persist`). Writing that empty name back
                    // would erase the stored one on any unrelated
                    // schedule edit, so a rest day keeps its
                    // stored name here. The forced date is
                    // `deleteWorkout`, which really does clear it.
                    let isForcedDelete = forcedDate?.isSameDay(as: plan.date) ?? false
                    if !(plan.isRest && plan.workoutName.isEmpty && !isForcedDelete) {
                        days[index].workoutName = plan.workoutName
                    }
                    days[index].isRest = plan.isRest
                }
                // Patch 331: preserve a rest day's hidden
                // template rows — the plan no longer carries
                // them (above), so writing templateRows here
                // would erase them on any schedule edit.
                let isForced = forcedDate?.isSameDay(as: plan.date) ?? false
                if !(days[index].isRest && templateRows.isEmpty && !isForced) {
                    days[index].exercises = templateRows
                }
            } else if hasDayOnlyName {
                days.append(ProgramDay(weekday: weekday, workoutName: "", isRest: true, exercises: templateRows))
            } else {
                days.append(ProgramDay(weekday: weekday, workoutName: plan.workoutName, isRest: plan.isRest, exercises: templateRows))
            }
        }
        program.days = days
        return modelContext.platonSaveChecked()
    }

    /// Patch 295: persist a week-plan mutation, rolling the
    /// in-memory week back (and re-persisting it) when either
    /// checked save fails — the schedule/preview never shows
    /// an edit that did not save. The plain failure alert is
    /// the global topmost one; no local double.
    @discardableResult
    private func persistPlanMutation(before: [WeekDayPlan]) -> Bool {
        let savedPlan = savePlanEdits()
        let savedDayOnly = syncDayOnlyAdditions()
        if !savedPlan || !savedDayOnly {
            weekPlans = before
            savePlanEdits()
            syncDayOnlyAdditions()
            return false
        }
        return true
    }

    /// Adds one exercise to a program day from the standalone
    /// Library (Patch 99). Mirrors the day editor's picker
    /// write (dedupe, 3 sets, default rep range) and persists
    /// through `savePlanEdits`, so the next rebuild restores
    /// it. A week with no program yet gets one created, the
    /// same on-demand creation `openDayEditor` performs. A
    /// rest day becomes a training day, named "Workout" when
    /// it has no name yet (Patch 99.5). The live workout is deliberately NOT a
    /// destination here: while a live session is open it
    /// covers the tab, and it already has its own add sheet.
    @discardableResult
    private func addLibraryExercise(_ entry: ExerciseEntry, toWeekday weekday: Int) -> Bool {
        if activeProgram == nil {
            let program = TrainingProgram(name: "My Program", isCustom: true, isActive: true, days: blankProgram())
            modelContext.insert(program)
            guard modelContext.platonSaveChecked() else { return false }
            builtWeekStart = nil
            buildWeekIfNeeded()
        }
        guard let index = weekPlans.firstIndex(where: { Calendar.current.component(.weekday, from: $0.date) == weekday }) else { return false }
        // Reference dedupe (same rule as the day-editor picker):
        // an exercise already on the day is not added twice.
        guard !weekPlans[index].exercises.contains(where: { $0.exerciseId == entry.id }) else { return false }
        let beforePlans = weekPlans
        let range = defaultRepRange(for: entry) ?? 8...12
        weekPlans[index].exercises.append(ProgramExercise(exerciseId: entry.id, sets: 3, repRangeLower: range.lowerBound, repRangeUpper: range.upperBound))
        if weekPlans[index].isRest {
            weekPlans[index].isRest = false
            // Patch 99.5: a converted rest day is named
            // "Workout" unless it already has a name — leaving
            // it blank left the schedule row empty.
            if weekPlans[index].workoutName.isEmpty {
                weekPlans[index].workoutName = "Workout"
            }
        }
        // Patch 100 (Library-add correction): this add shows
        // the exercise as a plain row on the day — it opens
        // no edit-sets-and-reps card/menu. Editing stays via
        // the row's kebab menu. The `onChange(days)` rebuild
        // backstop re-derives the schedule from the saved
        // template once the @Query refresh lands.
        // Patch 295: report the save truthfully.
        return persistPlanMutation(before: beforePlans)
    }

    /// Adds one Library exercise to each of the given weekdays
    /// (Patch 99.4), returning the weekdays it actually landed
    /// on — days that already list the exercise are skipped by
    /// the dedupe guard and absent from the result, so the
    /// detail's confirmation can tell "added" from
    /// "already there".
    private func addLibraryExercise(_ entry: ExerciseEntry, toWeekdays weekdays: [Int]) -> [Int] {
        weekdays.filter { addLibraryExercise(entry, toWeekday: $0) }
    }

    /// Adds one exercise to a single DATE from the preview `+`
    /// (Patch 99.11): the day being viewed only, never the
    /// repeating template. A finished day grows its recorded
    /// session — the row shows at once with unperformed sets,
    /// editable from the menu; a planned day grows a day-only
    /// plan row, persisted in the additions store (the
    /// template is untouched). A rest day becomes a training
    /// day named "Workout" when it has no name (the Patch
    /// 99.5 rule). Duplicates are refused, mirroring the
    /// picker dedupe.
    private func addDayExercise(_ entry: ExerciseEntry, date: Date) {
        if let session = session(for: date) {
            guard !session.exercises.contains(where: { $0.exerciseId == entry.id }) else { return }
            var exercises = session.exercises
            exercises.append(LoggedExercise(
                exerciseId: entry.id,
                exerciseName: entry.name,
                sets: Array(repeating: LoggedSet(), count: 3)
            ))
            session.exercises = exercises
            modelContext.platonSaveChecked()
            return
        }
        guard let index = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }) else { return }
        guard !weekPlans[index].exercises.contains(where: { $0.exerciseId == entry.id }) else { return }
        let beforePlans = weekPlans
        let range = defaultRepRange(for: entry) ?? 8...12
        weekPlans[index].exercises.append(ProgramExercise(
            exerciseId: entry.id, sets: 3,
            repRangeLower: range.lowerBound, repRangeUpper: range.upperBound,
            isDayOnly: true
        ))
        if weekPlans[index].isRest {
            weekPlans[index].isRest = false
            if weekPlans[index].workoutName.isEmpty {
                weekPlans[index].workoutName = "Workout"
            }
        }
        persistPlanMutation(before: beforePlans)
    }

    /// Patch 99.6: the preview kebab menu's plan mutations.
    /// Each resolves the day in the live `weekPlans` by date,
    /// mutates the plan's exercises, and persists through
    /// `savePlanEdits`, so the preview re-derives. The day
    /// itself is never flipped to rest here: removing the
    /// last exercise leaves an empty training day, exactly
    /// as the day editor does.

    /// Removes one plan exercise (menu Remove, after its
    /// confirmation dialog). The superset-link repair mirrors
    /// the live view's remove dialog: a previous exercise's
    /// forward link must not silently re-point at the next
    /// exercise once this one is gone.
    private func removePlanExercise(at index: Int, date: Date) {
        guard let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              weekPlans[planIndex].exercises.indices.contains(index) else { return }
        let beforePlans = weekPlans
        weekPlans[planIndex].exercises.remove(at: index)
        if index > 0 {
            weekPlans[planIndex].exercises[index - 1].isSupersetWithNext = false
        }
        persistPlanMutation(before: beforePlans)
    }

    /// Swaps one plan exercise for a library replacement
    /// (menu Swap): same spot, same sets and rep range, link
    /// kept — the swap sheet's own promise, and the live
    /// view's rule that the superset link is positional. The
    /// note is cleared, as in the live swap (it belonged to
    /// the old exercise).
    private func swapPlanExercise(at index: Int, with replacement: ExerciseEntry, date: Date) {
        guard let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              weekPlans[planIndex].exercises.indices.contains(index) else { return }
        let beforePlans = weekPlans
        // Patch 206 (F178): never swap in an exercise already
        // on the day (the sheet excludes them; this guards
        // every other caller).
        guard !weekPlans[planIndex].exercises.enumerated().contains(where: { $0.offset != index && $0.element.exerciseId == replacement.id }) else { return }
        weekPlans[planIndex].exercises[index].exerciseId = replacement.id
        weekPlans[planIndex].exercises[index].note = nil
        persistPlanMutation(before: beforePlans)
    }

    /// Edits one plan exercise's sets + rep range (menu Edit
    /// Sets & Reps): the day editor's clamping — From never
    /// passes To, To never drops below From.
    private func editPlanSets(at index: Int, sets: Int, lower: Int, upper: Int, date: Date) {
        guard let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              weekPlans[planIndex].exercises.indices.contains(index) else { return }
        let beforePlans = weekPlans
        weekPlans[planIndex].exercises[index].sets = sets
        weekPlans[planIndex].exercises[index].repRangeLower = min(lower, upper)
        weekPlans[planIndex].exercises[index].repRangeUpper = max(upper, lower)
        persistPlanMutation(before: beforePlans)
    }

    /// Removes one plan exercise from its superset group
    /// (menu "Remove from superset"): the live view's
    /// `removeFromSuperset` — its own forward link and the
    /// previous exercise's link are cleared, so it becomes a
    /// single and the rest of the group stays grouped.
    private func ungroupPlanExercise(at index: Int, date: Date) {
        guard let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              weekPlans[planIndex].exercises.indices.contains(index) else { return }
        let beforePlans = weekPlans
        weekPlans[planIndex].exercises[index].isSupersetWithNext = false
        if index > 0 {
            weekPlans[planIndex].exercises[index - 1].isSupersetWithNext = false
        }
        if persistPlanMutation(before: beforePlans) {
            syncRecordedLinksToPlan(date: date)
        }
    }

    /// Patch 505: a completed day's preview rows render
    /// the RECORDED links, while its menu edits the plan
    /// — grouping there saved next week's plan but the
    /// card on screen never grouped, so it read as not
    /// saving. Mirror the plan grouping onto the
    /// recorded rows that claim plan rows (adjacent
    /// neighbours only, recorded order and sets
    /// untouched; see `sessionLinksMatchingPlan`).
    private func syncRecordedLinksToPlan(date: Date) {
        guard let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }),
              let session = session(for: date),
              !session.exercises.isEmpty else { return }
        var exercises = session.exercises
        let links = ExerciseReorder.sessionLinksMatchingPlan(
            planIds: plan.exercises.map(\.exerciseId),
            planLinked: plan.exercises.map(\.isSupersetWithNext),
            sessionIds: exercises.map(\.exerciseId),
            sessionLinked: exercises.map(\.isSupersetWithNext))
        guard links != exercises.map(\.isSupersetWithNext) else { return }
        for index in exercises.indices {
            exercises[index].isSupersetWithNext = links[index]
        }
        session.exercises = exercises
        modelContext.platonSaveChecked()
    }

    /// Patch 505: the originating program weekday for a
    /// recorded session, when the day's plan carries the
    /// session's name (a day-only name override renames
    /// both) — the program day itself may be named
    /// differently, and the name guard then silently
    /// skipped the program copy of the grouping.
    private func originatingWeekday(forSession session: WorkoutSession, date: Date) -> Int? {
        guard let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }),
              plan.workoutName == session.workoutName
                || (plan.workoutName.isEmpty && session.workoutName == "Workout")
        else { return nil }
        return Calendar.current.component(.weekday, from: date)
    }

    /// Merges the source exercise's group with the partner
    /// exercise's group (menu "Create superset with..."): the live
    /// view's `groupSuperset` over program flags — the partner
    /// group's items are appended to the source group's items,
    /// the merged run is inserted at the source group's
    /// position (non-adjacent groups reorder, as in the
    /// reference splice), and the merged run is chain-linked.
    /// Same-group picks are a no-op.
    private func groupPlanSuperset(source sourceIndex: Int, partner partnerIndex: Int, date: Date) {
        guard let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              weekPlans[planIndex].exercises.indices.contains(sourceIndex),
              weekPlans[planIndex].exercises.indices.contains(partnerIndex),
              sourceIndex != partnerIndex else { return }
        let beforePlans = weekPlans
        var exercises = weekPlans[planIndex].exercises
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in exercises.indices {
            current.append(index)
            if !exercises[index].isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        guard let srcGroup = groups.first(where: { $0.contains(sourceIndex) }),
              let dstGroup = groups.first(where: { $0.contains(partnerIndex) }),
              srcGroup != dstGroup else { return }
        // Patch 248: group forms at the FIRST member's
        // position, members in original order — grouping
        // from a later exercise no longer jumps the group
        // to that exercise or reshuffles the list.
        let srcStart = min(srcGroup.min() ?? sourceIndex, dstGroup.min() ?? partnerIndex)
        var merged: [ProgramExercise] = (srcGroup + dstGroup).sorted().map { exercises[$0] }
        // Patch 248: rounds = max member sets; pad every
        // member to the round count so header and table agree.
        let rounds = merged.map(\.sets).max() ?? 0
        for i in merged.indices {
            merged[i].isSupersetWithNext = i < merged.count - 1
            merged[i].sets = rounds
        }
        let removed = Set(srcGroup + dstGroup)
        var result: [ProgramExercise] = []
        var inserted = false
        for (i, exercise) in exercises.enumerated() {
            if removed.contains(i) {
                if i == srcStart, !inserted {
                    result.append(contentsOf: merged)
                    inserted = true
                }
                continue
            }
            result.append(exercise)
        }
        if !inserted { result.append(contentsOf: merged) }
        exercises = result
        weekPlans[planIndex].exercises = exercises
        if persistPlanMutation(before: beforePlans) {
            syncRecordedLinksToPlan(date: date)
        }
    }

    // MARK: - Recorded-session menu actions (Patch 99.10)

    /// Removes one RECORDED exercise from a finished
    /// workout (preview menu on a session row with no plan
    /// match): the `LoggedExercise` leaves the session.
    /// The previous exercise's superset link is cleared,
    /// as in `removePlanExercise`. Sessions store
    /// exercises as JSON (`WorkoutSession.exercises` is a
    /// computed accessor), so the array is read once,
    /// mutated, and written back, then saved.
    private func removeSessionExercise(at index: Int, date: Date, sessionID: UUID? = nil) {
        guard let session = session(for: date, id: sessionID),
              session.exercises.indices.contains(index) else { return }
        var exercises = session.exercises
        // Patch 206 (F151): tombstone the removed id
        // (duplicate-guarded, idempotent with the preview
        // side) so the Review seed cannot resurrect the
        // template row for this exercise.
        let removedId = exercises[index].exerciseId
        if !session.removedExerciseIds.contains(removedId) {
            session.removedExerciseIds = session.removedExerciseIds + [removedId]
        }
        exercises.remove(at: index)
        if index > 0 {
            exercises[index - 1].isSupersetWithNext = false
        }
        session.exercises = exercises
        modelContext.platonSaveChecked()
    }

    /// Swaps one RECORDED exercise for a library
    /// replacement (menu Swap): same spot, recorded sets
    /// kept, note cleared (it belonged to the old
    /// exercise) — the plan swap's rule, over the
    /// session. Both the id and the stored name change:
    /// session rows carry the name directly.
    private func swapSessionExercise(at index: Int, with replacement: ExerciseEntry, date: Date, sessionID: UUID? = nil) {
        guard let session = session(for: date, id: sessionID),
              session.exercises.indices.contains(index) else { return }
        var exercises = session.exercises
        // Patch 206 (F178): never swap in an exercise already
        // recorded in this session.
        guard !exercises.enumerated().contains(where: { $0.offset != index && $0.element.exerciseId == replacement.id }) else { return }
        // Patch 206 (F151): tombstone the swapped-out id
        // (duplicate-guarded) so its template row cannot
        // resurrect in the Review seed.
        let swappedOutId = exercises[index].exerciseId
        if swappedOutId != replacement.id, !session.removedExerciseIds.contains(swappedOutId) {
            session.removedExerciseIds = session.removedExerciseIds + [swappedOutId]
        }
        exercises[index].exerciseId = replacement.id
        exercises[index].exerciseName = replacement.name
        exercises[index].note = nil
        session.exercises = exercises
        modelContext.platonSaveChecked()
    }

    /// Edits one RECORDED exercise's sets + reps (menu
    /// Edit Sets & Reps): the recorded sets resize to
    /// `sets`, and every set's reps become `reps` —
    /// recorded sets have no rep range, so the one value
    /// applies uniformly. Each set's weight, type, notes,
    /// and recorded hold duration are kept; new sets start uncompleted at 0 lb.
    private func editSessionSets(at index: Int, sets: Int, reps: Int, date: Date, sessionID: UUID? = nil) {
        guard let session = session(for: date, id: sessionID),
              session.exercises.indices.contains(index) else { return }
        var exercises = session.exercises
        var recorded = exercises[index].sets
        // Patch 185.1 (F127): preserve each set's recorded
        // hold duration (`seconds`) — rebuilding without it
        // defaulted every hold time to nil on save.
        recorded = recorded.map { LoggedSet(weight: $0.weight, reps: reps, type: $0.type, effort: $0.effort, note: $0.note, isComplete: $0.isComplete, seconds: $0.seconds) }
        while recorded.count < sets {
            recorded.append(LoggedSet(weight: 0, reps: reps, type: .working, isComplete: false))
        }
        while recorded.count > sets {
            recorded.removeLast()
        }
        exercises[index].sets = recorded
        session.exercises = exercises
        modelContext.platonSaveChecked()
    }

    /// Removes one RECORDED exercise from its superset
    /// group (menu "Remove from superset"): the live
    /// view's `removeFromSuperset` — its own forward link
    /// and the previous exercise's link are cleared, so it
    /// becomes a single and the rest of the group stays
    /// grouped. Recorded order never moves.
    private func ungroupSessionExercise(at index: Int, date: Date, sessionID: UUID? = nil) {
        guard let session = session(for: date, id: sessionID),
              session.exercises.indices.contains(index) else { return }
        var exercises = session.exercises
        exercises[index].isSupersetWithNext = false
        if index > 0 {
            exercises[index - 1].isSupersetWithNext = false
        }
        session.exercises = exercises
        modelContext.platonSaveChecked()
        // Patch 385: ungrouping a recorded exercise also
        // ungroups it in the program, so next week does not
        // resurrect a superset he just removed.
        persistSupersetUngroupToProgram(
            activeProgram, date: date, workoutName: session.workoutName,
            live: exercises, liveIndex: index, isAccessory: false,
            context: modelContext,
            originatingWeekday: originatingWeekday(forSession: session, date: date))
    }

    /// Groups two ADJACENT recorded exercises (menu
    /// "Create superset with..."): the earlier row's forward link
    /// is set, so the two share one card. Only adjacent
    /// rows link — recorded order never moves, and a
    /// forward link chains positionally, so a distant
    /// pick would swallow everything between. The picker
    /// only offers neighbors, and this guard enforces it.
    private func groupSessionSuperset(source sourceIndex: Int, partner partnerIndex: Int, date: Date, sessionID: UUID? = nil) {
        guard let session = session(for: date, id: sessionID),
              session.exercises.indices.contains(sourceIndex),
              session.exercises.indices.contains(partnerIndex),
              abs(sourceIndex - partnerIndex) == 1 else { return }
        var exercises = session.exercises
        exercises[min(sourceIndex, partnerIndex)].isSupersetWithNext = true
        session.exercises = exercises
        modelContext.platonSaveChecked()
        // Patch 385: the grouping also lands in the program
        // day, so next week's workout opens supersetted.
        persistSupersetGroupingToProgram(
            activeProgram, date: date, workoutName: session.workoutName,
            live: exercises, context: modelContext,
            originatingWeekday: originatingWeekday(forSession: session, date: date))
    }

    // MARK: - Exercise reorder (Patch 269)

    /// Applies one `ExerciseReorder` permutation to the
    /// day's plan and persists it (template through
    /// `savePlanEdits`, day-only rows + their full-plan
    /// positions through `syncDayOnlyAdditions`). Checked
    /// saves: on failure the in-memory week rolls back to
    /// the pre-drag order and re-persists it, and
    /// `platonSaveChecked` has already said so plainly —
    /// the preview never shows an order that did not save.
    /// False also means "no move" (dropped in place), so
    /// the drag snaps back.
    private func applyPlanReorder(
        _ result: (order: [Int], linked: [Bool])?, date: Date
    ) -> Bool {
        guard let result,
              let planIndex = weekPlans.firstIndex(where: { $0.date.isSameDay(as: date) }),
              ExerciseReorder.isValid(
                  order: result.order, linked: result.linked,
                  count: weekPlans[planIndex].exercises.count)
        else { return false }
        let before = weekPlans
        let exercises = weekPlans[planIndex].exercises
        withAnimation(PlatonMotion.spring) {
            weekPlans[planIndex].exercises = result.order.enumerated().map { position, oldIndex in
                var row = exercises[oldIndex]
                row.isSupersetWithNext = result.linked[position]
                return row
            }
        }
        let savedPlan = savePlanEdits()
        let savedDayOnly = syncDayOnlyAdditions()
        if !savedPlan || !savedDayOnly {
            weekPlans = before
            savePlanEdits()
            syncDayOnlyAdditions()
            return false
        }
        return true
    }

    /// Patch 269: preview accessibility move up/down on a
    /// plan row (one step; group-edge steps move the group).
    private func stepPlanExercise(at index: Int, direction: Int, date: Date) -> Bool {
        guard let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }) else { return false }
        return applyPlanReorder(
            ExerciseReorder.stepped(
                linkedWithNext: plan.exercises.map(\.isSupersetWithNext),
                index: index, direction: direction),
            date: date)
    }

    /// Applies one `ExerciseReorder` permutation to the
    /// recorded session and saves checked. On failure the
    /// context rollback inside `platonSave` restores the
    /// session object itself, so the preview re-derives the
    /// pre-drag order; the plain alert is
    /// `platonSaveChecked`'s.
    private func applySessionReorder(
        _ result: (order: [Int], linked: [Bool])?, date: Date, sessionID: UUID? = nil
    ) -> Bool {
        guard let result, let session = session(for: date, id: sessionID) else { return false }
        let exercises = session.exercises
        guard ExerciseReorder.isValid(order: result.order, linked: result.linked,
                                      count: exercises.count) else { return false }
        withAnimation(PlatonMotion.spring) {
            session.exercises = result.order.enumerated().map { position, oldIndex in
                var row = exercises[oldIndex]
                row.isSupersetWithNext = result.linked[position]
                return row
            }
        }
        return modelContext.platonSaveChecked()
    }

    /// Patch 269: preview accessibility move up/down on a
    /// recorded row.
    private func stepSessionExercise(at index: Int, direction: Int, date: Date, sessionID: UUID? = nil) -> Bool {
        guard let session = session(for: date, id: sessionID) else { return false }
        return applySessionReorder(
            ExerciseReorder.stepped(
                linkedWithNext: session.exercises.map(\.isSupersetWithNext),
                index: index, direction: direction),
            date: date, sessionID: sessionID)
    }

    /// Patch 529: days carrying a recorded workout, for
    /// the reorder confirmation (either drag surface).
    private var recordedReorderPlanIds: Set<UUID> {
        Set(weekPlans.filter { plan in
            sessions.contains { $0.date.isSameDay(as: plan.date) && $0.isAccessoryWorkout != true && !$0.exercises.isEmpty }
        }.map(\.id))
    }

    /// Patch 730: a program day as the schedule would
    /// show it with no date override — rest days show
    /// no name and no exercises (Patch 331's hidden
    /// rows). The yardstick an override is compared
    /// against for the "This week only" chip.
    private func templateAssignment(_ day: ProgramDay, date: Date) -> WeekDayPlan {
        WeekDayPlan(
            date: date,
            workoutName: day.isRest ? "" : day.workoutName,
            isRest: day.isRest,
            exercises: day.isRest ? [] : day.exercises,
            source: .template)
    }

    /// Patch 730: source for a date assignment just
    /// written in place (drag reorder, swap into an
    /// override date, delete on an override date) —
    /// those paths do not rebuild the week, so the
    /// flag is refreshed here or the chip would lag
    /// until the next rebuild. Same divergence rule
    /// as `buildWeekIfNeeded`; display only.
    private func overrideSource(for plan: WeekDayPlan) -> WeekDayPlanSource {
        let weekday = Calendar.current.component(.weekday, from: plan.date)
        guard let day = activeProgram?.day(forWeekday: weekday) else {
            return .thisWeekOnly
        }
        return sameAssignment(plan, templateAssignment(day, date: plan.date))
            ? .template : .thisWeekOnly
    }

    /// Patch 529: whether two assignments are the same
    /// workout (name, rest, and exercise rows by content —
    /// row ids and day-only flags are storage, not identity).
    private func sameAssignment(_ a: WeekDayPlan, _ b: WeekDayPlan) -> Bool {
        guard a.workoutName == b.workoutName, a.isRest == b.isRest,
              a.exercises.count == b.exercises.count else { return false }
        for (x, y) in zip(a.exercises, b.exercises) {
            if x.exerciseId != y.exerciseId || x.sets != y.sets
                || x.repRangeLower != y.repRangeLower
                || x.repRangeUpper != y.repRangeUpper
                || x.note != y.note
                || x.isSupersetWithNext != y.isSupersetWithNext {
                return false
            }
        }
        return true
    }

    /// Patch 529: commit a drag-reorder draft (either
    /// surface) as THIS-WEEK-ONLY date overrides. Changed
    /// dates get a replaces-template `DayPlanName` record
    /// plus their exercises as day-only rows; the repeating
    /// program template is never written, so next week the
    /// program stands as written. (The pre-529 tap-to-swap
    /// wrote the template through `savePlanEdits`, making
    /// the move every-week — Michael picked this week
    /// only, Dec 26, 2026.) Recorded sessions stay on the
    /// dates they were performed; the caller confirms first
    /// when a changed date has one. Save failure rolls the
    /// week and the override records back.
    @discardableResult
    private func commitReorderDraft(_ draft: [WeekDayPlan]) -> Bool {
        guard draft.count == weekPlans.count else { return false }
        let changedIndices = weekPlans.indices.filter {
            !sameAssignment(weekPlans[$0], draft[$0])
        }
        guard !changedIndices.isEmpty else { return true }
        let calendar = Calendar.current
        let beforePlans = weekPlans
        // Snapshot the override/name records being replaced,
        // for rollback.
        var beforeRecords: [(date: Date, name: String, isRestOverride: Bool?, replacesTemplate: Bool?)] = []
        for index in changedIndices {
            let dayStart = calendar.startOfDay(for: weekPlans[index].date)
            for record in dayNames where calendar.startOfDay(for: record.date) == dayStart {
                beforeRecords.append((dayStart, record.name, record.isRestOverride, record.replacesTemplate))
            }
        }
        var nextPlans = weekPlans
        for index in changedIndices {
            let dayStart = calendar.startOfDay(for: weekPlans[index].date)
            for record in dayNames where calendar.startOfDay(for: record.date) == dayStart {
                modelContext.delete(record)
            }
            modelContext.insert(DayPlanName(
                date: dayStart,
                name: draft[index].workoutName,
                isRestOverride: draft[index].isRest,
                replacesTemplate: true
            ))
            nextPlans[index].workoutName = draft[index].workoutName
            nextPlans[index].isRest = draft[index].isRest
            // Fresh row ids: the copied rows are this date's
            // own, never the template rows they came from.
            nextPlans[index].exercises = draft[index].exercises.map { row in
                var copy = row
                copy.id = UUID()
                copy.isDayOnly = true
                return copy
            }
            // Patch 730: label the traded day at once
            // (this path never rebuilds the week).
            nextPlans[index].source = overrideSource(for: nextPlans[index])
        }
        weekPlans = nextPlans
        // savePlanEdits skips the changed dates outright
        // (the dayNames query may lag the insert above);
        // syncDayOnlyAdditions writes the changed dates'
        // exercises as day-only rows.
        let changedDayStarts = Set(changedIndices.map {
            calendar.startOfDay(for: beforePlans[$0].date)
        })
        let savedPlan = savePlanEdits(skippingDates: changedDayStarts)
        let savedDayOnly = syncDayOnlyAdditions()
        if !savedPlan || !savedDayOnly {
            weekPlans = beforePlans
            for index in changedIndices {
                let dayStart = calendar.startOfDay(for: beforePlans[index].date)
                for record in dayNames where calendar.startOfDay(for: record.date) == dayStart {
                    modelContext.delete(record)
                }
            }
            for snapshot in beforeRecords {
                modelContext.insert(DayPlanName(
                    date: snapshot.date,
                    name: snapshot.name,
                    isRestOverride: snapshot.isRestOverride,
                    replacesTemplate: snapshot.replacesTemplate
                ))
            }
            savePlanEdits(skippingDates: changedDayStarts)
            syncDayOnlyAdditions()
            return false
        }
        return true
    }

    /// Patch 553: recorded-day confirmation for a
    /// hold-and-drag trade. No floating Done — letting
    /// go already committed, or asked this first.
    private var scheduleReorderOverlay: some View {
        // Patch 568: native confirm (nothing recorded is
        // deleted, so not destructive red).
        Color.clear.platonDialogHost()
            .platonNativeConfirm(
                isPresented: platonAlertBinding($pendingScheduleReorderDraft),
                title: "Swap these days?",
                message: "The scheduled workouts swap days, this week only. A workout already recorded stays on the day it was performed — so a completed day will show its recorded workout under the other day's plan. Nothing recorded is deleted.",
                confirmLabel: "Swap days",
                destructive: false,
                onConfirm: {
                    if let draft = pendingScheduleReorderDraft {
                        withAnimation(PlatonMotion.spring) {
                            if commitReorderDraft(draft) {
                                expandedDay = nil
                            }
                        }
                    }
                },
                clear: { pendingScheduleReorderDraft = nil })
    }

    /// Patch 553: release trades the two days'
    /// assignments. A recorded day on either side asks
    /// first and returns false, so the lifted card
    /// slides home while the question is up; confirming
    /// commits the held draft.
    private func commitScheduleHoldDrag(from: Int, to: Int) -> Bool {
        guard weekPlans.indices.contains(from),
              weekPlans.indices.contains(to), from != to else { return false }
        var draft = weekPlans
        let assignment = (draft[from].workoutName, draft[from].isRest, draft[from].exercises)
        draft[from].workoutName = draft[to].workoutName
        draft[from].isRest = draft[to].isRest
        draft[from].exercises = draft[to].exercises
        draft[to].workoutName = assignment.0
        draft[to].isRest = assignment.1
        draft[to].exercises = assignment.2
        if recordedReorderPlanIds.contains(weekPlans[from].id)
            || recordedReorderPlanIds.contains(weekPlans[to].id) {
            pendingScheduleReorderDraft = draft
            return false
        }
        let committed = commitReorderDraft(draft)
        if committed { expandedDay = nil }
        return committed
    }

    /// Patch 295: the full cost of Delete Workout.
    private func deleteWorkoutWarning(plan: WeekDayPlan, dayName: String, workoutLabel: String) -> String {
        var parts = ["the scheduled workout"]
        // Patch 522: Delete removes EVERY non-accessory
        // session that day, and two same-name sessions can
        // now both be real — the warning counts them
        // instead of naming one workout while deleting
        // two. Text only; what Delete does is unchanged.
        let recordedCount = sessions.filter {
            $0.date.isSameDay(as: plan.date) && $0.isAccessoryWorkout != true && !$0.exercises.isEmpty
        }.count
        if recordedCount == 1 {
            parts.append("the workout recorded that day")
        } else if recordedCount > 1 {
            parts.append("the \(recordedCount) workouts recorded that day")
        }
        if dayAdditions.contains(where: { $0.date.isSameDay(as: plan.date) })
            || dayNames.contains(where: { $0.date.isSameDay(as: plan.date) }) {
            parts.append("exercises added for this date only")
        }
        if let snapshot = inProgressSnapshot, snapshot.date.isSameDay(as: plan.date), !snapshot.isAccessory {
            parts.append("the in-progress workout for this day")
        }
        return "This removes \(workoutLabel) from \(dayName) — \(parts.joined(separator: ", ")) — and makes it a rest day. Accessory workouts and other logged activities that day are kept. This cannot be undone."
    }

    /// Deletes one day's scheduled workout. Patch 264: the day
    /// menu stages a confirmation naming the day first — the
    /// reference deletes at once (`wk-do-delete`, zero
    /// `confirm()` calls), but one mis-tap here wiped a recorded
    /// session with no way back, so native asks. The
    /// reference deletes the day's `_prog` (template), `_session`
    /// (recorded session), and `_finished` flag, sets the name to
    /// "Rest Day" and `rest` true, and keeps the day's logged
    /// activities. Natively: the day's recorded session is
    /// deleted, the name is cleared, the day becomes a rest day,
    /// and its template exercises are cleared (persisted by
    /// `savePlanEdits`); `ActivityLog` rows are untouched.
    /// Patch 183.2 (F128): a saved in-progress snapshot for
    /// this day is cleared too, or the return bar resurrects
    /// the deleted workout.
    private func deleteWorkout(for plan: WeekDayPlan) {
        guard let index = weekPlans.firstIndex(where: { $0.id == plan.id }) else { return }
        // Patch 529: deleting on a this-week-only override
        // date makes THAT DATE a rest day — the repeating
        // template (and next week) is untouched. Recorded
        // sessions that day delete, as confirmed; accessory
        // sessions and activities stay.
        if dayNames.contains(where: {
            $0.date.isSameDay(as: plan.date) && $0.replacesTemplate == true
        }) {
            let beforePlans = weekPlans
            let beforeSnapshotJSON = inProgressWorkoutJSON
            for recorded in sessions where recorded.date.isSameDay(as: plan.date) && recorded.isAccessoryWorkout != true {
                modelContext.delete(recorded)
            }
            weekPlans[index].workoutName = ""
            weekPlans[index].isRest = true
            weekPlans[index].exercises = []
            // Patch 730: a rest override over a
            // training template is this-week-only; over
            // a rest template it matches, no chip.
            weekPlans[index].source = overrideSource(for: weekPlans[index])
            let dayStart = Calendar.current.startOfDay(for: plan.date)
            for record in dayNames where Calendar.current.startOfDay(for: record.date) == dayStart {
                record.name = ""
                record.isRestOverride = true
                record.replacesTemplate = true
            }
            if let snapshot = inProgressSnapshot, snapshot.date.isSameDay(as: plan.date), !snapshot.isAccessory {
                inProgressWorkoutJSON = ""
            }
            let savedPlan = savePlanEdits(skippingDates: [dayStart])
            let savedDayOnly = syncDayOnlyAdditions()
            if !savedPlan || !savedDayOnly {
                weekPlans = beforePlans
                inProgressWorkoutJSON = beforeSnapshotJSON
                savePlanEdits(skippingDates: [dayStart])
                syncDayOnlyAdditions()
            }
            return
        }
        // Patch 295: snapshot for save-failure rollback.
        let beforePlans = weekPlans
        let beforeSnapshotJSON = inProgressWorkoutJSON
        // Patch 206 (F176): delete EVERY same-day session, not
        // just the preferred one — a duplicate left behind
        // resurfaced as the day's recorded workout.
        // Patch 295: accessory sessions are a separate
        // workout that day — they stay.
        for recorded in sessions where recorded.date.isSameDay(as: plan.date) && recorded.isAccessoryWorkout != true {
            modelContext.delete(recorded)
        }
        weekPlans[index].workoutName = ""
        weekPlans[index].isRest = true
        weekPlans[index].exercises = []
        // Patch 100: a day-only name/additions for this date
        // must go too, or the next rebuild resurrects the
        // workout from the date-keyed stores.
        let dayStart = Calendar.current.startOfDay(for: plan.date)
        for record in dayAdditions where Calendar.current.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        for record in dayNames where Calendar.current.startOfDay(for: record.date) == dayStart {
            modelContext.delete(record)
        }
        // Patch 183.2 (F128): a saved in-progress snapshot for
        // this day must go too. The resume bar performs no
        // validity check, so leaving the snapshot behind lets
        // it reopen the workout just deleted. The match is by
        // day only: delete removes the whole day's workout
        // whatever its stored name, so requiring a name match
        // would leave a renamed snapshot behind. A snapshot
        // for another day is untouched — it is still a valid
        // in-progress workout. Same storage as Patch 183 (the
        // `platon.inProgressWorkout.v1` AppStorage string;
        // "" = none), same clearing as Finish and the
        // resume-bar trash confirmation.
        if let snapshot = inProgressSnapshot,
           snapshot.date.isSameDay(as: plan.date), !snapshot.isAccessory {
            inProgressWorkoutJSON = ""
            liveResumeSnapshot = nil
        }
        // Patch 206 (F150): force the template write for this
        // date — its day-only name record was deleted above in
        // the same unsaved context, and the cleared name/rest
        // must reach the template.
        // Patch 295: one checked save for the whole delete;
        // on failure the week and snapshot roll back (the
        // context rollback already restored the sessions).
        if !savePlanEdits(ignoringDayOnlyNameFor: plan.date) {
            weekPlans = beforePlans
            inProgressWorkoutJSON = beforeSnapshotJSON
        }
    }

    /// Opens the day editor for a plan's day, creating a blank
    /// program first when none exists yet.
    private func openDayEditor(for plan: WeekDayPlan) {
        let program: TrainingProgram
        if let active = activeProgram {
            program = active
        } else {
            program = TrainingProgram(name: "My Program", isCustom: true, isActive: true, days: blankProgram())
            modelContext.insert(program)
            // Patch 295: don't open an editor over a
            // program that never saved.
            guard modelContext.platonSaveChecked() else { return }
        }
        editingProgram = program
        editingWeekday = Calendar.current.component(.weekday, from: plan.date)
        editingDate = plan.date
    }

    /// Patch 100: Add Workout entry point. Records the
    /// originating DATE in `addWorkoutMenuDate` for the Add
    /// Workout menu sheet below (ProgramViews'
    /// `AddWorkoutMenuView`) and never picks a date
    /// silently. The menu's pick writes the day-only stores
    /// itself; its +New builder saves through the same
    /// stores; the sheet's `onSaved`/`onDismiss` rebuild the
    /// week. This function opens no editor itself (the old
    /// direct day-editor open is replaced by the menu).
    private func openAddWorkoutMenu(for plan: WeekDayPlan) {
        addWorkoutMenuDate = plan.date
    }

    /// Opens the live workout from the workout preview (Patch 68):
    /// the recorded session when one exists for the day with
    /// recorded exercises (Review), else a fresh session from
    /// the program day's template (the same resolution the old
    /// Open-workout / Review actions used). An empty session —
    /// a finished record with nothing in it — falls through to
    /// the template (Patch 99.11): opening it as a review
    /// showed a blank live screen instead of the day's
    /// exercises. The preview itself stays pushed under
    /// the live cover and pops when the workout is dismissed
    /// (see the `showLiveWorkout` / review-cover handlers) —
    /// no pop-then-present sequencing race. When neither a
    /// session nor a plan resolves (unreachable in practice:
    /// the week always builds 7 plans), a blank fresh workout
    /// opens rather than a dead button.
    /// Patch 512: schedule PR counts, memoized. Patch 521:
    /// the count itself is the one both-count engine
    /// (`analysisPRCounts` — beat the best reps at that
    /// weight or the heaviest weight from earlier days;
    /// merged ids canonicalized; a PR beaten later still
    /// counts on its own day). The full-history pass used
    /// to rerun on every render (expand a day, open a
    /// menu); now it reruns only when the history signature
    /// moves. The signature hashes each session's stored
    /// blob, so a same-size edit still busts the memo —
    /// hashing bytes is far cheaper than decoding every
    /// session's exercises.
    private func weekPRCounts(
        sessions targetSessions: [WorkoutSession],
        allSessions: [WorkoutSession]
    ) -> [PersistentIdentifier: Int] {
        var hasher = Hasher()
        hasher.combine(Date().dayStart)
        hasher.combine(targetSessions.map(\.persistentModelID))
        hasher.combine(allSessions.count)
        for session in allSessions {
            hasher.combine(session.persistentModelID)
            hasher.combine(session.date)
            hasher.combine(session.exercisesData)
        }
        let signature = hasher.finalize()
        if weekPRCountsCache.signature == signature {
            return weekPRCountsCache.counts
        }
        let counts = analysisPRCounts(
            sessions: targetSessions, allSessions: allSessions)
        weekPRCountsCache.signature = signature
        weekPRCountsCache.counts = counts
        return counts
    }

    /// Patch 183: the saved in-progress workout, if the stored
    /// JSON decodes (corrupt or empty storage = none).
    private var inProgressSnapshot: InProgressWorkoutSnapshot? {
        // Patch 261: decode once per distinct stored JSON,
        // not on every access (return bar + overwrite dialog
        // read this several times per render; the snapshot
        // carries every exercise/set of the live workout).
        let json = inProgressWorkoutJSON
        if inProgressSnapshotCache.json == json {
            return inProgressSnapshotCache.snapshot
        }
        let decoded = decodeInProgressSnapshot(from: json)
        inProgressSnapshotCache.json = json
        inProgressSnapshotCache.snapshot = decoded
        return decoded
    }

    /// Patch 183: reopen a saved in-progress workout with its
    /// state restored. The day plan supplies the fresh-open
    /// template (the baseline the live view compares against);
    /// the snapshot itself seeds the sets, name, and timer.
    /// The Quick Optimization start gate is deliberately NOT
    /// run here: resuming is not a fresh start (the gate
    /// already ran when the workout first opened).
    /// Patch 543: this date's assignment is a this-week-
    /// only day swap — live structural edits (reorder
    /// included) must not offer to write a repeating day.
    private func dateReplacesTemplate(_ date: Date) -> Bool {
        dayNames.first { $0.date.isSameDay(as: date) }?.replacesTemplate == true
    }

    private func resumeInProgressWorkout(_ snapshot: InProgressWorkoutSnapshot) {
        if let plan = weekPlans.first(where: { $0.date.isSameDay(as: snapshot.date) }) {
            liveWorkoutDate = plan.date
            liveWorkoutTemplate = templateExercises(for: plan)
            liveProgramWeekday = snapshot.isAccessory
                ? nil
                : Calendar.current.component(.weekday, from: plan.date)
        } else {
            // The day's plan is gone (program changed): the
            // snapshot still restores, with an empty baseline
            // so backing out keeps the marker.
            liveWorkoutDate = snapshot.date
            liveWorkoutTemplate = []
            liveProgramWeekday = nil
        }
        liveWorkoutName = snapshot.workoutName
        liveSuppressSaveScope = dateReplacesTemplate(snapshot.date)
        liveIsAccessory = snapshot.isAccessory
        liveResumeSnapshot = snapshot
        // Patch 206 (F149): a snapshot taken while editing a
        // recorded workout in Review reopens AS Review — the
        // fresh cover compared Previous against the edited
        // session itself, ran the live timer/rest, and Finish
        // overwrote the recorded duration. Patch 522:
        // resolve the reviewed session by its stable
        // identity (`resolveReviewedSession`), not date +
        // name alone — with two same-name sessions that
        // day, date + name could reopen the OTHER one and
        // Finish would write these edits into it. If the
        // session no longer exists, or a pre-522 snapshot
        // cannot be told apart from a same-name twin, fall
        // back to the fresh resume so the snapshot's edits
        // are not lost and neither recorded session is
        // overwritten (a fresh Finish inserts its own).
        if snapshot.reviewedSessionDate != nil,
           let session = snapshot.resolveReviewedSession(in: sessions) {
            // Durable identity before the Review opens, so
            // the snapshot this Review writes names this
            // exact session (see `ensureSessionUUID`;
            // adoption inside `resolveReviewedSession`
            // counts too, a no-change save is harmless).
            if session.sessionUUID == nil {
                session.ensureSessionUUID()
            }
            modelContext.platonSaveChecked()
            liveSessionToReview = session
        } else {
            showLiveWorkout = true
        }
    }

    /// Patch 195: answer a tap on the rest Live Activity
    /// (`platon://rest`, posted as `.platonOpenRestWorkout`
    /// by `PlatonApp`'s scene-level `onOpenURL`). If the live
    /// cover is already showing (fresh or Review), foreground
    /// restore has already returned to it — no-op. Otherwise,
    /// if a saved in-progress workout exists, resume it
    /// through the existing resume path above; with no
    /// snapshot there is nothing to return to. The rest
    /// countdown itself is transient and never resumes
    /// (Patch 183); a tap only ever reopens the workout, it
    /// never restarts a rest.
    private func handleRestActivityTap() {
        guard liveSessionToReview == nil, !showLiveWorkout else { return }
        if let snapshot = inProgressSnapshot {
            resumeInProgressWorkout(snapshot)
        }
    }

    private func startWorkoutFromPreview(date: Date, sessionID: UUID? = nil) {
        if let session = session(for: date, id: sessionID), !session.exercises.isEmpty {
            // Patch 147 (F91): the Review cover seeds from the
            // recorded session MERGED with the day's template
            // (see `reviewSeedExercises`), so a day-editor
            // addition — which writes the template only — is
            // visible in the live Review seed too. The
            // template is resolved here, before the early
            // return, and passed into the Review cover; an
            // empty template keeps the seed session-only.
            if let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }) {
                liveWorkoutTemplate = templateExercises(for: plan)
                liveProgramWeekday = Calendar.current.component(.weekday, from: plan.date)
            } else {
                liveWorkoutTemplate = []
                liveProgramWeekday = nil
            }
            // Patch 183.1 (F125): resolve the saved in-progress
            // snapshot for this Review, the same snapshot the
            // resume bar hands the fresh cover. A snapshot for
            // this day + workout name is passed to the Review
            // cover in `liveResumeSnapshot`, and the live
            // view's seed prefers it over the recorded /
            // merged-template sets (its Patch 183 guard
            // re-checks day + name at seed time). No match —
            // or no snapshot — clears the state to nil, so a
            // stale resume can never leak into this Review or
            // a later fresh cover. Single-slot semantics,
            // Finish, and the return bar are unchanged.
            // Patch 512: only a snapshot OF THIS Review
            // resumes here — a fresh in-progress workout
            // with the same day + name is a different
            // workout and must neither seed this Review
            // nor be overwritten/cleared by it (the
            // persist/Finish guards below enforce that).
            // Patch 522: "this Review" is the session's
            // stable identity, assigned here for a pre-522
            // record and saved at once, so a Review
            // snapshot of the OTHER same-name session that
            // day never seeds this one. A pre-522 snapshot
            // carries no identity; when a same-name twin
            // makes it ambiguous it seeds neither Review
            // (it still resumes through the return bar's
            // safe fallback, and this Review's edits get
            // no marker while it holds the slot).
            if session.sessionUUID == nil {
                session.ensureSessionUUID()
                modelContext.platonSaveChecked()
            }
            if let snapshot = inProgressSnapshot,
               snapshot.matches(workoutName: session.workoutName,
                                date: session.date,
                                isAccessory: false,
                                reviewedSessionDate: session.date,
                                reviewedSessionID: session.sessionUUID),
               !snapshot.isAmbiguousLegacyReview(in: sessions) {
                liveResumeSnapshot = snapshot
            } else {
                liveResumeSnapshot = nil
            }
            liveSuppressSaveScope = dateReplacesTemplate(date)
            liveSessionToReview = session
            return
        }
        // Patch 183.3 (F124): the fresh open this branch is
        // about to make, resolved once so the overwrite check
        // below and the cover assignment share the exact same
        // values. Both sub-branches assign all three.
        let pendingName: String
        let pendingDate: Date
        let pendingTemplate: [LoggedExercise]
        let pendingProgramWeekday: Int?
        if let plan = weekPlans.first(where: { $0.date.isSameDay(as: date) }) {
            // Patch 84 (W-56): QO gate at START. The Review
            // early-return above stays ungated (reference
            // `woStartBtn` never gates reviews). `qoStartGate`
            // checks AND marks shown atomically — call it only
            // here, at presentation. Patch 187 (F126): the
            // gate also returns false for a block already
            // consumed (the persisted marker the Progress
            // Reviews list checks), so a consumed block goes
            // straight to the live session even after a
            // relaunch, instead of firing the sheet again and
            // re-applying. A shown-but-undecided block still
            // re-arms on relaunch — only consumption suppresses
            // the gate.
            let workoutName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
            if qoStartGate(workoutName: workoutName, completionCount: sessions.filter { $0.workoutName == workoutName }.count) {
                let prior = sessions.filter { $0.workoutName == workoutName }.sorted { $0.date < $1.date }
                let checkIn = qoCheckIn(workoutName: workoutName, priorSessions: prior, currentExercises: [], program: activeProgram, weekday: Calendar.current.component(.weekday, from: date))
                qoCheckInRows = checkIn.rows
                qoCheckInBuildingCount = checkIn.buildingCount
                qoCheckInDate = date
                return
            }
            pendingName = plan.workoutName.isEmpty ? "Workout" : plan.workoutName
            pendingDate = plan.date
            pendingTemplate = templateExercises(for: plan)
            pendingProgramWeekday = Calendar.current.component(.weekday, from: plan.date)
        } else {
            pendingName = "Workout"
            pendingDate = date
            pendingTemplate = []
            pendingProgramWeekday = nil
        }
        // Patch 183.3 (F124): warn before overwriting. The
        // single-slot snapshot is destroyed by the first edit
        // of a different workout (`persistInProgressState`),
        // so a stored snapshot that is NOT this workout
        // (different day, or same day under a different name)
        // holds the start behind this dialog instead of
        // opening the cover. Placement AFTER the QO gate is
        // load-bearing: the gate's sheet re-calls this
        // function on dismiss, and the gate returns false on
        // re-entry (already shown), so the warn fires exactly
        // once per user-initiated start on both the gated
        // and ungated paths. No snapshot, or a corrupt one
        // (decodes to none), falls straight through. The
        // Review branch above and `resumeInProgressWorkout`
        // are untouched.
        if let snapshot = inProgressSnapshot,
           !snapshot.matches(workoutName: pendingName, date: date,
                             isAccessory: false, reviewedSessionDate: nil) {
            pendingOverwriteWorkout = (name: pendingName, date: pendingDate, template: pendingTemplate, isAccessory: false, programWeekday: pendingProgramWeekday, suppressSaveScope: dateReplacesTemplate(pendingDate))
            showOverwriteWarning = true
            return
        }
        liveWorkoutName = pendingName
        liveIsAccessory = false
        liveSuppressSaveScope = dateReplacesTemplate(pendingDate)
        liveProgramWeekday = pendingProgramWeekday
        liveWorkoutDate = pendingDate
        liveWorkoutTemplate = pendingTemplate
        // Patch 206 (F148): a snapshot matching this workout
        // RESUMES here — it used to fall through untouched and
        // the first edit overwrote it, discarding the saved
        // sets. No match clears any stale resume state.
        if let snapshot = inProgressSnapshot,
           snapshot.matches(workoutName: pendingName, date: date,
                            isAccessory: false, reviewedSessionDate: nil) {
            liveResumeSnapshot = snapshot
        } else {
            liveResumeSnapshot = nil
        }
        showLiveWorkout = true
    }

    /// Patch 674: the mesocycle set cuts in force for a
    /// workout seeded on `date` — the deload sets % when
    /// that date falls in a deload week (judged on the
    /// workout's own date, so a backdated deload day
    /// seeds deload sets too), and the readiness −1
    /// only for TODAY's workout when the suggestion was
    /// applied today (Patch 275: never silent — Apply
    /// tap in the mesocycle card). One reader for every
    /// fresh-seed surface: program day, accessory
    /// routine, repeat, second workout. Preview reads
    /// the same rule over its plan rows.
    private func mesocycleSetCuts(
        for date: Date
    ) -> (deloadSetsPct: Double?, readinessCut: Bool) {
        let deloadSetsPct: Double? = {
            guard let profile, profile.mesocycleEnabled,
                  let start = profile.mesocycleStartDate,
                  phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
            else { return nil }
            // Patch 677: sets % effective on the workout date.
            return profile.mesocyclePercentages(on: date).deloadSetsPct
        }()
        // Patch 677: readiness never leaks while the
        // mesocycle is off/paused or not yet started.
        let readinessCut = Calendar.current.isDateInToday(date)
            && mesocycleReadinessCutApplies(
                enabled: profile?.mesocycleEnabled ?? false,
                startDate: profile?.mesocycleStartDate,
                today: Date(),
                hardWeeks: profile?.mesocycleHardWeeks ?? 0,
                deloadWeeks: profile?.mesocycleDeloadWeeks ?? 1,
                extraDeloadWeeks: max(0, profile?.mesocycleDeloadExtensionWeeks ?? 0),
                appliedDayKey: readinessAppliedDay)
        return (deloadSetsPct, readinessCut)
    }

    /// Template exercises for opening a workout: the program day's
    /// exercises with their set counts, names resolved from the
    /// library, weights blank (the Previous column carries last
    /// time's values). In a deload week the template seeds FEWER
    /// sets: the deload sets % of the rounds, rounded to the
    /// nearest whole set exactly as deloadReps rounds reps, minimum
    /// 1 (67% of 3 → 2 sets, of 4 → 3, of 5 → 3, of 2 → 1, of 1 → 1).
    /// Patch 674: equalize to rounds FIRST, then cut the
    /// rounds — cutting each member first let the shorter
    /// member gain a set back at equalize (A2/B4 → 3/3).
    private func templateExercises(for plan: WeekDayPlan) -> [LoggedExercise] {
        let cuts = mesocycleSetCuts(for: plan.date)
        // Patch 650: a superset seeds rounds, not each
        // member's own stored count — a stored 2-vs-3 group
        // opened 1A, 1B, 2A, 2B, 3B live while Preview
        // labelled it 3 sets. Every member seeds the
        // group's round count (max), as live grouping
        // already pads (Patch 248), and Patch 674 cuts
        // those rounds. The stored program rows are
        // untouched.
        let seedSetCounts = ExerciseReorder.seededSetCounts(
            linkedWithNext: plan.exercises.map(\.isSupersetWithNext),
            setCounts: plan.exercises.map(\.sets),
            deloadSetsPct: cuts.deloadSetsPct,
            readinessCut: cuts.readinessCut)
        return plan.exercises.enumerated().map { index, programExercise in
            // Patch 512: entry(forId:), not the listed-only
            // library — a removed exercise already in the
            // program keeps its real name, not its raw slug.
            let name = ExerciseLibrary.entry(forId: programExercise.exerciseId)?.name ?? programExercise.exerciseId
            let setCount = seedSetCounts[index]
            return LoggedExercise(
                exerciseId: programExercise.exerciseId,
                exerciseName: name,
                sets: Array(repeating: LoggedSet(), count: setCount),
                // Patch 275: program/QO note reaches live card.
                note: programExercise.note,
                isSupersetWithNext: programExercise.isSupersetWithNext
            )
        }
    }

    /// Subline for one logged activity (`.wk-act-s`, W-10),
    /// built from the reference `wkActSub` parts: kind prefix,
    /// minutes, calories, distance, watts, speed, incline, heart
    /// rate. "Synced" is NOT appended: the reference flag is
    /// Apple Health sync, and a Peloton-sourced log is not that.
    /// Speed uses the log's distance unit (mi/km per hour).
    private func activitySubline(_ log: ActivityLog) -> String {
        var parts: [String] = []
        if log.kind == .fullWorkout {
            parts.append("Outside workout")
        } else if log.kind == .accessory {
            parts.append("Accessory")
        }
        if let mins = log.durationMinutes {
            parts.append("\(mins.cleanNumber) min")
        }
        if let cals = log.calories, cals > 0 {
            parts.append("\(cals.cleanNumber) Cal")
        }
        if let dist = log.distance {
            // Patch 206 (F212): an unknown unit ("") is omitted,
            // never assumed — no trailing space.
            parts.append(log.distanceUnit.isEmpty ? dist.cleanNumber : "\(dist.cleanNumber) \(log.distanceUnit)")
        }
        if let watts = log.avgWatts {
            parts.append("\(watts.cleanNumber) W avg")
        }
        if let speed = log.avgSpeed {
            // Patch 206 (F212): no bare "/h" when unit unknown.
            parts.append(log.distanceUnit.isEmpty ? speed.cleanNumber : "\(speed.cleanNumber) \(log.distanceUnit)/h")
        }
        if let incline = log.incline {
            parts.append("\(incline.cleanNumber)% incline")
        }
        if let hr = log.avgHR {
            parts.append("\(hr.cleanNumber) bpm avg")
        }
        return parts.joined(separator: " · ")
    }

    /// Activity-row glyph (`.wk-act-ic`, W-10): dumbbell for
    /// full / accessory workouts, bike for rides, runner for
    /// everything else — the reference `wkActIcon` rule.
    private func activityIconName(_ log: ActivityLog) -> String {
        if log.kind == .fullWorkout || log.kind == .accessory {
            return "dumbbell.fill"
        }
        let name = log.displayLabel.lowercased()
        if log.kind == .bike || name.contains("ride") || name.contains("bike") {
            return "bicycle"
        }
        return "figure.run"
    }

    // MARK: - Day rows: expanded days show status + actions only, never the exercise list.

    /// Patch 206 (F147): the swap-day push binding for one
    /// row, hoisted out of `dayRow` as a typed `Binding<Bool>`
    /// (it captures the row's plan, so it is a function).
    private func swapDayBinding(for plan: WeekDayPlan) -> Binding<Bool> {
        Binding(
            get: { swapDay?.id == plan.id },
            set: { if !$0 { swapDay = nil } }
        )
    }

    // Patch 419 (speed 6): one pass over sessions and
    // activities, bucketed by day start for the visible week
    // only. Session preference matches `session(for:)`:
    // non-accessory, non-empty first.
    private var scheduleDayData: [Date: (session: WorkoutSession?, sessions: [WorkoutSession], activities: [ActivityLog])] {
        let wanted = Set(weekPlans.map { $0.date.dayStart })
        var sessionsByDay: [Date: [WorkoutSession]] = [:]
        for session in sessions where session.isAccessoryWorkout != true {
            let day = session.date.dayStart
            if wanted.contains(day) { sessionsByDay[day, default: []].append(session) }
        }
        var activitiesByDay: [Date: [ActivityLog]] = [:]
        for activity in activities {
            let day = activity.date.dayStart
            if wanted.contains(day) { activitiesByDay[day, default: []].append(activity) }
        }
        var result: [Date: (session: WorkoutSession?, sessions: [WorkoutSession], activities: [ActivityLog])] = [:]
        for day in wanted {
            let sameDay = sessionsByDay[day] ?? []
            // Patch 547: every recorded (non-empty) session
            // that day, oldest first — twins each get their
            // own row; none is hidden or merged.
            let recorded = sameDay
                .filter { !$0.exercises.isEmpty }
                .sorted {
                    if $0.date != $1.date { return $0.date < $1.date }
                    return ($0.sessionUUID?.uuidString ?? "") < ($1.sessionUUID?.uuidString ?? "")
                }
            result[day] = (sameDay.first(where: { !$0.exercises.isEmpty }) ?? sameDay.first,
                           recorded,
                           activitiesByDay[day] ?? [])
        }
        return result
    }

    private func dayRow(_ plan: WeekDayPlan, data: (session: WorkoutSession?, sessions: [WorkoutSession], activities: [ActivityLog])?, prCounts: [PersistentIdentifier: Int], dragHandle: HoldDragHandle? = nil) -> some View {
        // Patch 547: day PR total across every session.
        let prCount = (data?.sessions ?? []).reduce(0) { $0 + (prCounts[$1.persistentModelID] ?? 0) }
        let daySessions = data?.sessions ?? []
        let isExpanded = expandedDay?.isSameDay(as: plan.date) ?? false
        // Patch 100 (M28): two sessions can share a day; the
        // preferred session is the one holding exercises
        // (`session(for:)`), not merely the newest (the old
        // M-30 newest-first rule is superseded for this
        // lookup by the non-empty preference).
        let session = data?.session
        // W-06: reference `wkDayDone` returns true for `_outsideDone`
        // (a Full workout logged as an outside activity) as well as
        // `_finished`. A Full outside activity is an `ActivityLog`
        // with `kind == .fullWorkout` (no session is created by
        // AddActivityView; `isOutsideWorkout` lives on
        // `WorkoutSession`, not on `ActivityLog`).
        let dayActivities = data?.activities ?? []
        let outsideFullActivity = dayActivities.first { $0.kind == .fullWorkout }
        // Patch 99.11: an empty session — a finished record
        // with nothing in it — is not a completed workout.
        // Patch 205 (Dec 13, 2026 correction): only a finished
        // session holding exercises OR a full workout logged
        // as an outside activity (`outsideFullActivity`,
        // kind == .fullWorkout, the W-06 reference rule) marks
        // the CARD Complete. The Dec 6 any-activity rule ("ANY
        // Workout-tab activity counts") governs the STREAK and
        // the Dashboard checklist via `taskCompletedDayStarts`
        // in Streaks.swift — it never applied to this card, and
        // the Patch 100 extension of it here was wrong: a
        // Soccer-only day showed COMPLETE + Review with no
        // session. Any other activity still lists under the
        // expanded card; it just does not complete the card.
        let isToday = Calendar.current.isDateInToday(plan.date)
        // Patch 431 (Dec 21, 2026, Michael's call, reversing
        // Patch 427): a completed workout reads Complete
        // wherever it sits — including a future day with a
        // session dated ahead (Tuesday Complete on Monday).
        // Completed workouts are never hidden.
        let isCompleted = (session.map { !$0.exercises.isEmpty } ?? false) || outsideFullActivity != nil
        let exerciseCount = session?.exercises.count ?? 0
        // Patch 369: a scheduled workout whose day has passed
        // without completing reads "Missed" where "Complete"
        // goes, in `danger` (Patch 561: the salmon
        // `deleteFill` as TEXT was 1.97:1 on the card; the
        // salmon stays as the week strip's missed FILL,
        // with `deleteInk` on it), with a tiny circled x
        // where the circled check goes. Rest days are never
        // missed (nothing was scheduled); today is never
        // missed (the day is not over); future days neither.
        // Completion keeps the card rule above, so a partial
        // session with exercises or a Full outside workout is
        // Complete, while another activity alone (soccer)
        // still leaves the scheduled workout missed.
        let isMissed = !plan.isRest && !isCompleted
            && Calendar.current.startOfDay(for: plan.date) < Calendar.current.startOfDay(for: Date())
        // Expanded-day name (`.wk-today-name`): the scheduled
        // name, "Rest day" for rest days, and the same "Workout"
        // fallback the Open-workout action uses for an unnamed
        // non-rest day.
        // Patch 481 (mockup 3A): schedule shows the name
        // only, every day — the muscle parenthetical
        // ("Pull A (Back, Shoulder & Biceps)") made some
        // days wrap and others read bare. Full name still
        // titles the preview and the recorded session.
        let expandedName = !plan.workoutName.isEmpty
            ? scheduleDisplayName(plan.workoutName)
            : (plan.isRest ? "Rest day" : "Workout")
        // Expanded status line (`.wk-today-status`, JS
        // L34813–34815): today carries the date plus " · Complete"
        // when done; a completed non-today day reads "Complete";
        // any other day its weekday + date. When done, the
        // reference inlines its 14px circled-check SVG (`wkCheck`,
        // L34616) right after "Complete" — rendered here as an
        // inline SF `checkmark.circle` icon (W-02). Uppercase +
        // volt/muted come from the reference rule; the muted
        // variant is the `.muted` modifier. The ", 40 min" REC_DAY
        // meta suffix (JS L34826) is deliberately NOT rendered:
        // REC_DAY is the "" sentinel that never matches a real
        // date (source L6104–6116), so that branch is inert.
        let statusText: String = {
            let dateStr = plan.date.formatted(.dateTime.month(.abbreviated).day())
            if isToday { return isCompleted ? "Today, \(dateStr) · Complete" : "Today, \(dateStr)" }
            if isCompleted { return "Complete" }
            if isMissed { return "Missed" }
            let dowStr = plan.date.formatted(.dateTime.weekday(.abbreviated))
            return "\(dowStr), \(dateStr)"
        }()
        let statusMuted = !isToday && !isCompleted && !isMissed
        // Expanded meta line (`.wk-today-meta`, W-09): the
        // completed session's own exercise count; when done via
        // an outside Full workout with no session, the reference
        // meta is "{name} · Outside workout" (or just "Outside
        // workout" when unnamed, JS L34820+); else the program
        // day's real item count (v.102). No meta line when there
        // is nothing to count.
        // Patch 100 (day-update bug, display fault): an
        // empty-only session must not mask the plan count
        // with "0 exercises". Only a session WITH exercises
        // supplies the recorded count; otherwise the plan
        // (or outside) count shows.
        let metaText: String? = {
            if let session, !session.exercises.isEmpty {
                return exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises"
            }
            if let outside = outsideFullActivity {
                let name = outside.customText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return name.isEmpty ? "Outside workout" : "\(name) · Outside workout"
            }
            guard !plan.exercises.isEmpty else { return nil }
            return plan.exercises.count == 1 ? "1 exercise" : "\(plan.exercises.count) exercises"
        }()
        // Patch 100 (N14): the completed-day subline's count
        // + duration. Duration comes only from the recorded
        // session's stored `durationMinutes` — nil means the
        // count stands alone; minutes are never invented.
        let completedMeta: String? = {
            guard isCompleted, let session, !session.exercises.isEmpty else { return nil }
            let countPart = exerciseCount == 1 ? "1 exercise" : "\(exerciseCount) exercises"
            if let mins = session.durationMinutes { return "\(countPart), \(mins) min" }
            return countPart
        }()
        // (Patch 68: the `.tm-row` Target Muscles block that
        // lived here was REMOVED — the percentage rows show
        // only on the workout preview, `WorkoutPreviewView`,
        // never on schedule cards. The expanded card is back
        // to status + activities + actions only.)

        return HStack(alignment: .top, spacing: PlatonLayout.gap) {
            // Weekday gutter: footnote bold, eyebrow tracking,
            // width 40, top padding 11. Today gets the text
            // color plus the 22x3 link bar below the label.
            VStack(spacing: PlatonLayout.space5) {
                Text(plan.date, format: .dateTime.weekday(.abbreviated))
                    .lineLimit(1)
                    .platonFont(PlatonType.footnote, weight: .bold)
                    .tracking(PlatonType.trackingEyebrow)
                    .foregroundStyle(isToday ? PlatonColor.text : PlatonColor.muted)
                if isToday {
                    Capsule()
                        .fill(PlatonColor.accent)
                        .frame(width: 22, height: 3)
                }
            }
            .frame(width: 40)
            .padding(.top, PlatonLayout.space11)
            // Patch 206 (F165): the shared row-density card;
            // expanded rows take 16pt vertical padding, and
            // today/done rows carry the highlighted border.
            // Patch 740: collapsed padding 4.5 (was
            // rowPadV 6.5) — see scheduleWeekList.
            PlatonCard(density: .row, highlighted: isToday || isCompleted, verticalPadding: isExpanded ? 16 : 4.5) {
                VStack(alignment: .leading, spacing: isExpanded ? 0 : PlatonLayout.gapRow) {
                    if isExpanded {
                        // Expanded header (`.wk-today-top`, W-09):
                        // the collapsed chrome (icon tile, badge)
                        // is replaced by the status / name / meta
                        // stack, exactly as the reference renders
                        // an open card. Chevron + kebab stay.
                        // Patch 549: expanded header extracted
                        // below (dayRowExpandedHeader) — dayRow
                        // was the second type-check timeout.
                        dayRowExpandedHeader(
                            plan: plan, statusText: statusText,
                            expandedName: expandedName,
                            completedMeta: completedMeta, metaText: metaText,
                            prCount: prCount, isCompleted: isCompleted,
                            isMissed: isMissed, statusMuted: statusMuted)
                        // Expanded body (W-10): the `.wk-activity`
                        // container carries the top divider,
                        // 16px top margin and 15px top padding,
                        // and holds the activity rows AND the
                        // actions — so the divider renders even
                        // with no logged activities.
                        Rectangle()
                            .fill(PlatonColor.line)
                            .frame(height: 1)
                            .padding(.top, PlatonLayout.space13)
                        if plan.isRest {
                            // Rest-day note (`.wk-day-note`, L1247:
                            // muted, 14, line-height 1.55, border-top
                            // 1px, margin-top 16, padding-top 15).
                            // The divider above is the note's border;
                            // the divider below is the `.wk-activity`
                            // border, so rest days carry two hairlines
                            // exactly as the reference renders.
                            Text(isCompleted
                                ? "Rest day — nothing was scheduled, but what you logged still counts."
                                : "Rest day — nothing scheduled. Recovery matters, but you can still add a workout or log an activity below; anything you log counts.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.space15)
                            Rectangle()
                                .fill(PlatonColor.line)
                                .frame(height: 1)
                                .padding(.top, PlatonLayout.space13)
                        }
                        // (Patch 68: the `.tm-row` block was
                        // removed here — it lives only on the
                        // workout preview now.)
                        // Patch 445: no exercise list here —
                        // that is what the Preview workout
                        // menu is for (Michael, Dec 22). The
                        // expanded card is status + actions;
                        // Patch 442's Preview gate below stays.
                        dayRowExpandedActions(plan: plan, session: session, daySessions: daySessions, dayActivities: dayActivities, isToday: isToday, prCounts: prCounts)
                    } else {
                        // Collapsed header: icon tile (W-03),
                        // `.wk-status` line (14/600 volt) when
                        // today or done, `.wk-name` (16/600,
                        // muted when done), `+N more` chip,
                        // rotating chevron (W-11), kebab (W-06).
                        // No "Completed" pill — the reference has
                        // none (removed Patch 66).
                        // Collapsed row (`.wk-card` gap 11): icon
                        // tile 40×40/r12, glyph 22px (the
                        // `wkDbIcon`/`wkRunIcon` SVG size).
                        // Patch 99.8: the whole pill expands — one
                        // Button spans icon + name + chevron, so a
                        // tap anywhere on the pill body expands it.
                        // The kebab stays a sibling control with
                        // its own tap (never nested, UH-4).
                        // Patch 549: collapsed row extracted
                        // below (dayRowCollapsedContent).
                        dayRowCollapsedContent(
                            plan: plan, expandedName: expandedName,
                            prCount: prCount,
                            daySessionCount: daySessions.count,
                            dayActivityCount: dayActivities.count,
                            isToday: isToday, isCompleted: isCompleted,
                            isMissed: isMissed, dragHandle: dragHandle)
                    }
                }
            }
            // Patch 699: hold rearranges; kebab holds options.
        }
        // Patch 740: scroll identity so expanding a
        // late-week day can scroll its actions clear
        // of the tab pill (see scheduleScrollContent).
        .id(plan.id)
        // PUSHED (Patch 28): SwapDaySheet is defined in this file
        // with no own NavigationStack anymore, so it pushes onto
        // the tab's single NavigationStack. UN-4(e): the
        // destination reads the CURRENT plan at navigation time —
        // `plan` is the ForEach snapshot from when the row was
        // built and may be stale after a reorder/swap edit.
        .navigationDestination(isPresented: swapDayBinding(for: plan)) {
            SwapDaySheet(
                plan: weekPlans.first(where: { $0.id == plan.id }) ?? plan,
                plans: weekPlans,
                recordedWorkoutCount: sessions.filter { $0.date.isSameDay(as: plan.date) && $0.isAccessoryWorkout != true && !$0.exercises.isEmpty }.count
            ) { newName in
                // Patch 549: swap-pick handling extracted
                // below (applySwapDayPick); identical logic.
                applySwapDayPick(plan: plan, newName: newName)
            }
        }
    }

    // Patch 548: expanded-day actions extracted from
    // dayRow for the same type-check split; identical.
    // Patch 549: prCounts threaded in from dayRow — the
    // Patch 548 extraction used it (recorded-row PR text)
    // without declaring it ("Cannot find 'prCounts'").
    private func dayRowExpandedActions(plan: WeekDayPlan, session: WorkoutSession?, daySessions: [WorkoutSession], dayActivities: [ActivityLog], isToday: Bool, prCounts: [PersistentIdentifier: Int]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Patch 549: activity list extracted below
            // (dayRowActivityList) for the same split.
            dayRowActivityList(plan: plan, dayActivities: dayActivities)
            // Patch 281 (QA W24): "Synced
            // activities" placeholder removed —
            // HealthKit is dormant, so it could
            // only ever claim sync needs the
            // iPhone app (this is the iPhone
            // app). Logged activities above are
            // the real list.

            // Action sets and order (JS L34848–34861,
            // one matching `.wk-actions` pair): a
            // completed day offers Review + Add
            // activity; a rest day offers Add
            // activity first, then Add workout
            // (exactly two actions, no Open
            // workout); any other day offers Add
            // activity first, then Open workout
            // (today only) / Preview workout (every
            // other day, Patch 106 F10 + 131 F63).
            // The `.wk-actions` 12px top margin
            // applies ALWAYS (with the container's
            // 15px top padding above it).
            VStack(spacing: PlatonLayout.gapRow) {
                // Reference actions rule (JS
                // L34848–34861): done AND hasSession
                // → Review; the Review gate is session
                // presence, so an outside-Full-only
                // day gets the open/rest pair.
                // Patch 99.11: Review only when the
                // session holds recorded exercises —
                // an empty session takes the rest-day
                // pair, so a 0-exercise day offers
                // Add workout instead of reviewing
                // nothing.
                if let session, !session.exercises.isEmpty {
                    // Patch 547: each recorded
                    // session its own row (ordinal
                    // label for same-name twins),
                    // each Review opens its own
                    // session. Completed workouts
                    // never hidden or merged.
                    // Patch 549: recorded-session rows
                    // extracted below (dayRowRecordedRows).
                    dayRowRecordedRows(plan: plan, daySessions: daySessions, prCounts: prCounts)
                    // Patch 100 (N14): no full-width
                    // Review pill on a completed day —
                    // Review is the inline link in the
                    // subline above. Add activity stays.
                    WkActionButton(label: "Add activity", systemImage: "plus") {
                        addActivityDay = plan.date
                        showAddActivity = true
                    }
                    // Patch 547 (mockup A): button
                    // on the completed day — any
                    // workout + Repeat shortcut in
                    // the menu it opens.
                    WkActionButton(label: "Start another workout", systemImage: "plus", isPrimary: true) {
                        addWorkoutMenuIsSecond = true
                        addWorkoutMenuDate = plan.date
                    }
                } else if plan.isRest || (session != nil && plan.exercises.isEmpty) {
                    // Patch 442: an EMPTY session (left
                    // behind by previewing/starting the
                    // day — the 0/8 return pill) must
                    // not mask a planned day: Wednesday
                    // Lower A read "8 exercises" but
                    // offered Add workout instead of
                    // Preview, and the add dialog then
                    // claimed the day already had it
                    // with 0 day-only exercises. The
                    // rest-day pair is only for a day
                    // with nothing planned.
                    WkActionButton(label: "Add activity", systemImage: "plus") {
                        addActivityDay = plan.date
                        showAddActivity = true
                    }
                    WkActionButton(label: "Add workout", systemImage: "plus", isPrimary: true) {
                        openAddWorkoutMenu(for: plan)
                    }
                } else {
                    WkActionButton(label: "Add activity", systemImage: "plus") {
                        addActivityDay = plan.date
                        showAddActivity = true
                    }
                    // Patch 106 (F10) + Patch 131
                    // (F63): every day except today
                    // previews; only the current day
                    // opens the workout.
                    WkActionButton(label: isToday ? "Open workout" : "Preview workout", systemImage: "play.fill", imageSize: 12, isPrimary: true) {
                        // Patch 68: Open workout opens
                        // the workout preview; the
                        // preview's button opens the
                        // live view.
                        previewSessionID = nil
                        previewDate = plan.date
                    }
                }
            }
            .padding(.top, PlatonLayout.space12)
        }
        .padding(.top, PlatonLayout.space15)
    }



    /// Patch 730: the quiet "This week only" chip —
    /// same muted outline chip as the collapsed row's
    /// "+N more", so it reads as a note, not a status.
    /// Shown only when the day's source is a diverging
    /// date override; template and recorded days carry
    /// no chip (Complete/Missed already say recorded).
    @ViewBuilder
    private func thisWeekOnlyChip(_ plan: WeekDayPlan) -> some View {
        if plan.source == .thisWeekOnly {
            PlatonChip(text: "This week only", color: PlatonColor.muted, background: .clear)
                .overlay(
                    Capsule()
                        .stroke(PlatonColor.line, lineWidth: 1)
                )
        }
    }

    // Patch 549: expanded-day header, verbatim from dayRow
    // (see the call site). State writes (expandedDay,
    // preview, menu) are the same view's, as before.
    private func dayRowExpandedHeader(
        plan: WeekDayPlan, statusText: String, expandedName: String,
        completedMeta: String?, metaText: String?, prCount: Int,
        isCompleted: Bool, isMissed: Bool, statusMuted: Bool
    ) -> some View {
                        HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                            Button {
                                expandedDay = nil
                            } label: {
                                VStack(alignment: .leading, spacing: PlatonLayout.space5) {
                                    HStack(spacing: PlatonLayout.space3) {
                                        Text(statusText.uppercased())
                                        if isCompleted {
                                            // Patch 736 icon rule: filled = state.
                                            Image(systemName: "checkmark.circle.fill")
                                                .platonFont(PlatonType.sub, weight: .medium)
                                            // Patch 447: same PR count
                                            // as the collapsed card.
                                            if prCount > 0 {
                                                HStack(spacing: PlatonLayout.space3) {
                                                    Image(systemName: "trophy.fill")
                                                    Text("\(prCount) PR\(prCount == 1 ? "" : "s")")
                                                }
                                                .platonFont(PlatonType.sub, weight: .semibold)
                                                .foregroundStyle(PlatonColor.amber)
                                            }
                                        } else if isMissed {
                                            Image(systemName: "xmark.circle.fill")
                                                .platonFont(PlatonType.sub, weight: .medium)
                                        }
                                    }
                                    .platonFont(PlatonType.footnote, weight: .bold)
                                    .tracking(PlatonType.trackingEyebrow)
                                    .foregroundStyle(isMissed ? PlatonColor.danger : (statusMuted ? PlatonColor.muted : PlatonColor.volt))
                                    Text(expandedName)
                                        .platonFont(PlatonType.title2, weight: .bold)
                                        .tracking(PlatonType.trackingValue)
                                        .foregroundStyle(PlatonColor.text)
                                        .lineLimit(2)
                                    if isCompleted, let completedLine = completedMeta ?? metaText {
                                        // Patch 100 (N14): "{N} exercises,
                                        // {duration} • Review" — Review is
                                        // an inline link; no full-width
                                        // Review pill (see the actions
                                        // below). Outside-only days use
                                        // the outside meta line.
                                        HStack(spacing: PlatonLayout.space4) {
                                            Text(completedLine)
                                                .platonFont(PlatonType.sub, weight: .medium)
                                                .foregroundStyle(PlatonColor.muted)
                                                .monospacedDigit()
                                            Text("•")
                                                .platonFont(PlatonType.sub, weight: .medium)
                                                .foregroundStyle(PlatonColor.muted)
                                            Button("Review") { previewSessionID = nil; previewDate = plan.date }
                                                .platonFont(PlatonType.sub, weight: .semibold)
                                                .foregroundStyle(PlatonColor.accent)
                                                .frame(minHeight: 44)
                                                .buttonStyle(PlatonPressOpacityStyle())
                                        }
                                    } else if let metaText {
                                        Text(metaText)
                                            .platonFont(PlatonType.sub, weight: .medium)
                                            .foregroundStyle(PlatonColor.muted)
                                    }
                                    // Patch 730: expanding a
                                    // day keeps its label.
                                    thisWeekOnlyChip(plan)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                            Button {
                                expandedDay = nil
                            } label: {
                                Image(systemName: "chevron.down")
                                    .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                                    .foregroundStyle(PlatonColor.faint)
                                    .rotationEffect(.degrees(180))
                                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                            // Patch 563: native Menu on the kebab.
                            dayMenu(plan: plan)
                                .accessibilityLabel("Options for \(expandedName)")
                        }
    }

    // Patch 549: collapsed-day row, verbatim from dayRow
    // (see the call site); counts arrive as Ints.
    private func dayRowCollapsedContent(
        plan: WeekDayPlan, expandedName: String, prCount: Int,
        daySessionCount: Int, dayActivityCount: Int,
        isToday: Bool, isCompleted: Bool, isMissed: Bool,
        dragHandle: HoldDragHandle? = nil
    ) -> some View {
                        HStack(spacing: PlatonLayout.space11) {
                            // Patch 699: day body (tile + name,
                            // middle included) is the drag
                            // area; chevron/kebab outside it.
                            // Tap expands, as the Button did.
                            HStack(spacing: PlatonLayout.space11) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                            .fill(isCompleted ? PlatonColor.voltSoft : (plan.isRest ? PlatonColor.surfaceSecondary : PlatonColor.linkSoft))
                                            .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                                            )
                                        Image(systemName: plan.isRest ? "figure.run" : "dumbbell.fill")
                                            .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                                            .foregroundStyle(isCompleted ? PlatonColor.volt : (plan.isRest ? PlatonColor.faint : PlatonColor.accent))
                                    }
                                    VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                                    if isToday || isCompleted || isMissed {
                                        HStack(spacing: PlatonLayout.space5) {
                                            Text(isToday ? (isCompleted ? "Today · Complete" : "Today") : (isCompleted ? (daySessionCount > 1 ? "Complete · \(daySessionCount) workouts" : "Complete") : "Missed"))
                                                .platonFont(PlatonType.sub, weight: .semibold)
                                                .lineLimit(1)
                                                .foregroundStyle(isMissed ? PlatonColor.danger : PlatonColor.volt)
                                            if isCompleted {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .platonFont(PlatonType.sub, weight: .medium)
                                                    .foregroundStyle(PlatonColor.volt)
                                                // Patch 447: the day's PR
                                                // count rides beside
                                                // Complete — trophy +
                                                // count, amber like every
                                                // other PR mark. Zero PRs
                                                // shows nothing.
                                                if prCount > 0 {
                                                    HStack(spacing: PlatonLayout.space3) {
                                                        Image(systemName: "trophy.fill")
                                                        Text("\(prCount) PR\(prCount == 1 ? "" : "s")")
                                                    }
                                                    .platonFont(PlatonType.sub, weight: .semibold)
                                                    .foregroundStyle(PlatonColor.amber)
                                                }
                                            } else if isMissed {
                                                Image(systemName: "xmark.circle")
                                                    .platonFont(PlatonType.sub, weight: .medium)
                                                    .foregroundStyle(PlatonColor.danger)
                                            }
                                        }
                                    }
                                    if !plan.workoutName.isEmpty {
                                        Text(scheduleDisplayName(plan.workoutName))
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .tracking(PlatonType.trackingRow)
                                            .foregroundStyle(isCompleted ? PlatonColor.muted : PlatonColor.text)
                                            // Patch 739: one line always —
                                            // a long name wrapping to two
                                            // lines made that day's card
                                            // taller than its neighbours
                                            // and opened an extra gap in
                                            // the week. Truncate instead;
                                            // full name shows expanded.
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    } else if plan.isRest {
                                        Text("Rest day")
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .tracking(PlatonType.trackingRow)
                                            .foregroundStyle(isCompleted ? PlatonColor.muted : PlatonColor.text)
                                    } else {
                                        // Patch 99.5: the expanded view
                                        // already falls back to "Workout"
                                        // for an unnamed training day;
                                        // the collapsed row showed
                                        // nothing at all.
                                        Text("Workout")
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .tracking(PlatonType.trackingRow)
                                            .foregroundStyle(isCompleted ? PlatonColor.muted : PlatonColor.text)
                                    }
                                    if plan.source == .thisWeekOnly || dayActivityCount > 0 {
                                        HStack(spacing: PlatonLayout.space5) {
                                            // Patch 730: quiet
                                            // source label.
                                            thisWeekOnlyChip(plan)
                                            if dayActivityCount > 0 {
                                                // Patch 206 (F228): shared chip.
                                                PlatonChip(text: "+ \(dayActivityCount) more", color: PlatonColor.muted, background: .clear)
                                                    .overlay(
                                                        Capsule()
                                                            .stroke(PlatonColor.line, lineWidth: 1)
                                                    )
                                            }
                                        }
                                    }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard !scheduleReorderDragging else { return }
                                expandedDay = plan.date
                            }
                            .accessibilityAddTraits(.isButton)
                            .modifier(dragHandle ?? HoldDragHandle(gesture: nil))
                                    // No "Completed" pill: the v.126 collapsed
                                    // row has none (icon + status + name +
                                    // chevron + kebab only). The pill squeezed
                                    // the text column and truncated it (user
                                    // photo, Patch 65). Done state is carried
                                    // by the volt border, done icon, "Complete"
                                    // status line, and muted name. Removed
                                    // Patch 66.
                                    Image(systemName: "chevron.down")
                                        .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                                        .foregroundStyle(PlatonColor.faint)
                                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            guard !scheduleReorderDragging else { return }
                                            expandedDay = plan.date
                                        }
                                        .accessibilityAddTraits(.isButton)
                                        .accessibilityLabel("Expand day")
                            // Patch 563: native Menu on the kebab.
                            dayMenu(plan: plan)
                                .accessibilityLabel("Options for \(expandedName)")
                        }
                        // Patch 739: uniform collapsed height for
                        // workout days (status + one-line name +
                        // chip row), whether or not this day has
                        // a status/chip — no day sits taller or
                        // shorter than its neighbours. Rest days
                        // stay short so the week still fits.
                        .frame(minHeight: plan.isRest ? nil : 54)
    }

    // Patch 549: SwapDaySheet pick handling, verbatim from
    // dayRow's destination closure (see the call site).
    private func applySwapDayPick(plan: WeekDayPlan, newName: String) {
                // Patch 529: swapping INTO a this-week-only
                // override date replaces the override, never
                // the template — the swapped-in workout
                // becomes that date's assignment (recorded
                // sessions that day delete, as the sheet
                // confirmed; accessory sessions stay).
                if dayNames.contains(where: {
                    $0.date.isSameDay(as: plan.date) && $0.replacesTemplate == true
                }), let index = weekPlans.firstIndex(where: { $0.id == plan.id }),
                   let targetDay = activeProgram?.days.first(where: { $0.workoutName == newName }) {
                    let beforePlans = weekPlans
                    for recorded in sessions where recorded.date.isSameDay(as: plan.date) && recorded.isAccessoryWorkout != true {
                        modelContext.delete(recorded)
                    }
                    weekPlans[index].workoutName = newName
                    weekPlans[index].isRest = false
                    weekPlans[index].exercises = targetDay.exercises.map { row in
                        var copy = row
                        copy.id = UUID()
                        copy.isDayOnly = true
                        return copy
                    }
                    // Patch 730: swapping the template's
                    // own workout back in clears the chip.
                    weekPlans[index].source = overrideSource(for: weekPlans[index])
                    let dayStart = Calendar.current.startOfDay(for: plan.date)
                    for record in dayNames where Calendar.current.startOfDay(for: record.date) == dayStart {
                        record.name = newName
                        record.isRestOverride = false
                        record.replacesTemplate = true
                    }
                    let savedPlan = savePlanEdits(skippingDates: [dayStart])
                    let savedDayOnly = syncDayOnlyAdditions()
                    if !savedPlan || !savedDayOnly {
                        weekPlans = beforePlans
                        savePlanEdits(skippingDates: [dayStart])
                        syncDayOnlyAdditions()
                    }
                } else if let index = weekPlans.firstIndex(where: { $0.id == plan.id }) {
                    // Reference `buildWkSwap` deletes the day's
                    // `_session`/`_finished` on swap: the recorded
                    // session is deleted too (its exercises belong
                    // to the replaced workout) — but ONLY when a
                    // replacement template exists (Patch 93.4).
                    // Deleting first and then finding no match
                    // destroyed the recorded workout for an empty
                    // shell. No matching program day: the plan and
                    // the recorded session are left untouched — a
                    // swap with nothing to swap to is a no-op.
                    // Logged activities stay. `savePlanEdits`
                    // persists the replacement.
                    if let targetDay = activeProgram?.days.first(where: { $0.workoutName == newName }) {
                        let beforePlans = weekPlans
                        // Patch 206 (F176 consistency): delete
                        // EVERY same-day session, not just the
                        // preferred one — a duplicate left
                        // behind resurfaces as the swapped-in
                        // day's recorded workout.
                        // Patch 295: accessory sessions stay;
                        // the sheet confirmed this deletion
                        // when a recorded workout exists.
                        for recorded in sessions where recorded.date.isSameDay(as: plan.date) && recorded.isAccessoryWorkout != true {
                            modelContext.delete(recorded)
                        }
                        weekPlans[index].workoutName = newName
                        weekPlans[index].isRest = false
                        weekPlans[index].exercises = targetDay.exercises
                        if !savePlanEdits() {
                            weekPlans = beforePlans
                        }
                    }
                }
                swapDay = nil
    }

    // Patch 549: expanded-day activity list, verbatim from
    // dayRowExpandedActions (see the call site).
    @ViewBuilder
    private func dayRowActivityList(plan: WeekDayPlan, dayActivities: [ActivityLog]) -> some View {
            if !dayActivities.isEmpty {
                Text("Activity")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.bottom, PlatonLayout.space4)
                ForEach(dayActivities, id: \.persistentModelID) { activity in
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.surfaceSecondary)
                                .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                            Image(systemName: activityIconName(activity))
                                .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                            Text(activity.displayLabel)
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(1)
                            let subline = activitySubline(activity)
                            if !subline.isEmpty {
                                Text(subline)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(1)
                            }
                            if let note = activity.note, !note.isEmpty {
                                // `.wk-act-n` margin-top 2 vs
                                // `.wk-act-s` margin-top 1: the
                                // 1pt stack spacing + 1pt top
                                // padding is the 2pt note gap
                                // (2pt also when no subline).
                                Text(note)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .italic()
                                    .foregroundStyle(PlatonColor.muted)
                                    .lineLimit(2)
                                    .padding(.top, PlatonLayout.space1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Patch 718: chevron hint — the row
                        // taps into Edit activity (mockup A).
                        Image(systemName: "chevron.right")
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .padding(.vertical, PlatonLayout.space10)
                    // Patch 134 (F66): the row IS the
                    // edit affordance — tapping it
                    // reopens the Add form prefilled
                    // for this log. No visual change:
                    // the row keeps its exact layout.
                    .contentShape(Rectangle())
                    .platonPressHighlight()
                    .onTapGesture {
                        addActivityDay = plan.date
                        editingActivity = activity
                        showAddActivity = true
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Edit activity")
                    // Patch 718: press-and-hold anchored
                    // menu (mockup C); tap still edits.
                    .contextMenu {
                        Button {
                            addActivityDay = plan.date
                            editingActivity = activity
                            showAddActivity = true
                        } label: {
                            Label("Edit activity", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            activityPendingDelete = activity
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                    }
                }
            }
    }

    // Patch 549: recorded-session rows for multi-session
    // days, verbatim from dayRowExpandedActions.
    @ViewBuilder
    private func dayRowRecordedRows(plan: WeekDayPlan, daySessions: [WorkoutSession], prCounts: [PersistentIdentifier: Int]) -> some View {
                    if daySessions.count > 1 {
                        ForEach(Array(daySessions.enumerated()), id: \.element.persistentModelID) { _, recorded in
                            let occurrence = daySessions
                                .prefix(while: { $0.persistentModelID != recorded.persistentModelID })
                                .filter { $0.workoutName == recorded.workoutName }.count + 1
                            let label = SameDayWorkoutLabel.label(
                                name: recorded.workoutName.isEmpty ? "Workout" : recorded.workoutName,
                                occurrence: occurrence)
                            let recordedPRs = prCounts[recorded.persistentModelID] ?? 0
                            HStack(spacing: PlatonLayout.space4) {
                                Text(label)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.text)
                                Text("· \(recorded.exercises.count) exercise\(recorded.exercises.count == 1 ? "" : "s")\(recorded.durationMinutes.map { ", \($0) min" } ?? "")\(recordedPRs > 0 ? ", \(recordedPRs) PR\(recordedPRs == 1 ? "" : "s")" : "")")
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .monospacedDigit()
                                Spacer()
                                Button("Review") {
                                    if recorded.sessionUUID == nil {
                                        recorded.ensureSessionUUID()
                                        modelContext.platonSaveChecked()
                                    }
                                    previewSessionID = recorded.sessionUUID
                                    previewDate = plan.date
                                }
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.accent)
                                .frame(minHeight: 44)
                                .buttonStyle(PlatonPressOpacityStyle())
                            }
                        }
                    }
    }

    // MARK: - Patch 563 native kebab menus

    /// Patch 563 (Apple-feel #8): the day-row ⋯ menu as a
    /// native `Menu` on the kebab — system anchor morph,
    /// drag-through selection, tap-outside dismissal. The
    /// two reference rows keep their descriptions as menu
    /// item subtitles; Delete keeps its danger role and its
    /// hide rule (hidden on an untouched rest day), and
    /// still lands on the same confirmation.
    private func dayMenu(plan: WeekDayPlan) -> some View {
        // The hide-rule inputs are read inside the menu
        // content, so they are only computed when the menu
        // opens, not on every schedule render.
        return Menu {
            dayMenuItems(plan: plan)
        } label: {
            PlatonKebabGlyph()
                .frame(width: 44, height: 44)
        }
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false))
        .disabled(scheduleReorderDragging)
    }

    /// Patch 689: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func dayMenuItems(plan: WeekDayPlan) -> some View {
            let hasSession = session(for: plan.date) != nil
            let hasOutsideFull = activities.contains { $0.date.isSameDay(as: plan.date) && $0.kind == .fullWorkout }
            Button {
                swapDay = plan
            } label: {
                Label("Swap workout", systemImage: "arrow.left.arrow.right")
                Text("Replace this workout with one from your programs or saved workouts.")
            }
            if !(plan.isRest && plan.exercises.isEmpty && !hasSession && !hasOutsideFull) {
                Button(role: .destructive) {
                    pendingDeletePlan = plan
                } label: {
                    Label("Delete workout", systemImage: "trash")
                    Text("Remove this workout and make it a rest day.")
                }
                .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
            }
    }

    /// Patch 563: the "This Week's Schedule" header ⋯ menu
    /// items for the native `Menu` on the header kebab.
    /// Five reference rows, in reference order, descriptions
    /// as subtitles; destinations unchanged.
    @ViewBuilder
    private var headerMenuItems: some View {
        // Patch 555 (user, Dec 27, 2026): Exercise
        // Library lives in this options menu, not as a
        // card under the schedule. Same destination
        // (`showLibrary`), same count line.
        Button {
            showLibrary = true
        } label: {
            Label("Exercise Library", systemImage: "book")
            Text("\(ExerciseLibrary.count) exercises · form guides & history")
        }
        Button {
            showReviews = true
        } label: {
            Label("Progress reviews", systemImage: "list.clipboard")
            Text("See when each workout's next progress review is due.")
        }
        Button {
            showEvolves = true
        } label: {
            Label("How your plan evolves", systemImage: "chart.line.uptrend.xyaxis")
            Text("How progress reviews keep what works and change what has stalled.")
        }
        Button {
            showAccessory = true
        } label: {
            Label("Accessory workouts", systemImage: "plus")
            Text("Optional supplementary routines to enhance your training.")
        }
        Button {
            showPrograms = true
        } label: {
            Label("See all programs", systemImage: "list.bullet")
            Text("View your list of previous programs or create a new one.")
        }
    }

    // MARK: - Mesocycle status block (`.card` section, N-07)

    /// The Workout-tab mesocycle block: a `.card` section —
    /// card-head title + phase pill, subline, `.meso-dots`,
    /// guidance foot. Status only since Patch 253 (user
    /// design Dec 15, 2026): the check-in button moved to the
    /// Dashboard as a daily checklist row. The one exception
    /// is today's fatigue suggestion box / applied notice,
    /// which still render inside this card when today's
    /// recorded check-in produces a suggestion — Apply here,
    /// before the workout, is the application point.
    /// Tab-block phase uses TODAY, as before.
    private func mesocycleBlock(profile: Profile) -> some View {
        let state = mesoCardState(profile: profile)
        return PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                    // `.card-head` (L452): baseline row, gap 14,
                    // margin-bottom 12. Title 16/700, −0.015em;
                    // pill 11/700, 0.04em, uppercase, 4/9, r99.
                    // Patch 737 (Michael): title + week
                    // leading on ONE line, phase pill, then
                    // the info circle trailing at the right
                    // edge. Patch 730 put the circle mid-row
                    // in an expanding frame, which squeezed
                    // "Mesocycle · Week N of M" onto two
                    // lines. Title keeps layout priority and
                    // scales a touch before ever truncating
                    // (last resort only); type size itself
                    // is locked/unchanged. The circle keeps
                    // its full 44x44 hit target (no 15pt
                    // height squeeze), glyph right-aligned.
                    // Patch 738 (Michael): info circle literally
                    // after the title ("...Week 3 of 5 (i)"),
                    // BUILD pill stays top right. Compact
                    // circle so its 44pt frame no longer
                    // inflates the header row.
                    HStack(alignment: .center, spacing: PlatonLayout.space6) {
                        Text(state.title)
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingSection)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        PlatonInfoButton(
                            title: "Mesocycle",
                            message: "A mesocycle is a block of hard training weeks followed by an easier deload week, then it repeats.\n\nRamp week reps %: in a ramp week your rep target is that share of your usual reps — 77% of a usual 10 reps is about 8. It builds week by week to the final hard week.\n\nDeload %: in the deload week, weight, reps and sets scale to those shares of usual so you recover.\n\nReps in reserve: how many more reps you could have done when you stop a set.\n\nVolume check: muscles under 10 sets a week may be under-trained; over 20 may be more than you can recover from. Sets count toward the primary muscle only.",
                            accessibilityLabel: "About mesocycle percentages",
                            compact: true)
                        Spacer(minLength: PlatonLayout.gapRow)
                        PlatonChip(text: state.pillText, color: state.pillForeground, uppercase: true, background: state.pillBackground)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.bottom, PlatonLayout.space6)
                    // Subline: muted, 500, 14. Patch 445:
                    // active-cycle states carry none — the
                    // "Cycle 1 · Build phase · Deload in…"
                    // line is gone; ramp + volume guidance
                    // below stays. Off / not-started states
                    // keep their explanatory subline.
                    if let subline = state.subline {
                        Text(subline)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    // `.meso-dots` (L1952): 13px dots, gap 7,
                    // margin-top 12, wrapping.
                    BadgeFlow(spacing: PlatonLayout.space7) {
                        ForEach(state.dots.indices, id: \.self) { index in
                            mesoDotView(dot: state.dots[index])
                        }
                    }
                    .padding(.top, state.subline == nil ? 0 : 12)
                    // Guidance foot: faint, 500, 14, line-height
                    // 1.5, margin-top 12 (the inline style in
                    // `renderMesoBlock` overrides `.card .foot`).
                    if let guidance = state.guidance {
                        Text(guidance)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                            // Patch 268.1: deload percentages
                            // stay on one line, scaling down
                            // a touch before ever wrapping.
                            .lineLimit(state.guidanceIsOneLine ? 1 : nil)
                            .minimumScaleFactor(state.guidanceIsOneLine ? 0.75 : 1)
                            .padding(.top, PlatonLayout.space12)
                    }
                    // Patch 677: an extended deload is
                    // visible and removable, never sticky
                    // and silent. Removing it during the
                    // extension week ends the deload and
                    // the next cycle starts this week.
                    if currentCycleExtraDeloadWeeks(profile: profile) > 0 {
                        HStack(spacing: PlatonLayout.space9) {
                            Text("Deload extended by \(currentCycleExtraDeloadWeeks(profile: profile)) week\(currentCycleExtraDeloadWeeks(profile: profile) == 1 ? "" : "s").")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Remove extension") {
                                removeDeloadExtension(profile: profile)
                            }
                            .platonSecondary()
                        }
                        .padding(.top, PlatonLayout.space12)
                    }
                    // Patch 253: no check-in button here — the
                    // daily check-in is a Dashboard checklist
                    // row. The suggestion box below renders
                    // ONLY when today's recorded check-in
                    // produces a suggestion that has not been
                    // applied or dismissed today; the applied
                    // notice renders for the rest of that day.
                    // Suggestion box: margin-top 12, amberSoft
                    // bg, amber 50% border; paragraphs 14/600;
                    // Apply/Dismiss in shared primary/secondary
                    // geometry (Patch 206, F166).
                    if let suggestion = todaysFatigueSuggestion(profile: profile) {
                        let conditionKey = todaysDailyCheckInEntry.map(dailyCheckInConditionKey) ?? mesocycleCheckInConditionKey(day: Date(), soreness: fatigueSoreness, sleep: fatigueSleep)
                        if fatigueAppliedCondition == conditionKey || fatigueAppliedCondition == mesocycleCheckInConditionKey(day: Date(), soreness: fatigueSoreness, sleep: fatigueSleep) {
                            // Applied notice: `<p class="foot">`
                            // with inline margin-top 12.
                            Text(appliedFatigueMessage(for: FatigueSuggestion(rawValue: fatigueAppliedSuggestionRaw) ?? suggestion))
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.space12)
                        } else if fatigueDismissedCondition != conditionKey && fatigueDismissedCondition != mesocycleCheckInConditionKey(day: Date(), soreness: fatigueSoreness, sleep: fatigueSleep) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(fatigueSuggestionText(for: suggestion, soreness: fatigueSoreness))
                                    .platonFont(PlatonType.sub, weight: .semibold)
                                    .foregroundStyle(PlatonColor.text)
                                    .lineSpacing(3)
                                if profile.goal == .loseFat {
                                    Text("Your goal is fat loss — it may also be worth reviewing your calorie target at your next weekly check-in. This is advisory only; your targets have not changed.")
                                        .platonFont(PlatonType.sub, weight: .semibold)
                                        .foregroundStyle(PlatonColor.text)
                                        .lineSpacing(3)
                                        .padding(.top, PlatonLayout.space8)
                                }
                                HStack(spacing: PlatonLayout.space9) {
                                    Button("Apply") { applyFatigueSuggestion(suggestion, profile: profile) }
                                        .platonPrimary()
                                    Button("Dismiss") {
                                        fatigueDismissedCondition = conditionKey
                                    }
                                        .platonSecondary()
                                }
                                .padding(.top, PlatonLayout.space11)
                            }
                            .padding(.vertical, PlatonLayout.space11)
                            .padding(.horizontal, PlatonLayout.cardPadH)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PlatonColor.amberSoft)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                    .stroke(PlatonColor.amber.opacity(0.5), lineWidth: 1)
                            )
                            .padding(.top, PlatonLayout.space12)
                        }
                    }
                    // Patch 275: readiness line from today's
                    // check-in (soreness/sleep/hours/effort).
                    // Apply drops one set per exercise in
                    // today's workout; never applied silently.
                    if let entry = todaysDailyCheckInEntry,
                       let readinessText = dailyReadinessText(for: entry) {
                        if readinessAppliedDay == entry.dayKey {
                            Text("Applied — one set fewer per exercise in today's workout. Hold weights if reps feel heavy.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                                .padding(.top, PlatonLayout.space12)
                        } else if readinessDismissedDay != entry.dayKey {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(readinessText)
                                    .platonFont(PlatonType.sub, weight: .semibold)
                                    .foregroundStyle(PlatonColor.text)
                                    .lineSpacing(3)
                                HStack(spacing: PlatonLayout.space9) {
                                    Button("Apply −1 set") { readinessAppliedDay = entry.dayKey }
                                        .platonPrimary()
                                    Button("Dismiss") { readinessDismissedDay = entry.dayKey }
                                        .platonSecondary()
                                }
                                .padding(.top, PlatonLayout.space11)
                            }
                            .padding(.vertical, PlatonLayout.space11)
                            .padding(.horizontal, PlatonLayout.margin)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PlatonColor.amberSoft)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                    .stroke(PlatonColor.amber.opacity(0.5), lineWidth: 1)
                            )
                            .padding(.top, PlatonLayout.space12)
                        }
                    }
                }
            }
            // Patch 368 (user, Dec 20, 2026): no bottom
            // padding tweak here — the parent stack's
            // `PlatonLayout.gap` (9.5pt) is the same spacing
            // used between every day row below, so the gap
            // between this card and the Monday row matches
            // the gaps between all the pills. The old −8pt
            // (W-11) left only ~1.5pt there.
    }

    /// Exact `evalCheckin` suggestion copy (L38553–38557).
    private func fatigueSuggestionText(for suggestion: FatigueSuggestion, soreness: Int) -> String {
        switch suggestion {
        case .extendDeload:
            return "Soreness is \(soreness)/5 and sleep was poor — consider extending this deload by one week."
        case .bringDeloadForward:
            return "Soreness is \(soreness)/5 and sleep was poor — consider bringing the deload forward to this week."
        }
    }

    /// Exact applied-notice copy (L38559+).
    private func appliedFatigueMessage(for suggestion: FatigueSuggestion) -> String {
        switch suggestion {
        case .extendDeload:
            return "Applied — this deload is extended by one week."
        case .bringDeloadForward:
            return "Applied — the deload now starts this week."
        }
    }

    /// The suggestion TODAY's recorded check-in produces
    /// (Patch 253): nil unless a check-in is recorded today —
    /// yesterday's answers never fire a stale suggestion, and
    /// no check-in today means no suggestion. The rule itself
    /// is unchanged (`fatigueSuggestion`, W-31: no suggestion
    /// prestart). Derived on every render, never stored, so
    /// Apply/Dismiss bookkeeping is the day-scoped condition
    /// key alone.
    /// Today's dated check-in entry (Patch 275), falling back
    /// to the legacy AppStorage inputs when today was recorded
    /// before the history series existed.
    private var todaysDailyCheckInEntry: DailyCheckInEntry? {
        guard mesocycleCheckInRecorded(raw: mesocycleCheckInDaysRaw, on: Date()) else { return nil }
        if let entry = dailyCheckInEntry(from: dailyCheckInHistoryRaw, on: Date()) { return entry }
        return DailyCheckInEntry(
            dayKey: mesocycleCheckInDayKey(for: Date()),
            soreness: fatigueSoreness, sleepQuality: fatigueSleep)
    }

    /// Patch 677: extension weeks in force in the
    /// CURRENT cycle (extensions ride the anchored
    /// first cycle only, Patch 357; prestart reads the
    /// stored value).
    private func currentCycleExtraDeloadWeeks(profile: Profile) -> Int {
        let stored = max(0, profile.mesocycleDeloadExtensionWeeks ?? 0)
        guard let start = profile.mesocycleStartDate,
              let position = mesocycleCyclePosition(
                startDate: start, today: Date(),
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: stored)
        else { return stored }
        return position.extraDeloadWeeks
    }

    /// Patch 677: removing the extension also clears
    /// today's applied-fatigue bookkeeping, so the card
    /// cannot keep claiming an extension that is gone.
    private func removeDeloadExtension(profile: Profile) {
        profile.mesocycleDeloadExtensionWeeks = 0
        fatigueAppliedCondition = ""
        fatigueAppliedSuggestionRaw = ""
        modelContext.platonSaveChecked()
    }

    private func todaysFatigueSuggestion(profile: Profile) -> FatigueSuggestion? {
        guard profile.mesocycleEnabled else { return nil }
        guard let entry = todaysDailyCheckInEntry else { return nil }
        guard let start = profile.mesocycleStartDate else { return nil }
        let calendar = Calendar.current
        let isPrestart = calendar.startOfDay(for: start) > calendar.startOfDay(for: Date())
        let inDeload = phase(
            startDate: start, today: Date(), hardWeeks: profile.mesocycleHardWeeks,
            deloadWeeks: profile.mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0)
        ) == .deload
        let suggestion = fatigueSuggestion(
            entry: entry, inDeloadWeek: inDeload, isPrestart: isPrestart)
        // Patch 677: extend once per cycle — an extension
        // already in force is shown with its Remove
        // control instead of being offered again.
        if suggestion == .extendDeload,
           !mesocycleCanExtendDeload(
            currentCycleExtraDeloadWeeks:
                currentCycleExtraDeloadWeeks(profile: profile)) {
            return nil
        }
        return suggestion
    }

    /// Applies a suggestion (extend +1 week / bring forward:
    /// reset extension to 0, deload takes over the current
    /// schedule week — Patch 675; anchoring `hardWeeks`
    /// before today sat mid-week and the Patch 574 aligner
    /// snapped it forward, leaving today in peak 6 of 7
    /// days). The day-scoped condition key
    /// and the applied suggestion are remembered BEFORE
    /// mutating the schedule: bringing the deload forward
    /// changes the phase (and therefore the re-derived
    /// suggestion type), so the stored pair is what identifies
    /// this application and its confirm copy (UM-21, Patch 253).
    private func applyFatigueSuggestion(_ suggestion: FatigueSuggestion, profile: Profile) {
        // Patch 677: extend once per cycle, enforced at
        // apply as well as at offer.
        if suggestion == .extendDeload,
           !mesocycleCanExtendDeload(
            currentCycleExtraDeloadWeeks:
                currentCycleExtraDeloadWeeks(profile: profile)) {
            return
        }
        fatigueAppliedCondition = todaysDailyCheckInEntry.map(dailyCheckInConditionKey) ?? mesocycleCheckInConditionKey(day: Date(), soreness: fatigueSoreness, sleep: fatigueSleep)
        fatigueAppliedSuggestionRaw = suggestion.rawValue
        // Applying clears any stored dismissal for this condition.
        fatigueDismissedCondition = ""
        switch suggestion {
        case .extendDeload:
            // Patch 357: extensions ride the anchored first
            // cycle only, so extending a deload in a reset
            // cycle re-anchors the start to that cycle's first
            // day and counts the extension from zero there —
            // otherwise the stored extension would stretch
            // cycle 1's math and shift every later cycle.
            if let start = profile.mesocycleStartDate,
               let position = mesocycleCyclePosition(
                   startDate: start, today: Date(),
                   hardWeeks: profile.mesocycleHardWeeks,
                   deloadWeeks: profile.mesocycleDeloadWeeks,
                   extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0)),
               position.cycleNumber > 1 {
                profile.mesocycleStartDate = mesocycleCurrentCycleStartDate(
                    startDate: start, today: Date(),
                    hardWeeks: profile.mesocycleHardWeeks,
                    deloadWeeks: profile.mesocycleDeloadWeeks,
                    extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0))
                profile.mesocycleDeloadExtensionWeeks = 1
            } else {
                profile.mesocycleDeloadExtensionWeeks = (profile.mesocycleDeloadExtensionWeeks ?? 0) + 1
            }
        case .bringDeloadForward:
            profile.mesocycleDeloadExtensionWeeks = 0
            profile.mesocycleStartDate = mesocycleBringDeloadForwardStartDate(
                today: Date(), hardWeeks: profile.mesocycleHardWeeks,
                weekStart: profile.weekStart)
        }
        modelContext.platonSaveChecked()
    }

    /// One `.meso-dot` (L1953–1957): 13px, surface-3 + line
    /// border; done = volt; now = link with a 3px link-soft
    /// ring; deload dots are 4px-rounded squares, and a deload
    /// "now" dot is aqua with a 3px aqua-22% ring. The ring is
    /// an overlay (the CSS `box-shadow` does not take layout
    /// space), so the 7px dot gap is unaffected.
    private func mesoDotView(dot: MesoDot) -> some View {
        let fill: Color = dot.now
            ? (dot.deload ? PlatonColor.aqua : PlatonColor.accent)
            : (dot.done ? PlatonColor.volt : PlatonColor.surface3)
        let border: Color = dot.now
            ? (dot.deload ? PlatonColor.aqua : PlatonColor.accent)
            : (dot.done ? PlatonColor.volt : PlatonColor.line)
        let ring: Color = dot.deload ? PlatonColor.aqua.opacity(0.22) : PlatonColor.linkSoft
        return mesoDotShape(deload: dot.deload)
            .fill(fill)
            .frame(width: 13, height: 13)
            .overlay(mesoDotShape(deload: dot.deload).stroke(border, lineWidth: 1))
            .overlay {
                if dot.now {
                    mesoDotShape(deload: dot.deload)
                        .stroke(ring, lineWidth: 3)
                        .frame(width: 16, height: 16)
                }
            }
    }

    private func mesoDotShape(deload: Bool) -> some Shape {
        if deload {
            return AnyShape(RoundedRectangle(cornerRadius: PlatonLayout.radius4, style: .continuous))
        }
        return AnyShape(Circle())
    }

    /// Display state for the mesocycle `.card` section, derived
    /// from `phase()` / `mesocycleCyclePosition` (Mesocycle.swift).
    /// Patch 357: cycles repeat — after the deload the card
    /// shows the next cycle (Cycle 2, 3, …) at week 1 with the
    /// dots reset, instead of sitting on "Off" forever. There
    /// are still no bonus/early-cycle adjustments. Prestart
    /// dates use the abbreviated date.
    /// Patch 420 weekly volume audit line: muscles outside
    /// 10-20 primary-muscle sets/week in the active program
    /// (Patch 710: primary only, no secondary half-credit).
    private func volumeAuditLine() -> String? {
        guard let program = activeProgram else { return nil }
        let rows: [(primaryMuscles: [String], secondaryMuscles: [String], sets: Int)] =
            program.days.filter { !$0.isRest }.flatMap { day in
                day.exercises.compactMap { exercise in
                    guard let entry = LiveExerciseLookup.entry(forId: exercise.exerciseId)
                    else { return nil }
                    return (primaryMuscles: entry.primaryMuscles,
                            secondaryMuscles: entry.secondaryMuscles,
                            sets: exercise.sets)
                }
            }
        guard !rows.isEmpty else { return nil }
        let outside = weeklyVolumeAudit(exercises: rows)
        guard !outside.isEmpty else { return nil }
        // Patch 427: one short line. The named list read as
        // a truncated text wall on the card (Dec 21
        // screenshot: "adductors 3/wk, brachialis 7.5/wk…").
        // The count is the card-level signal; per-muscle
        // detail belongs to program editing, not status.
        let under = outside.filter { $0.setsPerWeek < 10 }.count
        let over = outside.count - under
        if under > 0 && over > 0 {
            return "Volume check: \(under) under, \(over) over 10–20 sets/muscle/week."
        }
        if under > 0 {
            return "Volume check: \(under) muscle\(under == 1 ? "" : "s") under 10 sets/week."
        }
        return "Volume check: \(over) muscle\(over == 1 ? "" : "s") over 20 sets/week."
    }

    private func mesoCardState(profile: Profile) -> MesoCardState {
        let hardWeeks = profile.mesocycleHardWeeks
        // Patch 106 (F14): the user-set base deload length, clamped
        // like `phase()` clamps it. Every deload span in this card
        // — dots, phase, totals — uses it plus the fatigue
        // extensions; the old hardcoded 1-week base is gone.
        let deloadWeeks = max(1, profile.mesocycleDeloadWeeks)
        // Patch 357: extension weeks count only on the
        // anchored first cycle; after a reset the card's dots
        // and totals use the plain deload length. Prestart
        // (no position yet) keeps the stored extension.
        let storedExtraDeloadWeeks = max(0, profile.mesocycleDeloadExtensionWeeks ?? 0)
        let position = profile.mesocycleStartDate.flatMap {
            mesocycleCyclePosition(
                startDate: $0, today: Date(), hardWeeks: hardWeeks,
                deloadWeeks: deloadWeeks, extraDeloadWeeks: storedExtraDeloadWeeks)
        }
        let extraDeloadWeeks = position?.extraDeloadWeeks ?? storedExtraDeloadWeeks
        // Patch 443: rounded, matching the deload summary —
        // truncation read 28% here and 29% there for 0.29.
        // Patch 677: percentages effective today — a
        // scheduled edit does not move this week.
        let percentages = profile.mesocyclePercentages(on: Date())
        let repsPct = Int((percentages.deloadRepsPct * 100).rounded())
        let setsPct = Int((percentages.deloadSetsPct * 100).rounded())
        let weightPct = Int((percentages.deloadWeightPct * 100).rounded())
        let noStartSubline = "No mesocycle has started. Set a start date in Settings to see the current phase here."
        func dots(hardDone: Int, hardNow: Int?, deloadDone: Int, deloadNow: Int?) -> [MesoDot] {
            var result: [MesoDot] = []
            for index in 0..<max(0, hardWeeks) {
                result.append(MesoDot(done: index < hardDone, now: hardNow == index, deload: false))
            }
            for index in 0..<(deloadWeeks + extraDeloadWeeks) {
                result.append(MesoDot(done: index < deloadDone, now: deloadNow == index, deload: true))
            }
            return result
        }
        guard hardWeeks >= 1 else {
            return MesoCardState(
                title: "Mesocycle · Off", pillText: "OFF", pillKind: .open,
                subline: "Hard weeks: \(hardWeeks) · Deload at \(weightPct)% weight, \(repsPct)% reps, \(setsPct)% sets",
                dots: [], guidance: nil
            )
        }
        guard let start = profile.mesocycleStartDate else {
            return MesoCardState(
                title: "Mesocycle · Not started", pillText: "UPCOMING", pillKind: .open,
                subline: noStartSubline,
                dots: dots(hardDone: 0, hardNow: nil, deloadDone: 0, deloadNow: nil),
                guidance: nil
            )
        }
        let calendar = Calendar(identifier: .gregorian)
        let today = Date()
        let dayOffset = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: start),
            to: calendar.startOfDay(for: today)
        ).day ?? 0
        let startLabel = start.formatted(.dateTime.month(.abbreviated).day().year())
        if dayOffset < 0 {
            return MesoCardState(
                title: "Mesocycle · Not started", pillText: "UPCOMING", pillKind: .open,
                subline: "Cycle 1 begins \(startLabel) · \(hardWeeks) hard weeks, then \(deloadWeeks == 1 ? "a deload week" : "a \(deloadWeeks)-week deload")",
                dots: dots(hardDone: 0, hardNow: nil, deloadDone: 0, deloadNow: nil),
                guidance: "Your cycle hasn't started yet — it begins \(startLabel)."
            )
        }
        let weekIndex = position?.weekIndex ?? (dayOffset / 7)
        let phaseNow = phase(
            startDate: start, today: today, hardWeeks: hardWeeks,
            deloadWeeks: deloadWeeks,
            extraDeloadWeeks: extraDeloadWeeks
        )
        switch phaseNow {
        case .build(let week):
            return MesoCardState(
                title: "Mesocycle · Week \(week) of \(hardWeeks)", pillText: "BUILD", pillKind: .build,
                subline: nil, // Patch 445: cycle/phase line removed; ramp + volume guidance stays.
                dots: dots(hardDone: weekIndex, hardNow: weekIndex, deloadDone: 0, deloadNow: nil),
                guidance: (mesocycleRampPct(profile: profile, phase: phaseNow).map {
                    "Ramp week \(week) of \(hardWeeks): reps \(Int(($0 * 100).rounded()))%."
                } ?? (week == 1
                    ? "Week 1 of \(hardWeeks): leave 2–3 reps in reserve on every set."
                    : week == 2
                    ? "Week 2 of \(hardWeeks): leave 1–2 reps in reserve."
                    : "Week \(week) of \(hardWeeks): leave 0–1 reps in reserve — nearly to failure."))
            )
        case .peak:
            return MesoCardState(
                title: "Mesocycle · Week \(hardWeeks) of \(hardWeeks)", pillText: "PEAK", pillKind: .warn,
                subline: nil, // Patch 445: same removal as Build.
                dots: dots(hardDone: weekIndex, hardNow: weekIndex, deloadDone: 0, deloadNow: nil),
                guidance: mesocycleRampPct(profile: profile, phase: phaseNow).map {
                    "Ramp week \(hardWeeks) of \(hardWeeks): reps \(Int(($0 * 100).rounded()))% + 1 rep — 0–2 in reserve."
                } ?? "Peak week: target is your usual plus 1 rep — 0–2 reps in reserve. Failure only on the last set of stable machine/isolation work — compounds stop with 1–2 reps left in the tank."
            )
        case .deload:
            let deloadIndex = weekIndex - hardWeeks
            return MesoCardState(
                title: "Mesocycle · Deload week", pillText: "DELOAD", pillKind: .good,
                subline: nil, // Patch 445: same removal as Build; deload percentages guidance stays.
                dots: dots(hardDone: hardWeeks, hardNow: nil, deloadDone: deloadIndex, deloadNow: deloadIndex),
                // Patch 268: the user's exact one line, from
                // their settings; the paragraph is gone.
                // Patch 268.1: pinned to one line (268.1
                // dropped the redundant "Deload Week:"
                // prefix; the title already says it).
                guidance: deloadWeekSummary(
                    weightPct: percentages.deloadWeightPct,
                    setsPct: percentages.deloadSetsPct,
                    repsPct: percentages.deloadRepsPct),
                guidanceIsOneLine: true
            )
        case .off:
            // Patch 357: cycles repeat, so .off after the start
            // no longer happens; this arm is only a fallback.
            // The subline falls back to the settings summary.
            return MesoCardState(
                title: "Mesocycle · Off", pillText: "OFF", pillKind: .open,
                subline: "Hard weeks: \(hardWeeks) · Deload at \(weightPct)% weight, \(repsPct)% reps, \(setsPct)% sets",
                dots: dots(hardDone: hardWeeks, hardNow: nil, deloadDone: deloadWeeks + extraDeloadWeeks, deloadNow: nil),
                guidance: nil
            )
        }
    }

    /// `.pill` kind for the mesocycle card-head pill (L618–624):
    /// open = surface-2/faint, good = volt 15%/volt,
    /// warn = amber 14%/amber. Patch 728: BUILD gets its
    /// own `build` kind (accent-soft `linkSoft` fill, accent
    /// ink) — an active build week is neither the grey
    /// not-running read OFF/UPCOMING keep on `open`, nor
    /// the volt done/good read DELOAD keeps on `good`.
    private enum MesoPillKind { case open, build, good, warn }

    private struct MesoDot {
        var done: Bool
        var now: Bool
        var deload: Bool
    }

    private struct MesoCardState {
        var title: String
        var pillText: String
        var pillKind: MesoPillKind
        var subline: String?
        var dots: [MesoDot]
        var guidance: String?
        /// Patch 268.1: the deload percentages line never
        /// wraps; longer phase guidance still may.
        var guidanceIsOneLine: Bool = false

        var pillBackground: Color {
            switch pillKind {
            case .open: return PlatonColor.surfaceSecondary
            case .build: return PlatonColor.linkSoft
            case .good: return PlatonColor.voltSoft
            case .warn: return PlatonColor.amberSoft
            }
        }

        var pillForeground: Color {
            switch pillKind {
            case .open: return PlatonColor.muted
            case .build: return PlatonColor.accent
            case .good: return PlatonColor.volt
            case .warn: return PlatonColor.amber
            }
        }
    }
}

// MARK: - Shared workout helpers (file scope, testable)

/// Deload set count: the deload sets % of the program sets,
/// rounded to the nearest whole set exactly as deloadReps rounds
/// reps, minimum 1. File scope (not private) so tests pin the
/// rounding table template seeding relies on: 67% of 3 → 2,
/// of 4 → 3, of 5 → 3, of 2 → 1, of 1 → 1.
func deloadSetCount(programSets: Int, setsPct: Double) -> Int {
    max(1, Int((Double(programSets) * setsPct).rounded()))
}

/// Ramp reps % for a hard-week phase (Patch 268), or nil
/// when the ramp is off / the phase is not a hard week.
/// Peak is the final hard week, so it reads the ramp end.
/// Patch 677: percentages are the ones effective ON
/// `date` (the workout/session date), so a scheduled
/// edit never moves the current week or reinterprets a
/// past session.
func mesocycleRampPct(
    profile: Profile, phase: CyclePhase?, on date: Date = Date()
) -> Double? {
    let percentages = profile.mesocyclePercentages(on: date)
    guard percentages.rampEnabled, let phase else { return nil }
    let week: Int
    switch phase {
    case .build(let buildWeek): week = buildWeek
    case .peak: week = profile.mesocycleHardWeeks
    case .deload, .off: return nil
    }
    return mesocycleRampRepsPct(
        week: week, hardWeeks: profile.mesocycleHardWeeks,
        startPct: percentages.rampStartRepsPct,
        endPct: percentages.rampEndRepsPct)
}

/// Patch 677: whether this exercise must carry a real
/// load for a set to count as demonstrated. A custom
/// weight-and-reps exercise always does; a custom
/// bodyweight/timed one never does; bundled entries
/// follow their equipment kind.
func exerciseRequiresLoad(_ entry: ExerciseEntry?) -> Bool {
    guard let entry else { return false }
    if let customType = entry.customType {
        return customType == .weightReps
    }
    return mesocycleRequiresLoad(
        kind: equipmentKind(forEquipment: entry.equipment))
}

/// Whether Finish on these exercises needs the empty-workout
/// confirmation (assistant-chosen, Patch 22): zero completed
/// sets, and the user has not already confirmed finishing empty
/// in this view lifetime. Checked on the exercises as entered,
/// before blank-set dropping — an effort-ticked 0x0 set counts
/// as completed here, and finish() keeps its exercise (SM-6).
/// File scope (not private) so tests pin the rule.
func finishNeedsEmptyConfirmation(exercises: [LoggedExercise], confirmedEmptyFinish: Bool) -> Bool {
    !confirmedEmptyFinish && !exercises.flatMap(\.sets).contains(where: \.isComplete)
}

/// Largest-remainder rounding for share percentages: floor every
/// exact share, then hand the leftover points, one each, to the
/// largest fractional remainders in order (Swift's `sorted` is
/// stable, so tied remainders keep listed order — primaries
/// first, since callers list them first). The result always sums
/// to exactly 100 when the inputs sum to 100. File scope so
/// tests pin the rounding table.
func largestRemainderPercents(exactPercents: [Double]) -> [Int] {
    var percents = exactPercents.map { Int($0.rounded(.down)) }
    var leftover = 100 - percents.reduce(0, +)
    let order = exactPercents.indices.sorted { a, b in
        let remainderA = exactPercents[a] - exactPercents[a].rounded(.down)
        let remainderB = exactPercents[b] - exactPercents[b].rounded(.down)
        return remainderA > remainderB
    }
    var cursor = 0
    while leftover > 0, !order.isEmpty {
        percents[order[cursor % order.count]] += 1
        leftover -= 1
        cursor += 1
    }
    return percents
}

/// Parses a set field's typed text (UM-24): empty means blank
/// (0), a valid finite number means itself clamped at 0, and
/// anything else means nil — leave the stored value untouched
/// while the user is mid-typing. File scope so tests pin it.
func parseSetWeight(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    guard let value = Double(trimmed), value.isFinite else { return nil }
    return max(0, value)
}

/// Parses a set field's rep text (UM-24): same rule as
/// `parseSetWeight`, integer only. File scope so tests pin it.
func parseSetReps(_ text: String) -> Int? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    guard let value = Int(trimmed) else { return nil }
    return max(0, value)
}

/// Whether an exercise is truly blank for finish() (SM-6): every
/// set is 0x0, unticked, and unrated, and the exercise carries no
/// note. Anything else — a note, a ticked set, or an
/// effort-rated set, even at 0x0 — is kept. An exercise with no
/// sets at all is blank by the same rule. File scope so tests
/// pin it.
func exerciseIsBlankOnFinish(_ exercise: LoggedExercise) -> Bool {
    if let note = exercise.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return false
    }
    // Patch 331: a set note, recorded hold seconds, or
    // wrap-up feedback is content — Finish dropped it.
    if exercise.feedback != nil { return false }
    return exercise.sets.allSatisfy {
        $0.weight == 0 && $0.reps == 0 && !$0.isComplete && $0.effort == nil
            && ($0.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && ($0.seconds ?? 0) <= 0
    }
}

/// Stable key for one fatigue condition (suggestion + soreness +
/// sleep), shared by the dismissal rule and the applied-condition
/// rule (UM-21). File scope so tests pin the keying.
func fatigueConditionKey(suggestion: FatigueSuggestion, soreness: Int, sleep: String) -> String {
    "\(suggestion.rawValue)-\(soreness)-\(sleep)"
}

/// Short day label (reference `wkDayLabel`, L34935): "Mon, Nov 30"
/// — abbreviated weekday + ", " + abbreviated month + day. Used
/// by the day-menu subline (W-03) and the reorder panel rows
/// (W-08).
func wkDayLabelString(for date: Date) -> String {
    let dow = date.formatted(.dateTime.weekday(.abbreviated))
    let monthDay = date.formatted(.dateTime.month(.abbreviated).day())
    return "\(dow), \(monthDay)"
}

// MARK: - Swap page

private struct SwapDaySheet: View {
    var plan: WeekDayPlan
    /// The week's plans: the panel's rows are this week's OTHER
    /// saved workout names (W-09).
    var plans: [WeekDayPlan]
    /// Patch 295: swapping deletes the day's recorded
    /// workout — when one exists, picking confirms first,
    /// naming that cost. Patch 522: a count, not a flag —
    /// two same-name sessions can both be recorded that
    /// day and the swap deletes both, so the warning
    /// says how many.
    var recordedWorkoutCount: Int = 0
    private var hasRecordedWorkout: Bool { recordedWorkoutCount > 0 }
    var onSwap: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pendingName: String?

    /// The week's other saved workout names (reference
    /// `buildWkSwap`: deduped non-rest day names across `wkDays`,
    /// excluding the current day's name, in week order). The
    /// "Saved template" description is the row label the
    /// reference renders — the source is the week, not a
    /// saved-templates store.
    private var savedNames: [String] {
        var seen: [String] = []
        for other in plans where other.id != plan.id && !other.isRest {
            let name = other.workoutName
            if !name.isEmpty && !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    // Pushed page: no own NavigationStack — the caller pushes
    // this onto the tab's single NavigationStack, with the
    // shared pushed-page chrome. In-sheet panel (W-09): the
    // note plus `.wk-opt` rows; tapping a row swaps at once.
    // The six hardcoded suggestions, free-text field, and Swap
    // button are removed.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                Text("Workouts from the exercise library. Pick one to take this day's slot.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                    .padding(.top, PlatonLayout.space8)
                    .padding(.bottom, PlatonLayout.space6)
                // Patch 93.4: when every other day is a rest day
                // or shares this day's name, there is nothing to
                // swap with — say so instead of showing only the
                // explanatory text above an empty list.
                if savedNames.isEmpty {
                    PlatonEmptyState(message: "No other workouts this week to swap with.", compact: true, showsIcon: false)
                }
                ForEach(savedNames, id: \.self) { name in
                    WkOptRow(
                        title: name,
                        description: "Saved template"
                    ) {
                        if hasRecordedWorkout {
                            pendingName = name
                        } else {
                            onSwap(name)
                            dismiss()
                        }
                    }
                }
            }
            .padding(PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: "Swap workout")
        // Patch 295: recorded-workout deletion confirmation.
        // Patch 568: native destructive confirm.
        .overlay {
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($pendingName),
                    title: "Replace this day's workout?",
                    message: pendingName.map { name in
                        recordedWorkoutCount > 1
                            ? "This day already has \(recordedWorkoutCount) recorded workouts. Swapping in \(name) deletes those recorded workouts — their exercises belong to the workout being replaced. Accessory workouts and other logged activities that day are kept. This cannot be undone."
                            : "This day already has a recorded workout. Swapping in \(name) deletes that recorded workout — its exercises belong to the workout being replaced. Accessory workouts and other logged activities that day are kept. This cannot be undone."
                    } ?? "",
                    confirmLabel: "Swap and delete recorded",
                    destructive: true,
                    onConfirm: {
                        if let name = pendingName {
                            onSwap(name)
                            dismiss()
                        }
                    },
                    clear: { pendingName = nil })
        }
    }
}

/// Fatigue check-in: soreness (1-5), last night's sleep, and the
/// last session's effort. High soreness (4+) plus poor sleep fires
/// the Logic fatigue rule: extend a deload already under way, or
/// bring the deload forward. Apply changes the schedule (persisted);
/// Dismiss hides the suggestion until its condition changes
/// (soreness, sleep, and dismissal are persisted). Nothing here
/// changes calorie targets — the advisory line only suggests
/// reviewing them when fatigue is high during a cut.
/// Fatigue check-in SHEET (W-29/W-30): the reference
/// `#checkin-sheet` (HTML L5162, `openFatigueCheckin` L38538).
/// Opened by the Dashboard daily check-in row since Patch 253
/// (internal, not private, so DashboardView can present it).
/// Inputs:
/// soreness toggle buttons 1–5, sleep-hours number field,
/// sleep-quality toggles, effort toggles — each toggle clears on
/// re-tap (L38543–38550). Save runs `evalCheckin` (via the
/// caller's `onSave`) and closes the sheet; closing without Save
/// just closes it. Sleep hours are stored but play no part in
/// the suggestion rule, exactly as in the reference. The inline
/// always-visible view, its Stepper, its segmented picker, and
/// its last-session-effort context line are gone — none has a
/// reference counterpart in this sheet. Inputs persist in the
/// same AppStorage keys the inline view used (soreness default
/// 3, sleep "Good" — retained continuity, flagged in the report;
/// the reference opens with nothing selected).
struct FatigueCheckInSheet: View {
    /// Patch 253: the daily check-in starts blank — yesterday's
    /// answers must not prefill today. When true, the stored
    /// inputs clear on first appear; closing without Save
    /// records nothing (the caller records the day on Save).
    var resetInputsOnAppear: Bool = false
    var onSave: () -> Void
    @State private var didResetInputs = false

    @Environment(\.dismiss) private var dismiss
    /// Patch 295: drafts, not AppStorage — tapping answers
    /// used to mutate the stored inputs before Save, so
    /// closing without saving still changed the fatigue
    /// inputs. Stored values write only on Save below.
    @State private var soreness = 0
    @State private var sleep = ""
    @State private var sleepHrs = ""
    @FocusState private var sleepHoursFocused: Bool // Patch 567 (#3)
    @State private var effort = ""
    @AppStorage("platon.fatigue.soreness") private var storedSoreness = 3
    @AppStorage("platon.fatigue.sleep") private var storedSleep = "Good"
    @AppStorage("platon.fatigue.sleepHrs") private var storedSleepHrs = ""
    @AppStorage("platon.fatigue.effort") private var storedEffort = ""
    /// Patch 275: dated history series (see Mesocycle.swift).
    @AppStorage(dailyCheckInHistoryStorageKey) private var historyRaw = ""
    /// Patch 358: yesterday's schedule + logged sessions, so a
    /// rest day swaps the effort toggles for a rest-day note.
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @Query private var dayNames: [DayPlanName]

    /// Patch 358: yesterday was a scheduled rest day and
    /// nothing was logged (see `checkInYesterdayWasRest`).
    private var yesterdayWasRest: Bool {
        let calendar = Calendar.current
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()) else {
            return false
        }
        let weekday = calendar.component(.weekday, from: yesterday)
        return checkInYesterdayWasRest(
            programDayIsRest: programs.first { $0.isActive }?
                .day(forWeekday: weekday)?.isRest,
            yesterdayWeekday: weekday,
            hasDayOnlyWorkout: dayNames.contains { $0.date.isSameDay(as: yesterday) },
            hadSessionYesterday: sessions.contains {
                $0.date.isSameDay(as: yesterday) && !$0.exercises.isEmpty
            })
    }

    /// Patch 358: the effort that saves — "rest" after a rest
    /// day whatever an earlier answer said, else the toggle.
    private var effectiveEffort: String {
        yesterdayWasRest ? "rest" : effort
    }

    /// Explicit internal init (Patch 253): the private @State /
    /// @AppStorage properties make the memberwise initializer
    /// file-private, and DashboardView presents this sheet now.
    init(resetInputsOnAppear: Bool = false, onSave: @escaping () -> Void) {
        self.resetInputsOnAppear = resetInputsOnAppear
        self.onSave = onSave
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                // Sheet header (menu pattern): back
                // circle + centered title + 40pt spacer.
                HStack(spacing: PlatonLayout.gap) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.muted)
                            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                            )
                            // Patch 538: 44pt hit target like
                            // the shared bar (visual circle
                            // unchanged); without it the circle
                            // sat truly at the 12pt corner.
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Back")
                    Text("Check-in")
                        .platonFont(PlatonType.body, weight: .bold)
                        .tracking(PlatonType.trackingRow)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer()
                        .frame(width: 40)
                }
                // Intro `.set-note` with the sheet's inline
                // margin-top 16 (stack 8 + 8 here).
                Text("Thirty seconds, honestly answered. Anything left blank stays blank — nothing is guessed for you.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                    .padding(.top, PlatonLayout.space8)
                    .padding(.bottom, PlatonLayout.space6)
                // Patch 730: direction named — 1 is barely
                // sore, 5 is very sore.
                checkinSectionHeading("Soreness — 1 barely sore, 5 very sore")
                checkinToggleRow(
                    titles: ["1", "2", "3", "4", "5"],
                    isSelected: { soreness == Int($0) ?? 0 },
                    onTap: { title in
                        let value = Int(title) ?? 0
                        soreness = (soreness == value) ? 0 : value
                    }
                )
                checkinSectionHeading("Sleep last night")
                // `.prow` Hours row: label + 84pt number input,
                // 0–24, step 0.5, placeholder "—". Blank stays
                // blank; the value never feeds the rule.
                HStack {
                    Button {
                        sleepHoursFocused = true
                    } label: {
                        Text("Hours")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    PlatonPInput(placeholder: "—", text: $sleepHrs, accessibilityName: "Sleep hours")
                        .keyboardType(.decimalPad)
                        .focused($sleepHoursFocused)
                }
                checkinToggleRow(
                    titles: ["Good", "Fair", "Poor"],
                    isSelected: { sleep == $0 },
                    onTap: { title in sleep = (sleep == title) ? "" : title }
                )
                .padding(.top, PlatonLayout.space10)
                checkinSectionHeading("Last session’s effort")
                // Patch 358: after a rest day there is no
                // session effort to rate — a plain note in
                // place of the toggles, same row geometry.
                if yesterdayWasRest {
                    Text("Yesterday was a rest day — no session effort to rate.")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, PlatonLayout.cardPadV)
                        .padding(.horizontal, PlatonLayout.margin)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                } else {
                    checkinToggleRow(
                        titles: ["Easy", "Ideal", "Max"],
                        isSelected: { effort == $0.lowercased() },
                        onTap: { title in
                            let value = title.lowercased()
                            effort = (effort == value) ? "" : value
                        }
                    )
                }
            }
            .padding(PlatonLayout.margin)
            // Patch 538: sheet-header corner clearance on
            // top of the margin (20 total at the top).
            .padding(.top, PlatonLayout.sheetHeaderTop - PlatonLayout.margin)
        }
        .background(PlatonField())
        // Patch 731: this sheet is presented bare (not via
        // PlatonSheet, Patch 557), so it never inherited
        // interactive keyboard dismissal — swipe-down on
        // the decimal pad did nothing (Michael, Jan 1).
        // Same fix as Patch 635 / live workout 715.
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            guard !didResetInputs else { return }
            didResetInputs = true
            // Patch 295: today's recorded answers prefill
            // for editing; an unrecorded day starts blank
            // (reset) or from stored inputs (other hosts).
            let todayKey = mesocycleCheckInDayKey(for: Date())
            if let entry = dailyCheckInHistory(from: historyRaw)
                .first(where: { $0.dayKey == todayKey }) {
                soreness = entry.soreness
                sleep = entry.sleepQuality
                sleepHrs = entry.sleepHours.map { $0.cleanNumber } ?? ""
                effort = entry.effort
            } else if resetInputsOnAppear {
                soreness = 0; sleep = ""; sleepHrs = ""; effort = ""
            } else {
                soreness = storedSoreness; sleep = storedSleep
                sleepHrs = storedSleepHrs; effort = storedEffort
            }
        }
        // Patch 602: no Done pill — Save rides the
        // keyboard in the footer below; the decimal pad
        // dismisses by swipe-down or tapping a toggle.
        .safeAreaInset(edge: .bottom) {
            // Sticky footer: padding-top 18, padding-bottom
            // 2, sheet-bg. The Save button is the shared
            // primary geometry (Patch 206, F166).
            // Patch 295: an all-blank check-in never counts
            // as done, and invalid sleep hours are named
            // instead of silently dropped.
            VStack(spacing: 0) {
            Button("Save check-in") {
                // Patch 295: drafts commit only here.
                storedSoreness = soreness
                storedSleep = sleep
                storedSleepHrs = sleepHrs
                storedEffort = effectiveEffort
                // Patch 275: record today's answers in the
                // dated series (same day replaces, earlier
                // days preserved), then the caller's day
                // recording / streak credit as before.
                historyRaw = upsertingDailyCheckIn(raw: historyRaw, entry: DailyCheckInEntry(
                    dayKey: mesocycleCheckInDayKey(for: Date()),
                    soreness: soreness,
                    sleepQuality: sleep,
                    sleepHours: Double(sleepHrs.replacingOccurrences(of: ",", with: ".")),
                    effort: effectiveEffort))
                onSave()
                dismiss()
            }
            .platonPrimary()
            .disabled(!canSaveCheckIn)
            if let checkInHint {
                Text(checkInHint)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, PlatonLayout.space8)
            }
            }
            .padding(.top, PlatonLayout.space15)
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.space2)
            .background(PlatonColor.sheetBg)
        }
    }

    /// Patch 295: at least one answer, and sleep hours —
    /// when typed — must be a real 0–24 value.
    private var sleepHoursValue: Double? {
        Double(sleepHrs.replacingOccurrences(of: ",", with: "."))
    }

    private var sleepHoursInvalid: Bool {
        !sleepHrs.trimmingCharacters(in: .whitespaces).isEmpty
            && !(sleepHoursValue.map { (0...24).contains($0) } ?? false)
    }

    private var hasAnyCheckInAnswer: Bool {
        // Patch 358: "rest" is context the app supplied, not
        // an answer — it never makes an otherwise blank
        // check-in saveable on its own.
        soreness > 0 || !sleep.isEmpty
            || (!effort.isEmpty && effort != "rest" && !yesterdayWasRest)
            || !sleepHrs.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var canSaveCheckIn: Bool {
        hasAnyCheckInAnswer && !sleepHoursInvalid
    }

    private var checkInHint: String? {
        if sleepHoursInvalid { return "Sleep hours must be between 0 and 24." }
        if !hasAnyCheckInAnswer { return "Answer at least one question to save today's check-in." }
        return nil
    }

    /// `.set-sec` (L1081): 16/700, −0.015em, margin 26/0/4 —
    /// composed as the 8pt stack spacing + 18pt top padding,
    /// and 4pt bottom margin via the toggle row's own spacing.
    private func checkinSectionHeading(_ title: String) -> some View {
        Text(title)
            .platonFont(PlatonType.body, weight: .bold)
            .tracking(PlatonType.trackingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, PlatonLayout.space15)
    }

    /// `.meso-pct` toggle buttons: flex-1, 1px line border,
    /// surface fill, muted 700/16, padding 12/0, r14,
    /// min-height 48 (L1943–1947), with the governing §D L2642
    /// geometry (min-height 52, padding 14/12, r16) winning on
    /// size — the same composite the `WkKindCell` uses.
    /// Selected: link-soft fill, glass-line border, link-light.
    /// Patch 569 (Apple handling #18): the row is the shared
    /// slide-select row — press and slide across soreness/
    /// sleep/effort and the fill travels with a tick per
    /// cell, like the segment. Look at rest identical
    /// (bold, link-light on link-soft, 44pt cell floor);
    /// tap-to-deselect is kept (`allowsDeselect`), and the
    /// callers' toggle logic is untouched.
    private func checkinToggleRow(
        titles: [String],
        isSelected: @escaping (String) -> Bool,
        onTap: @escaping (String) -> Void
    ) -> some View {
        PlatonSlideSelectRow(
            labels: titles,
            selectedIndex: titles.firstIndex(where: isSelected),
            allowsDeselect: true,
            selectedTextColor: PlatonColor.linkLight,
            selectedFill: PlatonColor.linkSoft,
            textWeight: .bold,
            cellMinHeight: 44,
            onSelect: { index in onTap(titles[index]) }
        )
    }
}

// MARK: - Add activity

struct AddActivityView: View {
    var date: Date
    /// The log being edited, or nil when logging a new activity
    /// (Patch 134, F66). Edit mode reuses this form prefilled;
    /// the save path mutates this log in place instead of
    /// inserting a new one.
    var editing: ActivityLog?

    /// Patch 134 (F66): edit mode seeds every field from the
    /// log being edited; Add mode keeps the blank defaults.
    /// The stored note seeds the kind note fields (with the
    /// accessory "Target muscles:" suffix split back into
    /// `selectedMuscles`), so a kind switch never drops it;
    /// kinds with no note field (Soccer, Other cardio) keep
    /// the stored note untouched on save.
    /// Patch 146 (F-33): the suffix is split off before ANY
    /// kind's note is seeded, so switching kind from
    /// Accessory can no longer leak it into another kind's
    /// note. Patch 146 (F92): the starting distance value and
    /// unit are captured here, so an untouched distance keeps
    /// its stored unit on save (see `save()`).
    init(date: Date, editing: ActivityLog? = nil) {
        self.date = date
        self.editing = editing
        guard let log = editing else { return }
        _kind = State(initialValue: log.kind)
        _customText = State(initialValue: log.customText ?? "")
        _durationText = State(initialValue: Self.numberText(log.durationMinutes))
        _caloriesText = State(initialValue: Self.numberText(log.calories))
        _distanceText = State(initialValue: Self.numberText(log.distance))
        _wattsText = State(initialValue: Self.numberText(log.avgWatts))
        _speedText = State(initialValue: Self.numberText(log.avgSpeed))
        _inclineText = State(initialValue: Self.numberText(log.incline))
        _hrText = State(initialValue: Self.numberText(log.avgHR))
        _originalDistance = State(initialValue: log.distance)
        _originalDistanceUnit = State(initialValue: log.distanceUnit)
        switch log.kind {
        case .fullWorkout:
            _fullWorkoutName = State(initialValue: log.customText ?? "")
        case .accessory:
            _accessoryWorkoutName = State(initialValue: log.customText ?? "")
        default:
            break
        }
        let storedNote = log.note ?? ""
        // Patch 146 (F-33): split the accessory suffix off
        // ONCE, here, so every kind's note seed carries only
        // the user's own note text. Before this, the bike /
        // treadmill / full seeds kept the whole stored note
        // including the suffix, so switching kind from
        // Accessory leaked "Target muscles: ..." into the
        // other kind's saved note. A muscles-only accessory
        // note ("Target muscles: ..." with no leading text)
        // parses the same way, so re-saving it never doubles
        // the suffix.
        var baseNote = storedNote
        var muscleNames: [String] = []
        if let suffix = storedNote.range(of: " — Target muscles: ") {
            baseNote = String(storedNote[..<suffix.lowerBound])
            muscleNames = storedNote[suffix.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        } else if log.kind == .accessory, storedNote.hasPrefix("Target muscles: ") {
            baseNote = ""
            muscleNames = storedNote.dropFirst("Target muscles: ".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        _bikeNote = State(initialValue: baseNote)
        _treadNote = State(initialValue: baseNote)
        _fullNote = State(initialValue: baseNote)
        _accNote = State(initialValue: baseNote)
        _selectedMuscles = State(initialValue: Set(muscleNames.filter { Self.accessoryMuscleNames.contains($0) }))
    }

    /// Patch 134: round-trip-safe number text — integral values
    /// render without a decimal ("52", not "52.0"); anything
    /// else renders at full precision, so an edit/save round
    /// trip never loses a fraction.
    private static func numberText(_ value: Double?) -> String {
        guard let value, value.isFinite, abs(value) < 1e15 else { return "" }
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        return String(value)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]

    private var profile: Profile? { profiles.first }

    /// Settings-driven distance unit (W-37): `PREFS.distance`
    /// (mi/km) + mph/kmh (L6330). No in-sheet control — the
    /// labels are statics from the profile's existing
    /// `unitsDistance` setting (Settings -> units). No profile
    /// yet means the default: mi/mph.
    private var distanceUnitLabel: String {
        profile?.unitsDistance == .kilometers ? "km" : "mi"
    }
    private var speedUnitLabel: String {
        profile?.unitsDistance == .kilometers ? "km/h" : "mph"
    }

    @State private var kind: ActivityKind = .bike
    @State private var customText = ""
    @State private var durationText = ""
    @State private var caloriesText = ""
    @State private var distanceText = ""
    /// Patch 146 (F92): the distance value and unit the edit
    /// started from, captured in `init` (Add mode: nil / "").
    /// `save()` compares the typed distance against these:
    /// an unchanged distance keeps its stored unit verbatim
    /// — no conversion is performed, because the stored
    /// number is only ever labelled, never converted, and
    /// the form has no unit control. Only a distance the
    /// user actually changes takes the current profile unit
    /// shown beside the field.
    @State private var originalDistance: Double? = nil
    @State private var originalDistanceUnit: String = ""
    @State private var wattsText = ""
    @State private var speedText = ""
    @State private var inclineText = ""
    @State private var hrText = ""
    /// Patch 578: one intensity tap prices Soccer / lifting
    /// calories (METs); nil = no estimate, never assumed.
    @State private var soccerMETs: Double?
    @State private var liftingMETs: Double?
    /// Notes are per-kind, like the reference's separate hidden
    /// inputs (`wk-act-bike-note`, `-tread-note`, `-full-note`,
    /// `-acc-note`): switching kind never clears another kind's
    /// note, and a note typed for one kind can never leak into
    /// a saved log of a kind with no note field (Soccer, Other
    /// cardio). The shared `note` state is gone for exactly that
    /// reason — see `activeNote`.
    @State private var bikeNote = ""
    @State private var treadNote = ""
    @State private var fullNote = ""
    @State private var accNote = ""
    /// Workout names are per-kind too (separate reference
    /// inputs `wk-act-full-name` / `wk-act-acc-name`, maxlength
    /// 60, required). Stored in `customText` on save: the
    /// model has no separate name field.
    @State private var fullWorkoutName = ""
    @State private var accessoryWorkoutName = ""
    /// Save-time error text (W-34): the single centered
    /// `.wk-act-err` below the Log button. The negative-number
    /// message is derived live (`displayedError`), never stored.
    @State private var activeError: String?
    /// Focus target for save failures that focus a field: a
    /// duration failure focuses Duration with NO message; a
    /// name failure focuses the name field WITH its message.
    private enum ActivityFocus: Hashable {
        case duration, workoutName, whatWasIt
    }
    @FocusState private var focusedField: ActivityFocus?

    /// Accessory target-muscle selection (`ACC_MUSCLES` chips).
    /// Persists across kind switches like the reference's
    /// selection object; only accessory saves consume it.
    @State private var selectedMuscles: Set<String> = []

    /// The note binding for the currently selected kind, or a
    /// constant empty binding for kinds with no note field.
    private var activeNote: Binding<String> {
        switch kind {
        case .bike: return $bikeNote
        case .treadmill: return $treadNote
        case .fullWorkout: return $fullNote
        case .accessory: return $accNote
        case .soccer, .otherCardio: return .constant("")
        }
    }

    /// The workout-name binding for Full / Accessory kinds.
    private var activeWorkoutName: Binding<String> {
        kind == .accessory ? $accessoryWorkoutName : $fullWorkoutName
    }

    /// For Other cardio: "What was it?" comes FIRST, then Duration,
    /// then Calories. The typed text is the label everywhere.
    /// Negative numbers are never valid for a duration, calories,
    /// distance, watts, speed, incline, or heart rate.
    ///
    /// Whether the selected kind belongs to the Cardio group
    /// (W-45): the type grid shows for these kinds.
    private var isCardioKind: Bool {
        kind == .bike || kind == .treadmill || kind == .soccer || kind == .otherCardio
    }

    /// EVERY numeric field in the sheet, visible or hidden
    /// (W-34/W-36): the reference validator
    /// (`actHasNegative`, L35119+) scans ALL number inputs in
    /// the sheet, hidden ones included — a negative in a hidden
    /// field disables Log. Hidden values persist across kind
    /// switches (no clearing anywhere); `save()` reads only the
    /// current kind's inputs.
    private var allNumericTexts: [String] {
        [durationText, caloriesText, distanceText, wattsText, speedText, inclineText, hrText]
    }

    /// Patch 134: Add logs, Edit saves — the sticky footer
    /// button and its floating keyboard copy share this label.
    private var saveButtonTitle: String { editing == nil ? "Log activity" : "Save changes" }

    private var hasNegativeValue: Bool {
        allNumericTexts.compactMap(Double.init).contains { $0 < 0 }
    }

    /// The ONE error shown (W-34): the negative message is
    /// derived live from any negative field; otherwise the
    /// stored save-time message. Never both, never more.
    private var displayedError: String? {
        if hasNegativeValue {
            return "Negative numbers can't be logged — remove the minus sign to continue."
        }
        return activeError
    }

    /// Reference `optNum`: finite and > 0, else nil. Used for
    /// the kind-scoped optional values on save.
    private func optNum(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              value.isFinite, value > 0 else { return nil }
        return value
    }

    // MARK: Patch 578 auto-calculate
    // Typed always wins; clearing a typed value brings the
    // auto value back. Exact triangle (any two of duration /
    // distance / speed derive the third, Bike + Treadmill);
    // calories estimated only where the science supports it
    // (ACSM treadmill/bike-watts, Compendium MET taps).
    // Heart rate, incline and watts are never derived.
    private var isTriangleKind: Bool { kind == .bike || kind == .treadmill }
    private var typedDuration: Double? { optNum(durationText) }
    private var typedDistance: Double? { isTriangleKind ? optNum(distanceText) : nil }
    private var typedSpeed: Double? { isTriangleKind ? optNum(speedText) : nil }
    private var autoDuration: Double? {
        guard typedDuration == nil, let d = typedDistance, let v = typedSpeed else { return nil }
        return d / v * 60
    }
    private var autoDistance: Double? {
        guard typedDistance == nil, let t = typedDuration, let v = typedSpeed else { return nil }
        return v * t / 60
    }
    private var autoSpeed: Double? {
        guard typedSpeed == nil, let t = typedDuration, let d = typedDistance else { return nil }
        return d / (t / 60)
    }
    private var effectiveDuration: Double? { typedDuration ?? autoDuration }
    private var effectiveDistance: Double? { typedDistance ?? autoDistance }
    private var effectiveSpeed: Double? { typedSpeed ?? autoSpeed }

    /// Trend weight when qualified, else latest weigh-in on
    /// or before the activity day, else nil (no estimate).
    private var estimateWeightLbs: Double? {
        if let trend = Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: date
        ) { return trend }
        return weighIns.last(where: { $0.date.dayStart <= date.dayStart })?.weightLbs
    }

    private var estimatedCalories: Double? {
        guard optNum(caloriesText) == nil,
              let minutes = effectiveDuration,
              let lbs = estimateWeightLbs, lbs > 0 else { return nil }
        let kg = lbs * 0.45359237
        switch kind {
        case .treadmill:
            guard let speed = effectiveSpeed else { return nil }
            let mph = profile?.unitsDistance == .kilometers ? speed / 1.609344 : speed
            let metersPerMinute = mph * 26.8224
            let grade = (optNum(inclineText) ?? 0) / 100
            let vo2: Double
            if mph >= 5 {
                vo2 = 3.5 + 0.2 * metersPerMinute + 0.9 * metersPerMinute * grade
            } else {
                vo2 = 3.5 + 0.1 * metersPerMinute + 1.8 * metersPerMinute * grade
            }
            return vo2 * kg / 200 * minutes
        case .bike:
            guard let watts = optNum(wattsText) else { return nil }
            let vo2 = 7 + 1.8 * (watts * 6.12) / kg
            return vo2 * kg / 200 * minutes
        case .soccer:
            guard let mets = soccerMETs else { return nil }
            return mets * 3.5 * kg / 200 * minutes
        case .fullWorkout, .accessory:
            guard let mets = liftingMETs else { return nil }
            return mets * 3.5 * kg / 200 * minutes
        case .otherCardio:
            return nil
        }
    }
    private var effectiveCalories: Double? { optNum(caloriesText) ?? estimatedCalories }

    private var estimateCaption: String? {
        guard estimatedCalories != nil, let lbs = estimateWeightLbs else { return nil }
        let weight = profile?.unitsWeight == .kilograms
            ? String(format: "%.1f kg", lbs * 0.45359237)
            : String(format: "%.1f lbs", lbs)
        switch kind {
        case .treadmill:
            let speed = effectiveSpeed ?? 0
            let mph = profile?.unitsDistance == .kilometers ? speed / 1.609344 : speed
            let rough = mph > 3.7 && mph < 5 ? " Rough between walk and run speeds." : ""
            let incline = optNum(inclineText) == nil ? ", flat (no incline entered)" : ", incline"
            return "Estimated from speed\(incline) and \(weight).\(rough) Type over it to use the console number."
        case .bike:
            return "Estimated from average power and \(weight). Type over it to use your number."
        case .soccer, .fullWorkout, .accessory:
            return "Estimated from duration, intensity and \(weight). Type over it to use your number."
        case .otherCardio:
            return nil
        }
    }

    private func autoText(_ value: Double?, decimals: Int, prefix: String = "") -> String {
        guard let value, value.isFinite else { return "Auto" }
        return prefix + String(format: "%.*f", decimals, value)
    }

    /// Patch 146 (F-32): the first numeric field the current
    /// kind actually shows (and `save()` actually reads)
    /// whose non-empty text is not a finite number — e.g.
    /// "12a". Such text must surface an error, never
    /// silently drop to nil the way `Double(_:)` / `optNum`
    /// drop it today. Hidden fields are not checked: their
    /// text is not stored for this kind (see the F120
    /// preservation in `save()`), so stale hidden text must
    /// not block a save. An empty field is valid here — it
    /// means "no value" for optional fields, and Duration's
    /// required check still runs separately in `save()`.
    private func firstInvalidNumericField() -> (label: String, text: String)? {
        var fields: [(label: String, text: String)] = [
            (label: "Duration", text: durationText),
            (label: "Calories", text: caloriesText),
        ]
        if kind == .bike || kind == .treadmill {
            fields.append((label: "Distance", text: distanceText))
        }
        if kind == .bike {
            fields.append((label: "Average power", text: wattsText))
        }
        if kind == .bike || kind == .treadmill {
            fields.append((label: kind == .bike ? "Average speed" : "Speed", text: speedText))
        }
        if kind == .treadmill {
            fields.append((label: "Incline", text: inclineText))
        }
        if kind == .bike || kind == .treadmill {
            fields.append((label: "Average heart rate", text: hrText))
        }
        for field in fields {
            let trimmed = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let value = Double(trimmed), value.isFinite else {
                return (label: field.label, text: trimmed)
            }
        }
        return nil
    }
    // Pushed page (Patch 28): no own NavigationStack — the
    // caller pushes this onto the tab's single NavigationStack.
    // Field inventory follows the reference sheet
    // (syncActFields): Other cardio asks "What was it?" first,
    // then Duration, then Calories; Bike carries distance +
    // average power + average speed + average heart rate +
    // note; Treadmill carries distance + speed + incline +
    // average heart rate + note; Soccer is Duration + Calories
    // only; Full / Accessory carry a workout name, Duration,
    // Calories, and a note (Accessory adds target-muscle
    // chips). Back chevron is the exit (UM-22: no Cancel on
    // pushed pages). The `.set-note` explainer (W-32) sits
    // after the name fields and before the kind fields; the
    // Log button is pinned in a sticky `.logwrap` footer
    // (W-33), never a scrolling button.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        // Kind selector (W-45): the `.wk-types`
                        // / `.wk-kinds` grids, NOT a menu picker
                        // (UM-27 is superseded by the reference
                        // values). The Cardio group comes first;
                        // the type grid appears when a cardio kind
                        // is selected. Tapping Cardio keeps the
                        // current cardio kind. Switching kind
                        // clears NOTHING (W-36): hidden values
                        // persist; only the error text clears.
                        // The 8pt top padding + the parent stack's
                        // 12 = the 20pt margin-top.
                        VStack(spacing: PlatonLayout.gap) {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.gap), count: 3), spacing: PlatonLayout.gap) {
                                WkKindCell(title: "Cardio", isSelected: isCardioKind, compact: true) {
                                    if !isCardioKind { kind = .bike }
                                }
                                WkKindCell(title: ActivityKind.fullWorkout.label, isSelected: kind == .fullWorkout, compact: true) {
                                    kind = .fullWorkout
                                }
                                WkKindCell(title: ActivityKind.accessory.label, isSelected: kind == .accessory, compact: true) {
                                    kind = .accessory
                                }
                            }
                            if isCardioKind {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.gap), count: 2), spacing: PlatonLayout.gap) {
                                    ForEach([ActivityKind.bike, .treadmill, .soccer, .otherCardio], id: \.self) { type in
                                        // "Bike ride" is the type-button label
                                        // only (HTML L4708). `ActivityKind.label`
                                        // stays "Bike": it is shared by
                                        // `displayLabel` and the generated
                                        // program-template names, which must
                                        // not change. Local override here.
                                        WkKindCell(title: type == .bike ? "Bike ride" : type.label, isSelected: kind == type) {
                                            kind = type
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, PlatonLayout.space8)
                        .onChange(of: kind) { _, _ in
                            activeError = nil
                        }

                        if kind == .fullWorkout || kind == .accessory {
                            // Workout name BEFORE the explainer
                            // (W-32): the name fields sit above the
                            // note in the reference sheet.
                            growRow(label: "Workout name", placeholder: kind == .accessory ? "e.g. Band work and core" : "e.g. Hotel gym session", text: activeWorkoutName, maxLength: 60, focus: .workoutName)
                        }
                        // Verbatim `.set-note` explainer (W-32,
                        // HTML L4735 area): `.set-note` margin-top
                        // 14 — the 12pt stack spacing + 2pt here.
                        Text("Duration is required. A Full workout or Accessory workout also asks for a name; Other cardio asks what the activity was. Every other field is optional, and anything you fill in shows on the logged activity.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(3)
                            .padding(.top, PlatonLayout.space2)

                        if kind == .otherCardio {
                            // "What was it?" FIRST, then Duration,
                            // then Calories (W-45/W-46): a `.prow`
                            // with a `.pinput.grow` field, maxlength
                            // 60 — not the bare shared text input.
                            growRow(label: "What was it?", placeholder: "e.g. Rowing, swimming, stair climber", text: $customText, maxLength: 60, focus: .whatWasIt)
                            activityRow(label: "Duration", text: $durationText, unit: "min", focus: .duration)
                            activityRow(label: "Calories", text: $caloriesText, unit: "Cal")
                        } else if kind == .bike {
                            activityRow(label: "Duration", text: $durationText, unit: "min", focus: .duration, placeholder: autoText(autoDuration, decimals: 0), caption: autoDuration == nil ? nil : "calculated")
                            activityRow(label: "Calories", text: $caloriesText, unit: "Cal", placeholder: autoText(estimatedCalories, decimals: 0, prefix: "~"), caption: estimatedCalories == nil ? nil : "estimated")
                            distanceRow()
                            activityRow(label: "Average power", text: $wattsText, unit: "W")
                            activityRow(label: "Average speed", text: $speedText, unit: speedUnitLabel, placeholder: autoText(autoSpeed, decimals: 1), caption: autoSpeed == nil ? nil : "calculated")
                            activityRow(label: "Average heart rate", text: $hrText, unit: "bpm")
                            noteRow()
                        } else if kind == .treadmill {
                            activityRow(label: "Duration", text: $durationText, unit: "min", focus: .duration, placeholder: autoText(autoDuration, decimals: 0), caption: autoDuration == nil ? nil : "calculated")
                            activityRow(label: "Calories", text: $caloriesText, unit: "Cal", placeholder: autoText(estimatedCalories, decimals: 0, prefix: "~"), caption: estimatedCalories == nil ? nil : "estimated")
                            distanceRow()
                            activityRow(label: "Speed", text: $speedText, unit: speedUnitLabel, placeholder: autoText(autoSpeed, decimals: 1), caption: autoSpeed == nil ? nil : "calculated")
                            activityRow(label: "Incline", text: $inclineText, unit: "%")
                            activityRow(label: "Average heart rate", text: $hrText, unit: "bpm")
                            noteRow()
                        } else if kind == .soccer {
                            // Duration + Calories ONLY (syncActFields):
                            // no heart-rate row.
                            activityRow(label: "Duration", text: $durationText, unit: "min", focus: .duration)
                            intensityRow(options: [("Casual", 7.0), ("Competitive", 9.5)], selection: $soccerMETs)
                            activityRow(label: "Calories", text: $caloriesText, unit: "Cal", placeholder: autoText(estimatedCalories, decimals: 0, prefix: "~"), caption: estimatedCalories == nil ? nil : "estimated")
                        } else {
                            // Full / Accessory: Duration, Calories,
                            // then the kind extras below. (The name
                            // row lives above the explainer.)
                            activityRow(label: "Duration", text: $durationText, unit: "min", focus: .duration)
                            intensityRow(options: [("Standard", 3.5), ("Vigorous", 6.0)], selection: $liftingMETs)
                            activityRow(label: "Calories", text: $caloriesText, unit: "Cal", placeholder: autoText(estimatedCalories, decimals: 0, prefix: "~"), caption: estimatedCalories == nil ? nil : "estimated")
                            if kind == .accessory {
                                accessoryMusclesBlock
                            }
                            noteRow()
                        }
                        if let estimateCaption {
                            Text(estimateCaption)
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineSpacing(3)
                        }
                        // Patch 134 (F66): edit mode only — the
                        // delete affordance lives in the form, next
                        // to the fields it deletes. Patch 558
                        // (Apple-feel #3): immediate + Undo, no
                        // confirmation dialog. Styling mirrors the
                        // Progress edit form's "Delete this entry"
                        // button.
                        if editing != nil {
                            Button("Delete this activity") { deleteActivity() }
                                .platonFont(PlatonType.body, weight: .bold)
                                .foregroundStyle(PlatonColor.danger)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(PlatonColor.surface)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(PlatonLayout.margin)
                    // Patch 571 (#17): Return chains the
                    // name / "What was it?" field into
                    // Duration and on through the form.
                    .platonReturnAdvances()
                }
                // Patch 733: sticky footer below owns
                // the bottom; no shell margin in the
                // scroll content as well.
                .platonFooterOwnedBottomClearance()
                .safeAreaInset(edge: .bottom) {
                    // Sticky footer: padding-top 18,
                    // padding-bottom 2, sheet-bg; the button
                    // is the shared primary geometry. The ONE centered
                    // `.wk-act-err` (W-34) renders below the
                    // button, inside the footer.
                    VStack(spacing: 0) {
                        Button(saveButtonTitle) { save() }
                            .platonPrimary()
                            // Patch 557 (Apple-feel #2): this footer
                            // is a bottom safe-area inset, so the
                            // system now rides it above the
                            // keyboard (the tab subtree no longer
                            // ignores the keyboard safe area). The
                            // CTA stays visible and tappable while
                            // typing — no hidden in-flow copy, no
                            // floating duplicate. Only a negative
                            // value disables it, keyboard or not.
                            .disabled(hasNegativeValue)
                        if let error = displayedError {
                            Text(error)
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.danger)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, PlatonLayout.space10)
                        }
                    }
                    .padding(.top, PlatonLayout.space15)
                    .padding(.horizontal, PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.space2)
                    // Patch 600: the footer pads ITSELF
                    // clear of the floating tab bar;
                    // before the background so sheetBg
                    // paints the strip. Keyboard up, the
                    // reserve is 0 and the footer rides
                    // the keyboard as before.
                    .platonPushedFooterClearance()
                    .background(PlatonColor.sheetBg)
                }
                // Patch 734: state interactive dismissal on
                // this page's own scroll view (name/duration/
                // note fields) instead of relying on the app
                // root's statement reaching the pushed page.
                // Field-to-field Return chaining (571) and
                // the footer CTA are untouched.
                .scrollDismissesKeyboard(.interactively)
                .platonSheetTopChrome(title: editing == nil ? "Add activity" : "Edit activity")
                // Patch 602: no Done pill — the footer CTA
                // rides the keyboard; swipe down or tap it.
    }

    /// `.prow` (W-46): surface fill, r18, 14/16 padding,
    /// 12pt top margin, 600/16 label + the `.pinput` field
    /// (shared `PlatonPInput`, 84pt) + an optional `.punit`
    /// pill (shared `PlatonUnitPill`). The 12pt margin is the
    /// parent stack's spacing — no extra top padding here.
    private func activityRow(label: String, text: Binding<String>, unit: String? = nil, focus: ActivityFocus? = nil, placeholder: String = "", caption: String? = nil) -> some View {
        VStack(alignment: .trailing, spacing: PlatonLayout.space2) {
        HStack {
            Text(label)
                .platonFont(PlatonType.body, weight: .semibold)
            Spacer()
            // Patch 398: portion-box rule (318.4/349) — amount
            // and unit both 84pt, same height, together all
            // the way right, 11.5pt gap. The unit pill was
            // content-sized, so min/Cal/mi/mph/%/bpm boxes all
            // differed and the amount boxes' left edges ragged
            // down the form (Michael, Dec 21 screenshot).
            HStack(spacing: 11.5) {
                if let focus {
                    PlatonPInput(placeholder: placeholder, text: text, accessibilityName: label)
                        .focused($focusedField, equals: focus)
                } else {
                    PlatonPInput(placeholder: placeholder, text: text, accessibilityName: label)
                }
                if let unit {
                    PlatonUnitPill(text: unit, minWidth: 84)
                }
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        if let caption {
            Text(caption)
                .platonFont(PlatonType.caption, weight: .semibold)
                .foregroundStyle(PlatonColor.volt)
                .padding(.trailing, PlatonLayout.space4)
        }
        }
    }

    /// Patch 578: one intensity tap prices Soccer / lifting
    /// calories; tapping the selected option again clears it
    /// (no tap = no estimate).
    private func intensityRow(options: [(String, Double)], selection: Binding<Double?>) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            Text("Intensity (for estimated calories)")
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.gap), count: 2), spacing: PlatonLayout.gap) {
                ForEach(options, id: \.0) { option in
                    WkKindCell(title: option.0, isSelected: selection.wrappedValue == option.1) {
                        selection.wrappedValue = selection.wrappedValue == option.1 ? nil : option.1
                    }
                }
            }
        }
    }

    /// `.prow` with a `.pinput.grow` field: full-width,
    /// left-aligned, 10/12 padding, link 700/16 — the shared
    /// `PlatonPInput` is the centred 84pt form and does not
    /// fit, so the grow form is built inline here. `maxLength`
    /// 0 means no cap; the reference caps name fields at 60.
    private func growRow(label: String, placeholder: String, text: Binding<String>, maxLength: Int = 0, focus: ActivityFocus? = nil, isLastField: Bool = false) -> some View {
        HStack {
            Text(label)
                .platonFont(PlatonType.body, weight: .semibold)
            Spacer()
            Group {
                if let focus {
                    TextField("", text: text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
                        .accessibilityLabel(label)
                        .focused($focusedField, equals: focus)
                } else {
                    TextField("", text: text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
                        .accessibilityLabel(label)
                }
            }
                .platonFont(PlatonType.body, weight: .bold)
                .foregroundStyle(PlatonColor.accent)
                .multilineTextAlignment(.leading)
                // Patch 571 (#17): Next into the next
                // field; the note is the form's last
                // field and keeps Done.
                .submitLabel(isLastField ? .done : .next)
                .padding(.vertical, PlatonLayout.space10)
                .padding(.horizontal, PlatonLayout.margin)
                .frame(maxWidth: .infinity)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                .onChange(of: text.wrappedValue) { _, newValue in
                    // Typing hides the save-time error (reference
                    // hides its error element on input).
                    activeError = nil
                    guard maxLength > 0, newValue.count > maxLength else { return }
                    text.wrappedValue = String(newValue.prefix(maxLength))
                }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    /// `.prow` Note row (Bike / Treadmill / Full / Accessory):
    /// the current kind's note field, `.pinput.grow` with the
    /// "Optional note" placeholder.
    private func noteRow() -> some View {
        growRow(label: "Note", placeholder: "Optional note", text: activeNote, isLastField: true)
    }

    /// `ACC_MUSCLES` (reference L35058), in reference order.
    /// A static copy (Patch 134) lets the edit-mode init parse
    /// a stored "Target muscles:" suffix before `self` exists.
    private static let accessoryMuscleNames = ["Chest", "Back", "Shoulders", "Biceps", "Triceps", "Forearms", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Core"]
    private var accMuscles: [String] { Self.accessoryMuscleNames }

    /// Accessory target muscles (optional): `.wk-muscles` wrap
    /// (gap 8, margin-top 10) of `.wk-type` toggle chips, with
    /// the `.pg-l` "Target muscles (optional)" label. Chips
    /// wrap via the shared `BadgeFlow` layout; selection
    /// persists across kind switches.
    private var accessoryMusclesBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PlatonLayout.space4) {
                Text("Target muscles")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                Text("(optional)")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            BadgeFlow(spacing: PlatonLayout.gapRow, rowSpacing: PlatonLayout.gapRow) {
                ForEach(accMuscles, id: \.self) { muscle in
                    WkKindCell(title: muscle, isSelected: selectedMuscles.contains(muscle)) {
                        if selectedMuscles.contains(muscle) {
                            selectedMuscles.remove(muscle)
                        } else {
                            selectedMuscles.insert(muscle)
                        }
                    }
                }
            }
            .padding(.top, PlatonLayout.space10)
        }
    }

    /// `.prow` distance row (W-37): the unit label is a
    /// settings-driven STATIC (from `unitsDistance`), not a
    /// menu — unit labels in the reference are statics from
    /// `PREFS.distance`, changed in Settings, never in-sheet.
    private func distanceRow() -> some View {
        VStack(alignment: .trailing, spacing: PlatonLayout.space2) {
        HStack {
            Text("Distance")
                .platonFont(PlatonType.body, weight: .semibold)
            Spacer()
            // Patch 398: same uniform boxes as activityRow.
            HStack(spacing: 11.5) {
                PlatonPInput(placeholder: autoText(autoDistance, decimals: 2), text: $distanceText, accessibilityName: "Distance")
                PlatonUnitPill(text: distanceUnitLabel, minWidth: 84)
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        if autoDistance != nil {
            Text("calculated")
                .platonFont(PlatonType.caption, weight: .semibold)
                .foregroundStyle(PlatonColor.volt)
                .padding(.trailing, PlatonLayout.space4)
        }
        }
    }

    /// Patch 558 (Apple-feel #3): deletes the edited
    /// activity immediately — no confirmation — dismisses
    /// the editor, and offers Undo on the shared pill for
    /// five seconds (the pill hosts at the tab root and
    /// floats over the Workout tab as this pushed editor
    /// pops). The snapshot is every
    /// stored field of the log as saved — unsaved form edits
    /// are not part of it — captured BEFORE the delete; Undo
    /// re-inserts those exact values, Peloton provenance
    /// included. A failed save stays in the editor (Patch
    /// 295) and no pill is offered.
    private func deleteActivity() {
        guard let log = editing else { return }
        let context = modelContext
        let label = log.displayLabel
        let date = log.date
        let kind = log.kind
        let customText = log.customText
        let durationMinutes = log.durationMinutes
        let calories = log.calories
        let distance = log.distance
        let distanceUnit = log.distanceUnit
        let avgWatts = log.avgWatts
        let avgSpeed = log.avgSpeed
        let incline = log.incline
        let avgHR = log.avgHR
        let note = log.note
        let source = log.source
        let pelotonWorkoutId = log.pelotonWorkoutId
        let maxWatts = log.maxWatts
        let avgCadence = log.avgCadence
        let maxCadence = log.maxCadence
        let maxHR = log.maxHR
        let avgResistance = log.avgResistance
        let resistance = log.resistance
        let maxResistance = log.maxResistance
        let totalWorkKJ = log.totalWorkKJ
        modelContext.delete(log)
        guard modelContext.platonSaveChecked() else { return }
        dismiss()
        PlatonUndoCenter.shared.show(message: "Deleted \(label)") {
            context.insert(ActivityLog(
                date: date, kind: kind, customText: customText,
                durationMinutes: durationMinutes, calories: calories,
                distance: distance, distanceUnit: distanceUnit,
                avgWatts: avgWatts, avgSpeed: avgSpeed,
                incline: incline, avgHR: avgHR, note: note,
                source: source, pelotonWorkoutId: pelotonWorkoutId,
                maxWatts: maxWatts, avgCadence: avgCadence,
                maxCadence: maxCadence, maxHR: maxHR,
                avgResistance: avgResistance,
                resistance: resistance,
                maxResistance: maxResistance,
                totalWorkKJ: totalWorkKJ
            ))
            return context.platonSaveChecked()
        }
    }

    private func save() {
        // Reference save order (L35136+): negatives first (the
        // button is disabled then too — the guard keeps Save
        // honest), then duration, then the name checks. A
        // duration failure focuses Duration with NO message
        // (W-34/W-35); the name failures show their one error
        // and focus their field. Duration is REQUIRED: the old
        // calories/distance-only save path is gone.
        if hasNegativeValue {
            activeError = "Negative numbers can't be logged — remove the minus sign to continue."
            return
        }
        // Patch 146 (F-32): invalid numeric text ("12a")
        // surfaces an error naming the field instead of
        // silently dropping to nil in the guards below.
        if let invalid = firstInvalidNumericField() {
            activeError = "\"\(invalid.text)\" isn't a number — enter a number for \(invalid.label)."
            if invalid.label == "Duration" {
                focusedField = .duration
            }
            return
        }
        // Patch 578: a calculated duration (distance + speed)
        // satisfies the requirement exactly like a typed one.
        guard let duration = effectiveDuration, duration > 0 else {
            focusedField = .duration
            return
        }
        if kind == .fullWorkout || kind == .accessory {
            if activeWorkoutName.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                activeError = "Give the workout a name"
                focusedField = .workoutName
                return
            }
        }
        if kind == .otherCardio,
           customText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeError = "Tell us what the activity was"
            focusedField = .whatWasIt
            return
        }
        activeError = nil
        let trimmedCustomText = customText.trimmingCharacters(in: .whitespacesAndNewlines)
        // The Full / Accessory workout name rides in `customText`
        // (the model has no separate name field); Other cardio's
        // "What was it?" text uses the same slot. Other kinds
        // store no custom text.
        let storedCustomText: String? = {
            switch kind {
            case .otherCardio:
                return trimmedCustomText.isEmpty ? nil : trimmedCustomText
            case .fullWorkout:
                return fullWorkoutName.trimmingCharacters(in: .whitespacesAndNewlines)
            case .accessory:
                return accessoryWorkoutName.trimmingCharacters(in: .whitespacesAndNewlines)
            default:
                return nil
            }
        }()
        let trimmedNote = activeNote.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Accessory muscles: the model has no dedicated field,
        // so the selection is encoded as a "Target muscles: ..."
        // line on the note (it surfaces on the day row through
        // the note line) until a dedicated field lands. The
        // user's own note text is never altered beyond the join.
        var noteParts: [String] = []
        if !trimmedNote.isEmpty { noteParts.append(trimmedNote) }
        if kind == .accessory, !selectedMuscles.isEmpty {
            let ordered = accMuscles.filter { selectedMuscles.contains($0) }
            noteParts.append("Target muscles: \(ordered.joined(separator: ", "))")
        }
        let storedNote = noteParts.isEmpty ? nil : noteParts.joined(separator: " — ")
        // Kind-scoped values (W-36): the save reads ONLY the
        // current kind's inputs (the reference save reads the
        // current kind's inputs only); hidden values persist in
        // state but are never stored for another kind.
        let isBike = kind == .bike
        let isTreadmill = kind == .treadmill
        // Patch 134 (F66): edit mode mutates the existing log
        // in place, with the same kind-scoped reads as the
        // insert path below. Kinds with a note field write the
        // composed note; Soccer / Other cardio have no note
        // field, so the stored note (e.g. an imported Oura
        // summary) survives untouched. Patch 146: everything
        // the form never shows is untouched — that now
        // includes the stored Peloton averages (F120, below)
        // and, for an unchanged distance, the stored unit
        // (F92). Date, source, Peloton maxima / resistance /
        // total work, and cadence are never written here.
        if let log = editing {
            log.kind = kind
            // Patch 206 (F172): kinds that hide the custom-text
            // field (bike / treadmill / soccer) preserve the
            // stored text — a Peloton ride title seeded into
            // `customText` was wiped by any edit. Kinds that
            // show a name field write it, clearing included.
            if kind == .otherCardio || kind == .fullWorkout || kind == .accessory {
                log.customText = storedCustomText
            }
            log.durationMinutes = duration
            log.calories = effectiveCalories
            // Patch 146 (F92): the typed distance is compared
            // against the value captured in `init`. Only a
            // distance the user actually changed takes the
            // current profile unit shown beside the field;
            // an untouched distance keeps its stored unit
            // verbatim — no conversion is performed. (A
            // changed-then-cleared distance stores nil, and
            // the unit is left alone: there is no distance
            // left for it to label.)
            let typedDistance = effectiveDistance
            let distanceChanged = typedDistance != originalDistance
            log.distance = (isBike || isTreadmill) ? effectiveDistance : nil
            if distanceChanged {
                if log.distance != nil {
                    log.distanceUnit = distanceUnitLabel
                }
            } else {
                log.distanceUnit = originalDistanceUnit
            }
            // Patch 146 (F120): a field the form hides for
            // the current kind keeps its stored value. Before
            // this, saving an `.otherCardio` Peloton log
            // wrote kind-scoped nils for watts / speed / HR
            // while maxima / resistance / total work
            // survived — a no-change edit wiped the stored
            // averages. A field the form DOES show still
            // writes `optNum`, so clearing a visible field
            // still clears its stored value. Incline follows
            // the same hidden-field rule (treadmill only).
            if isBike { log.avgWatts = optNum(wattsText) }
            if isBike || isTreadmill { log.avgSpeed = effectiveSpeed }
            if isTreadmill { log.incline = optNum(inclineText) }
            if isBike || isTreadmill { log.avgHR = optNum(hrText) }
            if kind == .bike || kind == .treadmill || kind == .fullWorkout || kind == .accessory {
                log.note = storedNote
            }
            // Patch 295: a failed save keeps the form and
            // everything typed in it.
            guard modelContext.platonSaveChecked() else { return }
            dismiss()
            return
        }
        let log = ActivityLog(
            date: date, kind: kind,
            customText: storedCustomText,
            durationMinutes: duration,
            calories: effectiveCalories,
            distance: (isBike || isTreadmill) ? effectiveDistance : nil,
            distanceUnit: distanceUnitLabel,
            avgWatts: isBike ? optNum(wattsText) : nil,
            avgSpeed: (isBike || isTreadmill) ? effectiveSpeed : nil,
            incline: isTreadmill ? optNum(inclineText) : nil,
            avgHR: (isBike || isTreadmill) ? optNum(hrText) : nil,
            note: storedNote
        )
        modelContext.insert(log)
        guard modelContext.platonSaveChecked() else { return }
        dismiss()
    }
}

// MARK: - In-progress workout snapshot (Patch 183)

/// A saved in-progress live workout, persisted as a JSON string
/// in UserDefaults (the `platon.inProgressWorkout.v1` AppStorage
/// key) so backing out of a workout never loses entered sets.
/// Same storage idea as `WorkoutSession.exercisesData`
/// (`JSONStore` + Codable value types): no new SwiftData model,
/// no schema migration. One slot: the latest in-progress workout
/// wins. A snapshot is written only when the live exercises
/// differ from a fresh open's baseline (see
/// `LiveWorkoutView.persistInProgressState`).
/// A running timed-hold stopwatch (Patch 185): one count-up
/// run at a time, identified by the set's id so a stale run
/// (the set was deleted or swapped) can never write into a
/// different set. Transient by design — never persisted and
/// never snapshotted (Patch 183 carries the sets verbatim, so
/// a STORED time resumes; a RUNNING timer does not, same
/// class as the rest countdown).
private struct HoldTimerRun: Equatable {
    var exerciseIndex: Int
    var setIndex: Int
    var setId: UUID
    var start: Date
}

struct InProgressWorkoutSnapshot: Codable, Equatable {
    var workoutName: String
    var date: Date
    var startTime: Date
    /// The picked rest duration, so a resume keeps it (the
    /// running countdown itself is transient and never resumes).
    var restSeconds: Int = 90
    var exercises: [LoggedExercise]
    /// Patch 206 (F149): when the snapshot was taken while
    /// editing a recorded workout in Review, the reviewed
    /// session's date. Nil for a fresh workout. Optional
    /// with a nil default, so snapshots written before
    /// this field existed still decode.
    var reviewedSessionDate: Date? = nil
    /// Patch 522: the reviewed session's stable identity
    /// (`WorkoutSession.sessionUUID`). Date + name stopped
    /// being an identity once two same-name sessions can
    /// exist on one day: a Review snapshot of the morning
    /// "Push" matched the evening "Push" too, so it could
    /// seed — and on Finish overwrite — the wrong one.
    /// Nil for a fresh workout, and nil in a snapshot
    /// written before this patch (lenient decode below);
    /// a nil identity falls back to date + name only
    /// where that is unambiguous (see
    /// `isAmbiguousLegacyReview`).
    var reviewedSessionID: UUID? = nil
    var isAccessory: Bool = false
    /// Patch 438: exercise order/links as seeded, and the
    /// edited signature the user already answered
    /// today-only/future for. Optional: old snapshots decode
    /// nil and fall back to the program baseline.
    var structureBaselineSignature: String? = nil
    var saveScopeAnsweredSignature: String? = nil
    /// Patch 653: seeded set counts ("id:count|..."), the
    /// baseline live set edits are measured against.
    /// Optional: old snapshots decode nil and fall back to
    /// the resumed live counts (no false ask).
    var setBaselineSignature: String? = nil
}

extension InProgressWorkoutSnapshot {
    // Patch 331: lenient decode — synthesized Decodable ignores
    // defaults, so a snapshot written before restSeconds/
    // isAccessory existed failed to decode and resume vanished.
    // In an extension so the memberwise initializer survives.
    enum CodingKeys: String, CodingKey {
        case workoutName, date, startTime, restSeconds, exercises, reviewedSessionDate, reviewedSessionID, isAccessory, structureBaselineSignature, saveScopeAnsweredSignature, setBaselineSignature
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workoutName = try c.decodeIfPresent(String.self, forKey: .workoutName) ?? ""
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        startTime = try c.decodeIfPresent(Date.self, forKey: .startTime) ?? date
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 90
        exercises = try c.decodeIfPresent([LoggedExercise].self, forKey: .exercises) ?? []
        reviewedSessionDate = try c.decodeIfPresent(Date.self, forKey: .reviewedSessionDate)
        reviewedSessionID = try c.decodeIfPresent(UUID.self, forKey: .reviewedSessionID)
        isAccessory = try c.decodeIfPresent(Bool.self, forKey: .isAccessory) ?? false
        structureBaselineSignature = try c.decodeIfPresent(String.self, forKey: .structureBaselineSignature)
        saveScopeAnsweredSignature = try c.decodeIfPresent(String.self, forKey: .saveScopeAnsweredSignature)
        setBaselineSignature = try c.decodeIfPresent(String.self, forKey: .setBaselineSignature)
    }
}

extension InProgressWorkoutSnapshot {
    /// Patch 512: one identity rule for the single
    /// snapshot slot — day + name + main/accessory +
    /// fresh-vs-Review (and which session is reviewed).
    /// Matching on day + name alone let a main "Push"
    /// and an accessory "Push" replace each other, and
    /// let reviewing Monday overwrite or clear Tuesday's
    /// in-progress workout.
    /// Patch 522: two same-name main sessions on one day
    /// are two real workouts (Michael, Dec 25), so a
    /// Review identity is the session's stable
    /// `sessionUUID` when both sides carry one — the
    /// morning Push's snapshot no longer matches the
    /// evening Push's Review. A side without an identity
    /// (a pre-522 snapshot, or a session not yet
    /// assigned one) falls back to the Patch 512
    /// reviewed-day rule; callers with the session list
    /// additionally refuse the ambiguous legacy case
    /// (`isAmbiguousLegacyReview`). Fresh snapshots carry
    /// no reviewed identity and match a fresh start of
    /// the same day + name + kind, as before: an
    /// unfinished workout resumes, it does not fork.
    func matches(workoutName: String, date: Date,
                 isAccessory: Bool, reviewedSessionDate: Date?,
                 reviewedSessionID: UUID? = nil) -> Bool {
        guard self.workoutName == workoutName,
              self.date.isSameDay(as: date),
              self.isAccessory == isAccessory else { return false }
        switch (self.reviewedSessionDate, reviewedSessionDate) {
        case (nil, nil):
            return self.reviewedSessionID == nil && reviewedSessionID == nil
        case let (stored?, reviewed?):
            guard stored.isSameDay(as: reviewed) else { return false }
            if let storedID = self.reviewedSessionID,
               let reviewedID = reviewedSessionID {
                return storedID == reviewedID
            }
            return true
        default:
            return false
        }
    }

    /// Patch 522: a pre-522 Review snapshot (no
    /// `reviewedSessionID`) whose day + name fits more
    /// than one recorded session cannot be told apart
    /// from its same-name twin. Seeding, overwriting, or
    /// clearing it from either twin's Review could put
    /// one session's edits into the other, so those
    /// paths treat it as a different workout's snapshot.
    /// With zero or one candidate the Patch 512 rule is
    /// exact and this is false.
    func isAmbiguousLegacyReview(in sessions: [WorkoutSession]) -> Bool {
        guard reviewedSessionID == nil,
              let reviewedDate = reviewedSessionDate else { return false }
        let candidates = sessions.filter {
            $0.date.isSameDay(as: reviewedDate)
                && $0.workoutName == workoutName
                && $0.isAccessoryWorkout != true
                && !$0.exercises.isEmpty
        }
        return candidates.count > 1
    }

    /// Patch 522: the recorded session this Review
    /// snapshot belongs to, or nil when it cannot be
    /// known safely. Identity first; a snapshot identity
    /// that no stored session carries (a restore minted
    /// fresh identities, or the assignment never saved)
    /// and a pre-522 snapshot with no identity both fall
    /// back to day + name — but only when exactly one
    /// non-empty candidate fits. Two same-name twins and
    /// no identity match resolve to nil, and the caller
    /// resumes the snapshot as a fresh workout instead:
    /// its edits survive, and Finish inserts a new
    /// session rather than overwriting either twin.
    /// When the single candidate has no identity yet and
    /// the snapshot carries one, the candidate adopts
    /// the snapshot's identity (the caller saves), so
    /// the live view's identity checks line up.
    func resolveReviewedSession(in sessions: [WorkoutSession]) -> WorkoutSession? {
        guard let reviewedDate = reviewedSessionDate else { return nil }
        if let reviewedSessionID,
           let identified = sessions.first(where: { $0.sessionUUID == reviewedSessionID }) {
            return identified
        }
        let candidates = sessions.filter {
            $0.date.isSameDay(as: reviewedDate)
                && $0.workoutName == workoutName
                && $0.isAccessoryWorkout != true
                && !$0.exercises.isEmpty
        }
        guard candidates.count == 1, let only = candidates.first else { return nil }
        if only.sessionUUID == nil, let reviewedSessionID {
            only.sessionUUID = reviewedSessionID
        }
        return only
    }
}

/// Decode a snapshot JSON string ("" = none, or corrupt = none).
/// Patch 354: internal — MainTabView's return bar decodes the
/// snapshot itself so it can present the live workout straight
/// from the root, without routing through the Workout tab.
func decodeInProgressSnapshot(from json: String) -> InProgressWorkoutSnapshot? {
    guard !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
    return JSONStore.decode(InProgressWorkoutSnapshot.self, from: data)
}

/// Encode a snapshot to its JSON string ("" when encoding fails,
/// which decodes back to none — never a half-written snapshot).
private func encodeInProgressSnapshot(_ snapshot: InProgressWorkoutSnapshot) -> String {
    String(decoding: JSONStore.encode(snapshot), as: UTF8.self)
}

// MARK: - Live workout

/// Patch 238: the ticking rest-countdown text, isolated in
/// its own named child view. The countdown used to live in
/// `LiveWorkoutView.restRemaining` @State, mutated once a
/// second by the countdown task — every tick invalidated
/// the WHOLE live view (every card, every set row, every
/// history lookup) just to change two digits. Now the
/// deadline is the only input and a `TimelineView` inside
/// this child re-derives the remainder each second, so a
/// tick re-renders this text and nothing else (the same
/// declarative tick the elapsed cluster and the timed-hold
/// cell already used). Formatting is `fmtRest`'s zero-padded
/// mm:ss, duplicated here because `fmtRest` is private to
/// `LiveWorkoutView`; the remainder is clamped at zero so a
/// late finish task can never render a negative time (the
/// bar still dismisses at 0:00 via the finish task).
private struct RestCountdownText: View {
    var deadline: Date

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1.0)) { context in
            let remaining = max(0, Int(ceil(deadline.timeIntervalSince(context.date))))
            Text(mmssPadded(remaining))
        }
    }
}

/// Patch 396: swipe-left-to-delete around one set row, on
/// the shared `SwipeRowHost` translate-content motion (the
/// Nutrition food-row form), so the swipe feels identical
/// everywhere. Owns the open state per row. The opaque
/// `surface` backing sits behind the row fill: a completed
/// row's volt wash is translucent, and without it the
/// Delete block would ghost through the row while swiping.
/// When deletion is unavailable (the exercise's last set)
/// the row renders plain, with no swipe at all.
private struct SwipeDeleteSetRow<Content: View>: View {
    var canDelete: Bool
    var deleteLabel: String
    var onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var isOpen = false

    var body: some View {
        if canDelete {
            // Patch 534: Delete stays the only swipe action
            // on a set row (no new right-side action — set
            // rows are index-identity); the standard
            // full-swipe-left threshold + haptic tick now
            // fires that same Delete.
            SwipeRowHost(
                actionsWidth: PlatonLayout.swipeActionWidth,
                // Patch 537 (mockup A): flat set rows — the
                // swipe host no longer paints a surface slab
                // behind the row; the card shows through and
                // only a completed set carries its green wash.
                cornerRadius: PlatonLayout.radiusM,
                isOpen: $isOpen,
                onFullSwipeTrailing: {
                    isOpen = false
                    onDelete()
                }
            ) {
                content()
                    .background(Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    // Patch 572: swipe-delete mirrored as a
                    // VoiceOver custom action.
                    .accessibilityActions {
                        Button(deleteLabel, role: .destructive) { onDelete() }
                    }
            } actions: {
                PlatonSwipeDeleteButton(width: PlatonLayout.swipeActionWidth) {
                    isOpen = false
                    onDelete()
                }
                .disabled(!isOpen)
                .accessibilityLabel(deleteLabel)
            }
        } else {
            content()
        }
    }
}

/// Patch 265: the live progress row (`.live-prog`, W-29) as
/// a named, `Equatable` child with value-only inputs — the
/// elapsed cluster, the exercise progress bar, and the
/// done/total count. It used to be computed views on
/// `LiveWorkoutView`, rebuilt on every keystroke even when
/// neither the counts nor the start time changed; with
/// `.equatable()` at the call site SwiftUI skips its body
/// until an input actually changes. Pure display, no
/// callbacks, so skipping can never serve a stale action.
/// The tick stays a `TimelineView` inside the child (Patch
/// 178), so each second still re-renders only the digits.
private struct LiveProgressHeader: View, Equatable {
    var completedExercises: Int
    var totalExercises: Int
    /// Live mode: the elapsed timer counts up from here.
    /// Nil in Review mode.
    var startTime: Date?
    /// Review mode: the stored duration in whole minutes;
    /// nil (no stored duration) shows no timer cluster.
    var reviewDurationMinutes: Int?

    var body: some View {
        // `.live-prog` (W-29): a ROW — the live elapsed timer
        // (stopwatch + "11m 24s" in accent, divider) + the bar
        // flex-1 (height 9, link fill) + the count muted
        // 16/600 tabular as "done/total" exercises (Patch
        // 184: the count is exercises, not sets; no word
        // "exercises"), gap 12. Patch 370: no top padding of
        // its own — the parent stack's uniform `gap` separates
        // it. The old
        // "Started …" line is gone: the timer row carries
        // the elapsed display instead (Patch 178). In Review
        // mode the timer shows the stored duration in whole
        // minutes; with no stored duration it shows nothing.
        VStack(alignment: .leading, spacing: PlatonLayout.space6) {
            HStack(spacing: PlatonLayout.gap) {
                elapsedTimerCluster
                // Real progress: completed exercises / total
                // exercises (Patch 184 — not sets). Guarded
                // against a zero total (an empty workout has
                // no bar, only the count).
                if totalExercises > 0 {
                    PlatonBar(value: Double(completedExercises), topOfRange: Double(totalExercises), fillColor: PlatonColor.accent, height: 9)
                        .accessibilityLabel("\(completedExercises) of \(totalExercises) exercises complete")
                }
                Text("\(completedExercises)/\(totalExercises)")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
            }
        }
    }

    /// Live elapsed timer cluster (Patch 178): stopwatch
    /// icon + ticking "Nm SSs" + divider, in accent. The
    /// tick is a `TimelineView` periodic schedule —
    /// declarative and self-cancelling, no task lifecycle
    /// to manage (the rest countdown's task loop is a
    /// separate, deadline-driven mechanism and is
    /// untouched).
    @ViewBuilder
    private var elapsedTimerCluster: some View {
        if let startTime {
            HStack(spacing: PlatonLayout.gap) {
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "stopwatch")
                        .platonFont(PlatonType.body, weight: .semibold)
                    TimelineView(.periodic(from: Date(), by: 1.0)) { context in
                        Text(elapsedText(since: startTime, now: context.date))
                            .platonFont(PlatonType.body, weight: .semibold)
                            .monospacedDigit()
                    }
                }
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(width: 1, height: 20)
            }
            .foregroundStyle(PlatonColor.accent)
        } else if let mins = reviewDurationMinutes {
            HStack(spacing: PlatonLayout.gap) {
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "stopwatch")
                        .platonFont(PlatonType.body, weight: .semibold)
                    Text("\(mins)m")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .monospacedDigit()
                }
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(width: 1, height: 20)
            }
            .foregroundStyle(PlatonColor.accent)
        }
    }

    /// "11m 24s" elapsed format (Patch 178): whole minutes
    /// + zero-padded seconds, never negative.
    private func elapsedText(since start: Date, now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        return "\(total / 60)m \(String(format: "%02d", total % 60))s"
    }
}

/// Patch 238: per-exercise history results for one live
/// workout (`previousSets` + `mostRecentNote`), cached in a
/// reference-type box held in @State. A plain @State
/// dictionary cannot be written from inside `body` (the
/// lookups run during rendering — "modifying state during
/// view update"); mutating this box's fields publishes
/// nothing and invalidates nothing, and the results are
/// deterministic for a given history fingerprint, so
/// rendering stays pure in effect. The fingerprint (see
/// `historyFingerprint`) covers everything the results
/// depend on; any change clears the box wholesale.
private /// Patch 261: last decoded in-progress snapshot + the exact
/// JSON it came from (see WorkoutView.inProgressSnapshot).
final class InProgressSnapshotCache {
    var json: String?
    var snapshot: InProgressWorkoutSnapshot?
}

/// Patch 512: last schedule PR counts + the history
/// signature they were computed from.
final class WeekPRCountsCache {
    var signature: Int?
    var counts: [PersistentIdentifier: Int] = [:]
}

final class LiveHistoryCache {
    struct Entry {
        var previous: [LoggedSet]
        var note: (date: Date, note: String)?
        /// Patch 246: feedback stored on the same session
        /// the previous sets came from.
        var feedback: ExerciseFeedback? = nil
        /// Patch 383, generalised in Patch 386: best reps
        /// of the non-deload baseline session the ramp or
        /// deload percentage scales (nil outside scaled
        /// weeks or when no session qualifies).
        var scaledBaselineBestReps: Int? = nil
        /// Patch 676: load the baseline usual was
        /// demonstrated at, and the load the target is
        /// expressed at (top working load of the most
        /// recent non-deload session), so a weight
        /// change adjusts the rep target.
        var scaledBaselineWeight: Double? = nil
        var scaledBaselineReferenceWeight: Double? = nil
        /// Patch 500: date of the session `previous` came
        /// from, so a scaled target can tell whether the
        /// demonstrated performance sits in the same
        /// mesocycle week (cap) or an earlier week of this
        /// cycle (re-anchor a midpoint guess).
        var previousDate: Date? = nil
        /// Patch 649: every demonstrated session of this
        /// exercise inside the current cycle (best
        /// completed working/drop reps + that week's
        /// ramp % + same-week flag), so the ramp rule
        /// reads the best earlier week, not only the
        /// latest session — a Thursday repeat can no
        /// longer hide Monday's beaten target, and a new
        /// exercise with no pre-cycle baseline anchors
        /// to what was actually demonstrated.
        var demonstratedSessions: [MesocycleDemonstratedSession] = []
        /// Patch 512: completed sets of the non-deload
        /// baseline session the scaled reps came from, so
        /// the deload WEIGHT ghost scales the usual
        /// (pre-deload) load like the reps do, instead of
        /// scaling Monday's already-scaled deload weight
        /// again on Thursday (100 -> 80 -> 64).
        var scaledBaselineSets: [LoggedSet]? = nil
    }

    var fingerprint: Int?
    var entries: [String: Entry] = [:]
    /// Patch 521: the PR bar for every lift (earlier days
    /// only), built in one history pass per fingerprint —
    /// the live trophy is judged against all prior history,
    /// not just the previous session.
    var prBaselines: [String: PRBaseline] = [:]
    var prBaselinesComputed = false
}

/// Patch 512: exercise-library entry by id, resolved
/// through `ExerciseLibrary.entry(forId:)` — the by-id
/// index that still holds Patch 510's removed (unpictured)
/// exercises and resolves Patch 498/510 merged ids to
/// their canonical entry. The old cache was built from
/// `loadAll()` (listed only), so a removed exercise
/// already in a program lost its live target, overload
/// arrow and Form guide, and a merged id never resolved.
/// `entry(forId:)` is itself an O(1) cached-index lookup,
/// so no second cache is kept here. Pickers/search stay
/// listed-only via `loadAll()` — removed exercises are
/// grandfathered where they already sit, never re-offered.
private enum LiveExerciseLookup {
    static func entry(forId id: String) -> ExerciseEntry? {
        ExerciseLibrary.entry(forId: id)
    }
}

/// Patch 283 (QA W13): timed-hold check for a logged
/// exercise. The library entry decides when it exists (a
/// custom exercise marked Timed is a hold whatever its name
/// says); the name rule alone covers a logged exercise whose
/// entry is gone.
private func isTimedHoldExercise(_ exercise: LoggedExercise) -> Bool {
    if let entry = LiveExerciseLookup.entry(forId: exercise.exerciseId) {
        return isTimedHold(entry: entry)
    }
    return isTimedHold(name: exercise.exerciseName)
}

struct LiveWorkoutView: View {
    var workoutName: String
    /// The day this session belongs to (the tapped schedule day).
    /// New sessions are saved with this date, not "now".
    var date: Date = Date()
    var existingSession: WorkoutSession?
    var profile: Profile?
    /// Template exercises from the program day (set counts only;
    /// weights start blank). Used only for a brand-new session.
    var templateExercises: [LoggedExercise] = []
    /// Patch 183: a saved in-progress snapshot to resume from
    /// (nil = fresh start / review). Seeding prefers it over
    /// the template when it matches this workout's day + name.
    var resumeSnapshot: InProgressWorkoutSnapshot? = nil
    var isAccessory: Bool = false
    /// Patch 505: the program weekday this workout's
    /// template came from, when the caller knows it. A
    /// day-only name override renames the workout for one
    /// date, so matching the program day by name alone
    /// failed and the save-scope ask never appeared —
    /// a superset created live silently never saved for
    /// future sessions. Nil keeps the name guard.
    var programWeekday: Int? = nil
    /// Patch 543: true when this date's assignment came
    /// from a this-week-only day swap (Patch 529
    /// replaces-template). There is no correct repeating
    /// day to write "Future sessions too" into — the
    /// swapped-in workout's origin weekday is not stored,
    /// and matching by this date's weekday would write
    /// the swapped order (minus day-only skips, possibly
    /// empty) over that weekday's template. The ask is
    /// suppressed; structural edits stay this workout.
    var suppressSaveScopeAsk: Bool = false

    /// Patch 355: a matching resume snapshot seeds exercises /
    /// start time / rest duration in `init`, so the FIRST
    /// frame is the full workout. Before, seeding ran in
    /// `onAppear`: the cover first rendered an empty workout
    /// (header + empty state), then the state write forced a
    /// second full render with every card — the visible
    /// "takes a bit" on Return to workout (Dec 20 video).
    /// Fresh and Review opens (no matching snapshot) keep
    /// the onAppear seed exactly as before.
    init(
        workoutName: String,
        date: Date = Date(),
        existingSession: WorkoutSession?,
        profile: Profile?,
        templateExercises: [LoggedExercise] = [],
        resumeSnapshot: InProgressWorkoutSnapshot? = nil,
        isAccessory: Bool = false,
        programWeekday: Int? = nil,
        suppressSaveScopeAsk: Bool = false
    ) {
        self.workoutName = workoutName
        self.date = date
        self.existingSession = existingSession
        self.profile = profile
        self.templateExercises = templateExercises
        self.resumeSnapshot = resumeSnapshot
        self.isAccessory = isAccessory
        self.programWeekday = programWeekday
        self.suppressSaveScopeAsk = suppressSaveScopeAsk
        if let snapshot = resumeSnapshot,
           snapshot.matches(workoutName: workoutName, date: date,
                            isAccessory: isAccessory,
                            reviewedSessionDate: existingSession?.date,
                            reviewedSessionID: existingSession?.sessionUUID) {
            _exercises = State(initialValue: snapshot.exercises)
            _startTime = State(initialValue: snapshot.startTime)
            _restSeconds = State(initialValue: snapshot.restSeconds)
            _didSeedExercises = State(initialValue: true)
            _structureBaselineSignature = State(initialValue: snapshot.structureBaselineSignature)
            _saveScopeAnsweredSignature = State(initialValue: snapshot.saveScopeAnsweredSignature)
            _setBaselineSignature = State(initialValue: snapshot.setBaselineSignature)
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Patch 238: flushes the coalesced snapshot persist
    /// when the app leaves the foreground (see
    /// `flushPersistInProgressState`).
    @Environment(\.scenePhase) private var scenePhase
    /// Patch 536: first-use tips for the two hidden
    /// live-workout gestures. Previous anchors on the
    /// first set's Previous cell (only while it can
    /// fill); swipe-delete anchors on the second set
    /// row, so the two never share a row and TipKit's
    /// one-popover-at-a-time rule queues them.
    @State private var tapPreviousTip = TapPreviousTip()
    @State private var swipeSetDeleteTip = SwipeSetDeleteTip()
    /// Patch 553: first-use tip for exercise reorder,
    /// anchored to the first exercise card; retired on
    /// the first hold-and-drag lift.
    @State private var exerciseReorderTip = ExerciseReorderTip()
    /// Patch 553: simple hold-and-drag — hold an exercise
    /// header, drag the same card (a superset card moves
    /// as one unit), let go and it commits this workout's
    /// order. No mode, no Done, no menu page. True only
    /// while a card is lifted (scroll freeze).
    @State private var liveReorderDragging = false
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    /// Patch 684 (Patch 674 flag): the readiness −1 set
    /// suggestion's applied day, same store the Workout
    /// tab writes — an exercise added by hand live seeds
    /// with the same cuts a program day seeds with.
    @AppStorage("platon.fatigue.readinessAppliedDay") private var readinessAppliedDay = ""
    // Patch 265: active programs only — the live view reads
    // nothing else from the program store (see
    // `activeProgram`), so edits to inactive saved programs
    // no longer invalidate a running workout. Sort is
    // unchanged, so `programs.first` is the same program
    // `first { $0.isActive }` picked before.
    @Query(filter: #Predicate<TrainingProgram> { $0.isActive == true }, sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    @State private var exercises: [LoggedExercise] = []
    @State private var startTime = Date()
    /// Seed-once guard (Patch 93.4): `onAppear` fires again on
    /// return from pushed sub-pages (Add Exercise), so seeding
    /// on emptiness alone resurrected template exercises the
    /// user had removed and restarted the timer. Seeding runs
    /// once, on first appearance.
    @State private var didSeedExercises = false
    @State private var didFinish = false
    @State private var showAddExercise = false
    /// Patch 659 (729): reveal + ring the just-added
    /// exercise when the Add exercise page pops back.
    /// That page toggles add/remove, so the last add is
    /// staged and revealed on return only if its row is
    /// still in the workout.
    @StateObject private var newRowReveal = PlatonNewRowReveal()
    @State private var revealScrollProxy: ScrollViewProxy?
    @State private var showWrapUp = false
    @State private var showPhilosopher = false
    @State private var wrapUpData: WrapUpData?
    @State private var restSeconds = 90
    /// Patch 238: no longer ticked once a second (that
    /// invalidated the whole view per tick). It is now the
    /// "a rest is running" flag plus the remainder as of the
    /// last sync (start / adjust / restore); every reader
    /// except the countdown text only nil-checks it, and
    /// the text itself derives live from `restDeadline` in
    /// `RestCountdownText`. Do not read its numeric value
    /// as current — it is stale by design between syncs.
    @State private var restRemaining: Int?
    @State private var restGeneration = 0
    /// Patch 206 (F173): exercises removed via the picker (or
    /// the kebab dialog) this session, kept in memory so
    /// re-adding one restores its sets instead of blank rows.
    @State private var removedExerciseStash: [String: LoggedExercise] = [:]
    /// Deadline the rest countdown counts down to (UH-6): the
    /// displayed remainder is re-derived from it on re-appear,
    /// so the countdown survives pushes and backgrounding.
    @State private var restDeadline: Date?
    /// Patch 251.1: the card state last mirrored into the
    /// rest Live Activity, so `adjustRest` can move only the
    /// deadline and keep workout/exercise/thumbnail intact.
    @State private var lastRestActivityState: RestActivityAttributes.ContentState?
    /// Raw typed text per set field (keyed by set id + field:
    /// "…-w" / "…-r"), so blank set fields show the
    /// "lbs"/"reps" placeholders instead of a formatted 0
    /// (UM-24) without losing in-progress typing such as "2.".
    @State private var setFieldTexts: [String: String] = [:]
    @State private var notesHistoryExercise: LoggedExercise?
    @State private var swapExerciseIndex: Int?
    /// Index of the exercise being grouped by the superset
    /// picker sheet (W-22). Nil = sheet closed.
    @State private var supersetSource: SupersetSourceSelection?
    /// Patch 183: the saved in-progress snapshot (JSON string;
    /// "" = none), shared with MainTabView's return-to-workout bar.
    /// Written by `persistInProgressState` as the user edits.
    @AppStorage("platon.inProgressWorkout.v1") private var inProgressWorkoutJSON = ""
    @State private var showDeleteSetAlert = false
    @State private var pendingDeleteExerciseIndex: Int?
    @State private var pendingDeleteSetIndex: Int?
    /// Patch 382: superset round removal stages the whole
    /// group; confirming removes one round (one set from
    /// every member), mirroring "+ Add Set". Patch 396:
    /// the round is the swiped row's position, staged in
    /// `pendingDeleteGroupSetIndex` (nil = last round).
    @State private var pendingDeleteGroupIndices: [Int]?
    @State private var pendingDeleteGroupSetIndex: Int?
    @State private var showRemoveExerciseAlert = false
    @State private var removeExerciseIndex: Int?
    /// The session Finish just saved (the inserted session for a
    /// new workout, the reviewed session for a review), so the
    /// review/trend computation can exclude it by identity and
    /// never double-count it from a refreshed @Query.
    @State private var justFinishedSession: WorkoutSession?
    @State private var showEmptyFinishAlert = false
    @State private var confirmedEmptyFinish = false
    /// Patch 264: the Finish save threw — the workout stays
    /// open, the resume snapshot stays stored, and this dialog
    /// says so plainly instead of showing a wrap-up for a
    /// session that never saved.
    @State private var showFinishSaveFailedAlert = false
    /// Patch 438: save-scope ask (today only vs future
    /// sessions) when exercise order/membership/links were
    /// edited. Pending action: 0 = leave, 1 = finish.
    @State private var structureBaselineSignature: String?
    @State private var saveScopeAnsweredSignature: String?
    /// Patch 653: seeded set-count baseline (see snapshot).
    @State private var setBaselineSignature: String?
    @State private var showSaveScopeDialog = false
    @State private var pendingSaveScopeAction: Int?
    // W-32/W-35/W-36/W-38 overlay targets. Only one overlay is
    // open at a time; opening one clears the others (see
    // closeLiveOverlays, defined with the rest overlays below).
    @State private var setTypeExerciseIndex: Int?
    @State private var setTypeSetIndex: Int?
    @State private var effortExerciseIndex: Int?
    @State private var effortSetIndex: Int?
    /// Patch 277: previous-session ghost values for the set
    /// whose effort dialog is open. Ticking (rating effort)
    /// accepts them into any field still blank; until then
    /// they are display-only placeholders, never logged.
    @State private var effortGhostWeight: Double?
    @State private var effortGhostReps: Int?
    @State private var showRestPicker = false
    /// Patch 703: picker target + drafts. Drafts only
    /// become saved prefs on Save; Start now runs the
    /// draft once without saving.
    @State private var restPickerExerciseIndex: Int?
    @State private var restPickerGroupIndices: [Int]?
    @State private var restPickerSegment = 0 // 0 between, 1 after
    @State private var restDraftSingle = 90
    @State private var restDraftBetween = 10
    @State private var restDraftAfter = 90
    /// Timed-hold stopwatch + edit-time sheet (Patch 185).
    /// `holdTimerRun` is the single running count-up run, if
    /// any; the set itself is never mutated until Stop, so
    /// leaving the live view discards the run and the set
    /// keeps its stored value. The edit-time wheel selection
    /// is prefilled when the sheet opens (stored time, else
    /// the Previous set's time, else zero).
    @State private var holdTimerRun: HoldTimerRun?
    @State private var editTimeExerciseIndex: Int?
    @State private var editTimeSetIndex: Int?
    @State private var editTimeHours = 0
    @State private var editTimeMinutes = 0
    @State private var editTimeSeconds = 0
    @State private var detailEntry: ExerciseEntry?
    /// Patch 295: Form Guide for an exercise no longer in
    /// the library says so instead of a silent dead tap.
    @State private var showMissingFormGuide = false
    /// Per-exercise / per-superset-group collapse (W-31/W-43):
    /// the reference chevrons toggle each card's body. Cards
    /// start EXPANDED (the reference entries initialize
    /// collapsed, but the live view has always opened expanded
    /// natively and no item in this patch changes the default).
    /// Group keys are the first exercise's id.
    @State private var collapsedExerciseIDs: Set<UUID> = []
    @State private var collapsedGroupIDs: Set<UUID> = []
    /// Rest-banner visibility, separate from the done-bar state
    /// (W-38): the banner shows when a rest finishes and
    /// auto-hides after 8s (its X hides it early). Patch 200:
    /// the done bar dismisses at 0:00 instead of staying
    /// visible until Skip / a new rest. The exercise that
    /// started the rest names the banner subline.
    /// Patch 238: history-lookup cache (see
    /// `LiveHistoryCache`) and the coalesced-persist task
    /// (see `schedulePersistInProgressState`).
    @State private var historyCache = LiveHistoryCache()
    @State private var persistTask: Task<Void, Never>?
    @State private var restBannerVisible = false
    /// Patch 572: notifications denied — the rest sound
    /// cannot play, and the rest bar says so instead of
    /// the timer ending in unexplained silence.
    @State private var restNotificationsDenied = false
    @State private var restExerciseName: String?
    /// Patch 315: exercise that started the running rest —
    /// only its Rest pill lights up, not every card's.
    @State private var restExerciseIndex: Int?
    /// Patch 315: next exercise with work left when the rest
    /// started (banner names this, not the finished one).
    @State private var restNextExerciseName: String?
    @FocusState private var focusedSetField: String?
    /// Patch 715: when focus last moved, so the tap-outside
    /// dismissal below can tell "tapped empty space" from
    /// "tapped the next set field" (see `liveBase`).
    @State private var focusedSetFieldChangedAt = Date.distantPast

    // Patch 602: no floating Done pill over the set
    // fields (Apple way) — swipe the keyboard down or
    // tap another control; values are kept as typed.
    // Patch 715: that swipe/tap never actually worked
    // here (see `liveBase`) — now it does, still with
    // no Done pill and no keyboard toolbar.

    /// The active program, for applying confirmed Quick
    /// Optimization changes to the saved workout template.
    /// Patch 265: the query is filtered to active programs,
    /// so this is simply its first row; nil means no active
    /// program, and a confirmed change then only records
    /// the decision (no inactive-program fallback, as
    /// before).
    private var activeProgram: TrainingProgram? {
        programs.first
    }

    private struct WrapUpData {
        var duration: Int?
        var volume: Double
        /// Whether any prior completion of this workout
        /// exists (the reference `wrapData.hasPrev`).
        var hasPreviousCompletion: Bool
        /// Reference-faithful row source (Patch 84, W-55):
        /// one row per exercise with counting sets, built in
        /// `finish()` per `buildWrapData`.
        var rows: [WrapUpExerciseRow]
        /// Checked-off Warmup / Light-Deload sets excluded
        /// from the volume (`exclWarm` / `exclDel`).
        var excludedWarmupSets: Int
        var excludedDeloadSets: Int
        /// Any done set at all (`anyLogged`).
        var anyLoggedSets: Bool
        /// Whether every set in the finished session was
        /// ticked complete (Patch 186): gates the wrap-up
        /// hero's "all sets done" claim.
        var allSetsComplete: Bool
    }

    private var completedSets: Int {
        exercises.flatMap(\.sets).filter(\.isComplete).count
    }

    private var totalSets: Int {
        exercises.flatMap(\.sets).count
    }

    /// Patch 184: the per-exercise DONE determination, shared
    /// by the card border, the DONE pill, the PR badge gate,
    /// the group border, and the header progress count: an
    /// exercise is done iff it has at least one set and every
    /// set is complete. Extracted verbatim from the inline
    /// expression previously repeated at those sites — the
    /// determination itself is unchanged.
    private func isExerciseDone(_ exercise: LoggedExercise) -> Bool {
        !exercise.sets.isEmpty && exercise.sets.allSatisfy(\.isComplete)
    }

    /// Patch 184: header progress counts EXERCISES, not sets.
    /// Denominator = every exercise in the workout (a
    /// superset member counts as its own exercise);
    /// numerator = exercises done per `isExerciseDone`.
    private var completedExercises: Int {
        exercises.filter(isExerciseDone).count
    }

    private var totalExercises: Int {
        exercises.count
    }

    /// Patch 182 (D-FINISH): the workout is complete when it has
    /// at least one set and every set is ticked complete, so
    /// the Finish pill's fill follows the live state with no
    /// extra refresh. Patch 184 (deliberate split, veto-able):
    /// this stays SETS-based while the header progress row
    /// counts exercises — the two agree at the boundary (all
    /// exercises done ⟺ all sets done).
    private var isWorkoutComplete: Bool {
        totalSets > 0 && completedSets == totalSets
    }

    private var workingVolume: Double {
        exercises.flatMap(\.sets)
            .filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            .reduce(0) { $0 + $1.weight * Double($1.reps) }
    }

    /// Patch 147 (F91): the Review seed — the recorded
    /// session, plus the template exercises no recorded row
    /// already covers (first-unclaimed id match, in order,
    /// the same claiming rule the Preview's `rows` uses).
    /// The day editor writes the repeating template only, so
    /// without the merge an exercise added there to a
    /// completed day never reached the live Review seed: the
    /// old `existingSession?.exercises ?? templateExercises`
    /// discarded the template outright whenever a session
    /// existed. A fresh open (no session) still seeds from
    /// the template alone, and an empty session falls
    /// through to the template the same way. Template-only
    /// rows append after the recorded rows, in template
    /// order, with the template's set counts and blank
    /// weights — unperformed until the user fills them in,
    /// and only persisted if the workout is finished. The
    /// resume snapshot still wins over this seed at seed
    /// time (see `onAppear`); this helper is also the
    /// in-progress baseline, so opening an unedited Review
    /// writes no resume marker for the merged rows.
    /// Patch 204: template rows the user removed in Review are
    /// NOT re-appended — `session.removedExerciseIds`
    /// tombstones them (see the filter below). The template
    /// itself is never changed: future weeks keep the
    /// exercise.
    private var reviewSeedExercises: [LoggedExercise] {
        guard let session = existingSession, !session.exercises.isEmpty else { return templateExercises }
        var claimedTemplateIndices: Set<Int> = []
        for logged in session.exercises {
            if let index = templateExercises.indices.first(where: { !claimedTemplateIndices.contains($0) && templateExercises[$0].exerciseId == logged.exerciseId }) {
                claimedTemplateIndices.insert(index)
            }
        }
        // Patch 204: template rows the user deliberately removed
        // in Review stay removed. Without the tombstone filter,
        // every re-entry re-appended the template row for an
        // exercise the user had deleted (it is unclaimed by the
        // saved session, which Finish wrote without it), so the
        // deletion could never stick. Tombstones are per-session
        // and only suppress template-only rows — a recorded row
        // always wins, so re-adding the exercise live and
        // finishing restores it despite the tombstone.
        let removedIds = Set(session.removedExerciseIds)
        let templateOnly = templateExercises.enumerated().filter { !claimedTemplateIndices.contains($0.offset) && !removedIds.contains($0.element.exerciseId) }.map(\.element)
        return session.exercises + templateOnly
    }

    /// Patch 183: the exercises a fresh open would show (the
    /// recorded session for a review, the day template for a
    /// new workout). The in-progress snapshot is written only
    /// when the live exercises differ from this baseline, so
    /// merely opening and leaving a workout leaves no marker.
    private var inProgressBaseline: [LoggedExercise] {
        reviewSeedExercises
    }

    // MARK: - Patch 438 save scope (today only vs future)

    /// Order + membership + superset links.
    private func structureSignature(_ rows: [LoggedExercise]) -> String {
        rows.map { "\($0.exerciseId)\($0.isSupersetWithNext ? "+" : "")" }.joined(separator: "|")
    }

    /// Patch 653: seeded/live set counts per exercise, in
    /// row order. Set edits now join the save-scope ask:
    /// deleting Dead Hang's sets 2-3 every workout never
    /// stuck because set counts were excluded (Michael,
    /// Dec 29, 2026).
    private func setSignature(_ rows: [LoggedExercise]) -> String {
        rows.map { "\($0.exerciseId):\(max(1, $0.sets.count))" }.joined(separator: "|")
    }

    private func parseSetSignature(_ signature: String?) -> (ids: [String], counts: [Int]) {
        guard let signature, !signature.isEmpty else { return ([], []) }
        var ids: [String] = []
        var counts: [Int] = []
        for token in signature.split(separator: "|") {
            guard let colon = token.lastIndex(of: ":"),
                  let count = Int(token[token.index(after: colon)...]) else { continue }
            ids.append(String(token[..<colon]))
            counts.append(count)
        }
        return (ids, counts)
    }

    /// Patch 653: program set counts the live edits would
    /// write on "Future sessions too" (net change vs the
    /// seeded baseline; see ExerciseReorder.futureSetCounts).
    private var futureSetCounts: [Int] {
        let baseline = parseSetSignature(setBaselineSignature)
        let program = programRowsForSaveScope ?? []
        return ExerciseReorder.futureSetCounts(
            baselineIds: baseline.ids, baselineCounts: baseline.counts,
            liveIds: exercises.map(\.exerciseId),
            liveCounts: exercises.map { max(1, $0.sets.count) },
            programIds: program.map(\.exerciseId),
            programCounts: program.map(\.sets),
            linkedWithNext: exercises.map(\.isSupersetWithNext))
    }

    /// Patch 653: plain-English set changes for the alert,
    /// program count -> future count ("Dead Hang: 3 sets
    /// -> 1 set"). Added exercises are structure, not a
    /// set change, and stay out of this list.
    private var setChangeLines: [String] {
        guard let program = programRowsForSaveScope else { return [] }
        let future = futureSetCounts
        var claimed: Set<Int> = []
        var lines: [String] = []
        for (index, live) in exercises.enumerated() {
            guard let claim = program.indices.first(where: {
                !claimed.contains($0) && program[$0].exerciseId == live.exerciseId
            }) else { continue }
            claimed.insert(claim)
            let old = program[claim].sets
            let new = future.indices.contains(index) ? future[index] : old
            if new != old {
                lines.append("\(live.exerciseName): \(old) set\(old == 1 ? "" : "s") \u{2192} \(new) set\(new == 1 ? "" : "s")")
            }
        }
        return lines
    }

    private var programRowsForSaveScope: [ProgramExercise]? {
        guard let program = activeProgram else { return nil }
        if isAccessory {
            // Patch 505: an unnamed routine launches as
            // "Accessory workout", which never matched its
            // stored empty name — grouping there could not
            // save for future sessions either.
            return program.accessoryRoutines.first {
                $0.name == workoutName
                    || ($0.name.isEmpty && workoutName == "Accessory workout")
            }?.exercises
        }
        let weekday = programWeekday
            ?? Calendar.current.component(.weekday, from: date)
        return program.days.first {
            $0.weekday == weekday
                && ExerciseReorder.programDayMatches(
                    dayWeekday: $0.weekday, dayName: $0.workoutName,
                    isRest: $0.isRest, workoutName: workoutName,
                    originatingWeekday: programWeekday)
        }?.exercises
    }

    private var programStructureSignature: String? {
        programRowsForSaveScope.map {
            $0.map { "\($0.exerciseId)\($0.isSupersetWithNext ? "+" : "")" }.joined(separator: "|")
        }
    }

    private var needsSaveScopeAsk: Bool {
        guard !suppressSaveScopeAsk,
              let baseline = structureBaselineSignature,
              let programSignature = programStructureSignature else { return false }
        let live = structureSignature(exercises)
        let structureChanged = live != baseline && live != programSignature
        // Patch 653: a net set-count change vs the seeded
        // baseline asks too, even with structure untouched.
        // Net zero (add then delete back) never asks, and a
        // deload/readiness seed equals its baseline, so the
        // cut itself never asks.
        let setChanged = setBaselineSignature != nil
            && setSignature(exercises) != setBaselineSignature
            && !setChangeLines.isEmpty
        let answeredKey = live + "#" + setSignature(exercises)
        return (structureChanged || setChanged)
            && saveScopeAnsweredSignature != answeredKey
    }

    /// Patch 653: ONE prompt at the end of the workout for
    /// every change — exercises and sets together (Michael,
    /// Dec 29, 2026: "one whole prompt any changes").
    private var saveScopeMessage: String {
        var lines: [String] = []
        if let baseline = structureBaselineSignature,
           let programSignature = programStructureSignature {
            let live = structureSignature(exercises)
            if live != baseline && live != programSignature {
                lines.append("You changed the exercises in this workout.")
            }
        }
        lines += setChangeLines
        lines.append("Keep these changes for this workout only, or save them so future sessions use them too?")
        return lines.joined(separator: "\n")
    }

    /// Future sessions: live order/membership/links become
    /// the program rows. Rep range/note/sets ride from the
    /// claimed row (same exercise), else the row at that
    /// position (a swap keeps its slot's prescription),
    /// else the library default range.
    @discardableResult
    private func saveStructureForFutureSessions() -> Bool {
        guard let program = activeProgram,
              let oldRows = programRowsForSaveScope else { return false }
        var claimed: Set<Int> = []
        // Patch 443: day-only rows that were already in the
        // baseline (one-date additions) never become weekly
        // just because a different edit was answered "Future
        // sessions too". Baseline ids beyond the program's
        // own multiset are the day-only ones; skip that many
        // live occurrences. Exercises added during THIS
        // workout are not in the baseline and do go future.
        var dayOnlySkip: [String: Int] = [:]
        if let baseline = structureBaselineSignature {
            for token in baseline.split(separator: "|") {
                let id = token.hasSuffix("+") ? String(token.dropLast()) : String(token)
                dayOnlySkip[id, default: 0] += 1
            }
            for row in oldRows {
                if let count = dayOnlySkip[row.exerciseId], count > 0 {
                    dayOnlySkip[row.exerciseId] = count - 1
                }
            }
        }
        var futureExercises: [(index: Int, live: LoggedExercise)] = []
        for (index, live) in exercises.enumerated() {
            if let skip = dayOnlySkip[live.exerciseId], skip > 0 {
                dayOnlySkip[live.exerciseId] = skip - 1
                continue
            }
            futureExercises.append((index, live))
        }
        // Patch 505: links re-derive over the survivors —
        // a skipped day-only member must not leave its
        // partner linked into the next future exercise,
        // and surviving group mates stay grouped.
        let futureLinks = ExerciseReorder.relinkedAfterRemoval(
            linkedWithNext: exercises.map(\.isSupersetWithNext),
            keptIndices: futureExercises.map(\.index))
        let futureCounts = futureSetCounts
        let newRows: [ProgramExercise] = futureExercises.enumerated().map { position, pair in
            let live = pair.live
            let claim = oldRows.indices.first {
                !claimed.contains($0) && oldRows[$0].exerciseId == live.exerciseId
            }
            if let claim { claimed.insert(claim) }
            let donor = claim.map { oldRows[$0] }
                ?? (oldRows.indices.contains(position) ? oldRows[position] : nil)
            let range = donor.map { $0.repRangeLower...max($0.repRangeLower, $0.repRangeUpper) }
                // Patch 512: entry(forId:) — a removed exercise
                // keeps its own default range, not 8...12.
                ?? ExerciseLibrary.entry(forId: live.exerciseId).flatMap { defaultRepRange(for: $0) }
                ?? 8...12
            // Patch 653: set count is the net live change
            // applied to the stored program count (Dead
            // Hang 3 -> 1 sticks); no-baseline rows keep
            // their live count.
            var row = ProgramExercise(
                exerciseId: live.exerciseId,
                sets: futureCounts.indices.contains(pair.index)
                    ? futureCounts[pair.index]
                    : (donor?.sets ?? max(1, live.sets.count)),
                repRangeLower: range.lowerBound,
                repRangeUpper: range.upperBound,
                // Patch 443: a note edited live wins over the donor's.
                note: live.note ?? donor?.note,
                isSupersetWithNext: futureLinks[position])
            // Patch 543: keep the claimed donor's identity
            // so day-only link overrides keyed by template
            // row id are not orphaned by a reorder.
            if let claim { row.id = oldRows[claim].id }
            return row
        }
        // Patch 543: program rows that were never in the
        // baseline — a tombstoned template row Review
        // hid, or a row added to the template while a
        // snapshot was held — were never the user's to
        // delete here. Splice them back at their original
        // slots; only baseline rows missing live are
        // deliberate removals.
        var finalRows = newRows
        if let baseline = structureBaselineSignature {
            var baselineCounts: [String: Int] = [:]
            for token in baseline.split(separator: "|") {
                let id = token.hasSuffix("+") ? String(token.dropLast()) : String(token)
                baselineCounts[id, default: 0] += 1
            }
            var seen: [String: Int] = [:]
            var preserved: [(slot: Int, row: ProgramExercise)] = []
            for (slot, row) in oldRows.enumerated() {
                seen[row.exerciseId, default: 0] += 1
                let inBaseline = seen[row.exerciseId, default: 0]
                    <= baselineCounts[row.exerciseId, default: 0]
                if !claimed.contains(slot) && !inBaseline {
                    preserved.append((slot, row))
                }
            }
            for entry in preserved {
                finalRows.insert(entry.row,
                                 at: min(entry.slot, finalRows.count))
            }
            if !preserved.isEmpty, !finalRows.isEmpty {
                finalRows[finalRows.count - 1].isSupersetWithNext = false
            }
        }
        if isAccessory {
            var routines = program.accessoryRoutines
            guard let index = routines.firstIndex(where: {
                $0.name == workoutName
                    || ($0.name.isEmpty && workoutName == "Accessory workout")
            }) else { return false }
            routines[index].exercises = finalRows
            program.accessoryRoutines = routines
        } else {
            var days = program.days
            let weekday = programWeekday
                ?? Calendar.current.component(.weekday, from: date)
            guard let index = days.firstIndex(where: {
                $0.weekday == weekday
                    && ExerciseReorder.programDayMatches(
                        dayWeekday: $0.weekday, dayName: $0.workoutName,
                        isRest: $0.isRest, workoutName: workoutName,
                        originatingWeekday: programWeekday)
            }) else { return false }
            days[index].exercises = finalRows
            program.days = days
        }
        return modelContext.platonSaveChecked()
    }

    private func answerSaveScope(future: Bool) {
        if future, !saveStructureForFutureSessions() {
            // Save failed (alert already shown): stay editing.
            showSaveScopeDialog = false
            pendingSaveScopeAction = nil
            return
        }
        saveScopeAnsweredSignature = structureSignature(exercises) + "#" + setSignature(exercises)
        showSaveScopeDialog = false
        let action = pendingSaveScopeAction
        pendingSaveScopeAction = nil
        if action == 1 {
            finish()
        } else {
            flushPersistInProgressState()
            dismiss()
        }
    }

    /// Patch 183: persist the live state as the resumable
    /// snapshot. Called on every exercises/rest change; a
    /// no-op once finished, and a no-op while the workout is
    /// untouched (so a fresh open never overwrites another
    /// workout's marker, and leaving an untouched workout
    /// leaves no marker at all). The running rest countdown
    /// is transient and never resumes; only the picked rest
    /// duration is carried in the snapshot.
    private func persistInProgressState() {
        guard !didFinish else { return }
        // Patch 270: a STARTED fresh workout is in progress
        // even before the first set is entered — leaving to
        // another tab must offer the return bar, not a
        // restart. Only Review (existingSession) keeps the
        // untouched-means-no-marker rule below.
        if exercises == inProgressBaseline, existingSession != nil {
            // Patch 206 (F174): edited back to the baseline —
            // clear a matching stale snapshot, or the resume
            // bar resurrects the undone edits. Only THIS
            // workout's snapshot clears (day + name match, and
            // a Review snapshot is never cleared by a fresh
            // view of the same name/day); another workout's
            // marker is untouched. A rest-only pick in an
            // untouched workout writes no snapshot.
            // Patch 522: an ambiguous pre-522 Review
            // snapshot (same-name twin, no identity) is
            // not cleared here either — it may belong to
            // the other session.
            if let stored = decodeInProgressSnapshot(from: inProgressWorkoutJSON),
               stored.matches(workoutName: workoutName, date: date,
                              isAccessory: isAccessory,
                              reviewedSessionDate: existingSession?.date,
                              reviewedSessionID: existingSession?.sessionUUID),
               !stored.isAmbiguousLegacyReview(in: sessions) {
                inProgressWorkoutJSON = ""
            }
            return
        }
        // Patch 512: never overwrite a DIFFERENT workout's
        // snapshot. Reviewing/editing Monday while Tuesday
        // is in progress keeps Tuesday's sets; Monday's
        // edits live in this view and save on Finish (they
        // simply get no resume marker while the slot is
        // held). A confirmed Discard clears the slot first,
        // so a warned fresh start still persists normally.
        // Patch 522: the ambiguous pre-522 Review
        // snapshot above is likewise never overwritten
        // from either twin's Review.
        if let stored = decodeInProgressSnapshot(from: inProgressWorkoutJSON),
           !stored.matches(workoutName: workoutName, date: date,
                           isAccessory: isAccessory,
                           reviewedSessionDate: existingSession?.date,
                           reviewedSessionID: existingSession?.sessionUUID)
               || stored.isAmbiguousLegacyReview(in: sessions) {
            return
        }
        let snapshot = InProgressWorkoutSnapshot(
            workoutName: workoutName, date: date, startTime: startTime,
            restSeconds: restSeconds, exercises: exercises,
            reviewedSessionDate: existingSession?.date,
            reviewedSessionID: existingSession?.sessionUUID,
            isAccessory: isAccessory,
            structureBaselineSignature: structureBaselineSignature,
            saveScopeAnsweredSignature: saveScopeAnsweredSignature,
            setBaselineSignature: setBaselineSignature
        )
        // Patch 443: an encode failure (non-finite value)
        // must not blank the previous snapshot.
        let encodedSnapshot = encodeInProgressSnapshot(snapshot)
        if !encodedSnapshot.isEmpty {
            inProgressWorkoutJSON = encodedSnapshot
        }
    }

    /// Patch 238: coalesced persist. Every keystroke that
    /// changes a parsed set value used to run the full
    /// persist synchronously — baseline comparison, JSON
    /// encode, and an AppStorage/UserDefaults write that
    /// also invalidated every other reader of the key.
    /// Edits now schedule one persist 0.5s after the LAST
    /// edit in a burst; the persist reads the then-current
    /// state, so the snapshot written is exactly the one
    /// the old per-keystroke path would have written last.
    /// Back-save semantics are preserved by flushing at
    /// every exit: the back chevron (before `dismiss()`),
    /// cover dismissal (`onDisappear`), and the app leaving
    /// the foreground (`scenePhase`). The only loss window
    /// left is the process dying within 0.5s of the final
    /// keystroke with no exit path taken. `finish()`
    /// cancels any pending persist before clearing the
    /// snapshot, so a late fire can never resurrect the
    /// resume marker (the `didFinish` guard inside
    /// `persistInProgressState` is the second lock).
    private func schedulePersistInProgressState() {
        persistTask?.cancel()
        persistTask = Task {
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch { return }
            persistInProgressState()
        }
    }

    /// Patch 238: write any pending snapshot NOW (exit
    /// paths — see `schedulePersistInProgressState`).
    private func flushPersistInProgressState() {
        persistTask?.cancel()
        persistTask = nil
        persistInProgressState()
    }

    /// Patch 206 (F151): make a Review removal durable at
    /// once — tombstone the id AND remove the recorded row
    /// from the session immediately, instead of waiting for
    /// Finish (a lost/trashed snapshot used to resurrect the
    /// recorded row). Conservative: only the FIRST recorded
    /// row matching the id is removed per call, and only in
    /// Review mode. Veto-flagged: backing out without Finish
    /// no longer undoes the removal (the tombstone already
    /// behaved that way).
    @discardableResult
    private func recordReviewRemoval(exerciseId: String) -> Bool {
        guard let session = existingSession else { return true }
        if !session.removedExerciseIds.contains(exerciseId) {
            session.removedExerciseIds = session.removedExerciseIds + [exerciseId]
        }
        var recorded = session.exercises
        if let recordedIndex = recorded.firstIndex(where: { $0.exerciseId == exerciseId }) {
            recorded.remove(at: recordedIndex)
            if recordedIndex > 0 {
                recorded[recordedIndex - 1].isSupersetWithNext = false
            }
            session.exercises = recorded
        }
        // Patch 295: report failure so callers keep the
        // live row instead of removing it over a tombstone
        // that never saved (the resurrection path).
        return modelContext.platonSaveChecked()
    }

    // Patch 206 (F147): the five destination bindings,
    // hoisted as typed `Binding<Bool>` computed properties
    // (Patch 201 pattern).
    private var notesHistoryBinding: Binding<Bool> {
        Binding(
            get: { notesHistoryExercise != nil },
            set: { if !$0 { notesHistoryExercise = nil } }
        )
    }

    private var swapExerciseBinding: Binding<Bool> {
        Binding(
            get: { swapExerciseIndex != nil },
            set: { if !$0 { swapExerciseIndex = nil } }
        )
    }

    private var editTimeBinding: Binding<Bool> {
        Binding(
            get: { editTimeExerciseIndex != nil && editTimeSetIndex != nil },
            set: { if !$0 { editTimeExerciseIndex = nil; editTimeSetIndex = nil } }
        )
    }


    private var detailBinding: Binding<Bool> {
        Binding(
            get: { detailEntry != nil },
            set: { if !$0 { detailEntry = nil } }
        )
    }

    // Patch 246.3: the live-workout modifier chain is split
    // into three staged builders (base / destinations /
    // overlays), each type-checked as its own expression.
    // As one chain on the ScrollView it outgrew the
    // compiler's type-check budget twice (246.2 at the
    // confirm dialogs, then 4897 at the rest-bar overlay).
    // Modifier order is unchanged, so behavior is identical.
    private var liveBase: some View {
            // Patch 274: reader so focusing a set field scrolls
            // that row into the visible band above keyboard +
            // rest bar instead of leaving it hidden underneath.
            ScrollViewReader { scrollProxy in
            ScrollView {
                liveWorkoutContent
            }
            .onAppear { revealScrollProxy = scrollProxy }
            .scrollDisabled(liveReorderDragging)
            // Patch 715: keyboard dismissal, stated on THIS
            // scroll view. Patch 557 put interactive
            // dismissal at the app root and Patch 557's
            // sheet twin inside `PlatonSheet`, but the live
            // workout is a `fullScreenCover` that never
            // passes through `PlatonSheet`, so neither
            // statement reached it: swipe-down did nothing
            // and the numeric pad trapped the set fields
            // (Michael, Dec 31, 2026). Now dragging the
            // workout scrolls the keyboard away with the
            // finger, Messages-style, and a tap outside
            // the focused field resigns it. The tap is
            // SIMULTANEOUS, so buttons, checkmarks, action
            // pills, hold-drag reorder and scrolls starting
            // on a row all keep working exactly as before;
            // it only also resigns. The one tap it must
            // not resign is the tap INTO another set
            // field: that field takes focus on touch-down
            // and this tap fires on touch-up, so a focus
            // change in the last 0.3s means the tap landed
            // in a field and the keyboard stays. No Done
            // pill, no keyboard toolbar (Patch 602 stands).
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(
                TapGesture().onEnded {
                    guard focusedSetField != nil,
                          Date().timeIntervalSince(focusedSetFieldChangedAt) > 0.3
                    else { return }
                    focusedSetField = nil
                }
            )
            .onChange(of: focusedSetField) { _, key in
                // Patch 715: stamp every focus move (see
                // the tap-outside guard above).
                focusedSetFieldChangedAt = Date()
                guard let key else { return }
                // Row id is the set id; focus key is "<uuid>-w/r".
                let rowID = String(key.dropLast(2))
                // Let the keyboard inset settle first, then centre
                // the row in what remains visible.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    // Patch 565: shared spring; Reduce Motion
                    // jumps straight to the focused set.
                    withAnimation(PlatonMotion.spring) {
                        scrollProxy.scrollTo(rowID, anchor: .center)
                    }
                }
            }
            }
            .background(PlatonField())
            // W-28: no `.navigationTitle` — the in-content name
            // in `liveNameHeader` is the title (`.live-head`).
            // Patch 178.2 (H1): the back chevron moved
            // in-content (leading, centered on the header in
            // `liveNameHeader`), so the toolbar carries no
            // items and its band is hidden outright — the
            // `.toolbar(.hidden, for: .navigationBar)` pattern
            // already used by `PlatonSheet` and the pushed
            // Hydration pages. No empty nav-bar band remains.
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                // Patch 438: capture the seeded structure once.
                // A resumed old snapshot has none: the program
                // rows are the baseline, so an edit made before
                // this patch still asks on leave/finish.
                if structureBaselineSignature == nil {
                    if let snapshot = resumeSnapshot,
                       snapshot.matches(workoutName: workoutName, date: date,
                                        isAccessory: isAccessory,
                                        reviewedSessionDate: existingSession?.date,
                                        reviewedSessionID: existingSession?.sessionUUID) {
                        structureBaselineSignature = snapshot.structureBaselineSignature
                            ?? programStructureSignature
                            ?? structureSignature(exercises)
                        // Patch 653: a pre-653 snapshot has no
                        // set baseline; the resumed counts are
                        // the baseline, so no false ask.
                        if setBaselineSignature == nil {
                            setBaselineSignature = setSignature(exercises)
                        }
                    } else {
                        structureBaselineSignature = structureSignature(reviewSeedExercises)
                        // Patch 653: seeded counts (deload /
                        // readiness cuts included) are the
                        // baseline set edits measure against.
                        if setBaselineSignature == nil {
                            setBaselineSignature = setSignature(reviewSeedExercises)
                        }
                    }
                }
                // Patch 653: a resumed snapshot may carry a
                // structure baseline but no set baseline
                // (pre-653); capture it separately or set
                // edits that session could never ask.
                if setBaselineSignature == nil {
                    if let snapshot = resumeSnapshot,
                       snapshot.matches(workoutName: workoutName, date: date,
                                        isAccessory: isAccessory,
                                        reviewedSessionDate: existingSession?.date,
                                        reviewedSessionID: existingSession?.sessionUUID) {
                        setBaselineSignature = setSignature(exercises)
                    } else {
                        setBaselineSignature = setSignature(reviewSeedExercises)
                    }
                }
                // Rest countdowns survive pushes (UH-6): the
                // countdown task keeps running while a sub-page
                // is on top, and returning re-syncs the displayed
                // remainder from the persisted deadline (which
                // also corrects for time spent backgrounded).
                restoreRestCountdownIfNeeded()
                // Patch 539: prime notification permission at
                // this calm moment (workout opening) instead
                // of first rest mid-workout. Prompts only
                // while undetermined — at most once ever.
                if existingSession == nil {
                    RestTimerNotificationService.primePermissionIfNeeded()
                }
            }
            .onAppear {
                // Seed once (Patch 93.4): `onAppear` re-fires on
                // return from pushed sub-pages, so the old
                // emptiness-only guard re-seeded template
                // exercises after the user removed them all and
                // restarted the timer. The review snapshot is
                // taken here, at seed time, for Cancel's
                // edit comparison.
                guard !didSeedExercises else { return }
                didSeedExercises = true
                if exercises.isEmpty {
                    // Patch 183: a matching resume snapshot wins
                    // over the recorded/template sets, and its
                    // start time restores the elapsed timer. A
                    // review reloads its recorded sets; a new
                    // session starts from the program template when
                    // the day has one, otherwise empty.
                    if let snapshot = resumeSnapshot,
                       snapshot.matches(workoutName: workoutName, date: date,
                                        isAccessory: isAccessory,
                                        reviewedSessionDate: existingSession?.date,
                                        reviewedSessionID: existingSession?.sessionUUID) {
                        exercises = snapshot.exercises
                        startTime = snapshot.startTime
                        restSeconds = snapshot.restSeconds
                    } else {
                        // Patch 275: rest duration is a saved
                        // preference, not a 90s reset each time.
                        if let profile { restSeconds = max(15, profile.restSecondsPreference) }
                        exercises = reviewSeedExercises
                        // The timer starts when the view opens. (It used
                        // to start at the reviewed session's own date, so
                        // re-finishing a review recorded a duration of
                        // days instead of minutes.)
                        startTime = Date()
                    }
                }
            }
            // Patch 183: every live edit persists the resumable
            // snapshot (guarded inside persistInProgressState).
            // Patch 238: coalesced 0.5s after the last edit in
            // a burst, flushed on every exit path (back
            // chevron, cover dismissal, backgrounding).
            .onChange(of: exercises) { _, _ in schedulePersistInProgressState() }
            // Patch 659 (729): Add exercise page popped —
            // reveal the last added row once the pop has
            // landed (400ms), unless it was toggled back
            // off in the picker.
            .onChange(of: showAddExercise) { _, shown in
                guard !shown else { return }
                if let stagedID = newRowReveal.stagedRowID,
                   !exercises.contains(where: { $0.id == stagedID }) {
                    newRowReveal.discardStaged()
                    return
                }
                newRowReveal.revealStagedAfterLayout(
                    proxy: revealScrollProxy,
                    target: .addButton,
                    isDragging: liveReorderDragging,
                    delayNanoseconds: 400_000_000)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    flushPersistInProgressState()
                } else {
                    // Patch 251.1: adopt any -15/+15/SKIP tapped
                    // on the Lock Screen card while away.
                    restoreRestCountdownIfNeeded()
                }
            }
            // Patch 703: restSeconds is now only the
            // legacy snapshot seed / untouched default.
            // Picker drafts never write the global pref;
            // Save writes the exercise/pairing map.
            .onChange(of: restSeconds) { _, _ in
                schedulePersistInProgressState()
            }
            // PUSHED (Patch 28): the live workout's own
            // NavigationStack is the flow's single stack, so its
            // sub-screens push onto it instead of stacking sheets
            // over the full-screen flow. Wrap-up and Quick
            // Optimizations were already stack-less pushed pages;
            // the sheet wrappers that supplied their stacks are
            // gone. Destinations are @ViewBuilder helpers (SH-5).
            // The wrap-up exit is driven by the onChange on
            // showWrapUp below (UH-7), not by an onDisappear
            // chain; leaving Quick Optimizations dismisses the
            // workout.
    }

    private var liveDestinations: some View {
        liveBase
            .navigationDestination(isPresented: $showAddExercise) {
                addExerciseDestination
            }
            .navigationDestination(isPresented: notesHistoryBinding) {
                notesHistoryDestination
            }
            // Patch 99.11: Swap is a partial sheet (the
            // reference "Select exercise" sheet), not a push.
            .sheet(isPresented: swapExerciseBinding) {
                if let index = swapExerciseIndex, exercises.indices.contains(index) {
                    PlatonSheet {
                        SwapExerciseSheet(current: exercises[index], excludedExerciseIds: Set(exercises.map(\.exerciseId))) { replacement in
                            handleSwapExercise(replacement, at: index)
                            swapExerciseIndex = nil
                        }
                    }
                    // Patch 100 (N15): the browser opens ~80% tall.
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible)
                    // Patch 449: no background interaction.
                    // With it enabled the sheet is non-modal
                    // and the search keyboard never rises
                    // (Dec 22 video: caret in the swap
                    // search field, no keyboard, workout
                    // ghosting around the sheet edges).
                } else {
                    // Patch 295: never a blank sheet.
                    PlatonSheetScaffold(title: "Not available", onDismiss: { swapExerciseIndex = nil }, cancelLabel: "Close") {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            PlatonEmptyState(message: "That exercise is no longer in this workout, so there is nothing to swap.", compact: true, showsIcon: false)
                            Spacer()
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, PlatonLayout.space15)
                    }
                    .presentationDetents([.fraction(0.8), .large]) // Patch 567 (#8): can grow to full height; opens at 0.8 as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
                }
            }
            .platonInstantTransition(value: swapExerciseBinding.wrappedValue) // Patch 324
            // Patch 185: the edit-time sheet for timed holds —
            // a SINGLE pinned detent (Patch 174 lesson: an
            // unbound multi-detent sheet grows with the
            // keyboard; this sheet has no keyboard, and one
            // detent cannot grow regardless).
            .sheet(isPresented: editTimeBinding) {
                if let exerciseIndex = editTimeExerciseIndex, let setIndex = editTimeSetIndex,
                   exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count {
                    PlatonSheet {
                        editTimeSheetContent(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    }
                    .presentationDetents([.medium, .large]) // Patch 567 (#8): can grow to full height; opens at medium as before
                    .presentationDragIndicator(.visible)
                } else {
                    PlatonSheetScaffold(title: "Not available", onDismiss: { editTimeExerciseIndex = nil; editTimeSetIndex = nil }, cancelLabel: "Close") {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            PlatonEmptyState(message: "That set is no longer in this workout, so its time can't be edited.", compact: true, showsIcon: false)
                            Spacer()
                        }
                        .padding(.horizontal, PlatonLayout.margin)
                        .padding(.top, PlatonLayout.space15)
                    }
                    .presentationDetents([.medium, .large]) // Patch 567 (#8): can grow to full height; opens at medium as before
                    .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
                }
            }
            .platonInstantTransition(value: editTimeBinding.wrappedValue) // Patch 324
            // Patch 248: item-based destination — content is
            // captured from the item, so clearing state on
            // pick cannot empty the page mid-pop (ghost).
            .navigationDestination(item: $supersetSource) { source in
                SupersetPickerSheet(sourceIndex: source.index, exercises: exercises) { partnerIndex in
                    groupSuperset(source: source.index, partner: partnerIndex)
                    supersetSource = nil
                }
            }
            // W-31: the exercise name opens the form guide
            // (`.live-exname`), as a pushed detail page.
            .navigationDestination(isPresented: detailBinding) {
                detailDestination
            }
            .navigationDestination(isPresented: $showWrapUp) {
                wrapUpDestination
            }
            // Patch 179 (D1): the philosopher mark in the live
            // header pushes the existing PhilosopherStubView onto
            // this flow's NavigationStack — the same pushed-page
            // pattern as the Dashboard's philosopher entry (the
            // stub carries its own top chrome + back exit). Rest
            // countdowns survive pushes (UH-6). No Q&A
            // functionality is added here.
            .navigationDestination(isPresented: $showPhilosopher) {
                philosopherDestination
            }
            // W-32/W-35/W-36/W-38 overlays. The last overlay
            // paints topmost, so the pickers sit above the menu.
            // Each builder renders nothing when its target is
            // inactive; the banner/bar are Review-mode guarded
            // inside their builders.
            // Patch 178.2 (E6): the rest bar is installed LAST
            // (after the effort/rest-picker scrims) so it paints
            // ABOVE the effort scrim and reads undimmed at full
            // legibility, as in the reference effort shot. The
            // scrim still receives taps outside the bar, so the
            // dialog still dismisses via scrim tap; rest
            // controls stay tappable above the dialog. No
            // behavior change is intended and no new state or
            // gestures are added.
    }

    /// Patch 516: Ask Platón from the live workout knows
    /// the lift on screen. Patch 515 added the defaulted
    /// context parameters; this passes the first exercise
    /// not yet done (the one being worked; the first
    /// exercise when all are done) and the same target
    /// number its card subline shows — the weekly scaled
    /// target in a ramp/deload week, else the ordinary
    /// single target — so "Why is my target 11 reps?"
    /// explains that exact lift without naming it.
    /// Empty workout: no context, as before.
    private var philosopherDestination: some View {
        let index = exercises.firstIndex { !isExerciseDone($0) }
            ?? (exercises.isEmpty ? nil : 0)
        guard let index else {
            // Patch 628.1: live-workout cover has no tab
            // pill, so no 118pt footer clearance there.
            return PhilosopherStubView(footerClearsTabBar: false)
        }
        let exercise = exercises[index]
        let entry = LiveExerciseLookup.entry(forId: exercise.exerciseId)
        let history = historyEntry(for: exercise, fingerprint: historyFingerprint)
        let prescribedRange = prescribedRepRange(exerciseIndex: index)
        let targetReps: Int? = {
            if let scaled = scaledRepTarget(
                entry: entry, history: history,
                prescribedRange: prescribedRange) {
                return scaled.target
            }
            guard let range = prescribedRange
                ?? entry.flatMap({ defaultRepRange(for: $0) })
            else { return nil }
            // Patch 676: top working set only — a drop
            // set's reps never set the target. Patch 677:
            // a 0-load set on a loaded exercise is not
            // demonstrated and never sets it either.
            let previousBest = mesocycleTopSet(history.previous.map {
                MesocycleSetPerformance(
                    weight: $0.weight, reps: $0.reps,
                    type: $0.type, isComplete: $0.isComplete)
            }, requiresLoad: exerciseRequiresLoad(entry))?.reps
            return singleRepTarget(
                baselineBestReps: previousBest, repRange: range, repsPct: 1)
        }()
        return PhilosopherStubView(
            contextExerciseName: entry?.name ?? exercise.exerciseName,
            contextTargetReps: targetReps,
            // Patch 628.1: see above — no tab pill in
            // the live-workout cover.
            footerClearsTabBar: false)
    }

    private var liveOverlays: some View {
        liveDestinations
            .overlay(alignment: .top) { restBannerOverlay }
            .overlay { setTypePopOverlay }
            .overlay { effortPopOverlay }
            .overlay { restPickerOverlay }
            .overlay(alignment: .bottom) { restBarOverlay }
            // Patch 553: no reorder Done — hold a header,
            // drag, let go. The rest countdown keeps
            // running under a drag.
            // Patch 568: the live-workout confirms as native
            // alerts, modal above everything. One grouped
            // overlay host; the conditions are mutually
            // exclusive in practice (one user action raises
            // one).
            .overlay { liveConfirmDialogs }
            // Patch 295: missing form guide. Patch 572: a
            // banner, not a modal OK — the workout behind
            // it stays live.
            .overlay {
                if showMissingFormGuide {
                    PlatonFeedbackBanner(
                        message: "Exercise not in library — its form guide can't open. Your workout and its sets are untouched."
                    ) { showMissingFormGuide = false }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, PlatonLayout.gap)
                }
            }
    }

    var body: some View {
        PlatonInstantNavigationStack {
            liveOverlays
        }
        .onDisappear {
            // Cover dismissal ONLY: this modifier sits on the
            // NavigationStack itself, which stays in the
            // hierarchy while sub-pages push on top of it (UH-6).
            // Pushing Add Exercise / Notes History / Swap
            // Exercise must not kill the rest countdown;
            // dismissing the whole full-screen cover must.
            // Patch 238: same exit flushes any pending
            // coalesced snapshot persist (a no-op after
            // Finish — `didFinish` guards it, so the cleared
            // snapshot stays cleared).
            flushPersistInProgressState()
            // Patch 381: dismissal kills the countdown, so
            // its scheduled completion alert dies with it.
            RestTimerNotificationService.cancel()
            restGeneration += 1
            restRemaining = nil
            restDeadline = nil
            restExerciseIndex = nil
        }
        .onChange(of: showWrapUp) { _, isShowing in
            // Wrap-up exit (Patch 84, W-56): when the wrap-up
            // push pops — via its Done button or the back
            // chevron — dismiss the workout. The every-4th
            // review now gates at Start, not here.
            guard !isShowing, wrapUpData != nil else { return }
            dismiss()
        }
    }


    /// Patch 246.2: the live-workout confirms, extracted
    /// from `body`. Patch 568: native alerts — modal over
    /// everything, no scrim answer, destructive red. The
    /// save-scope ask keeps all three choices (Future /
    /// This workout only / Keep editing as Cancel).
    private var liveConfirmDialogs: some View {
        Group {
            Color.clear.platonDialogHost()
                // Patch 728: scoped accent tint (see above).
                .tint(PlatonColor.accent)
                .alert("Save these changes for future sessions too?", isPresented: $showSaveScopeDialog) {
                    // Patch 438: BWS flow — edited structure
                    // asks its scope on leave/finish, never
                    // silently rewrites future sessions and
                    // never silently drops the edit.
                    Button("Future sessions too") { answerSaveScope(future: true) }
                    Button("This workout only") { answerSaveScope(future: false) }
                    Button("Keep editing", role: .cancel) {
                        showSaveScopeDialog = false
                        pendingSaveScopeAction = nil
                    }
                } message: {
                    // Patch 653: one whole prompt naming
                    // exercise and set changes together.
                    Text(saveScopeMessage)
                }
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showDeleteSetAlert,
                    // Patch 382: the same confirm covers a
                    // superset round removal. Patch 396: the
                    // round is the swiped row's, not only
                    // the last.
                    title: pendingDeleteGroupIndices == nil ? "Delete this set?" : "Delete this round?",
                    message: pendingDeleteGroupIndices == nil
                        ? "This set will be removed from the workout."
                        : "This round — one set from every exercise in this superset — will be removed from the workout.",
                    confirmLabel: "Delete",
                    destructive: true,
                    onConfirm: {
                        if let groupIndices = pendingDeleteGroupIndices {
                            let position = pendingDeleteGroupSetIndex
                            for exerciseIndex in groupIndices
                            where exerciseIndex < exercises.count
                                && exercises[exerciseIndex].sets.count > 1 {
                                let setIndex = position ?? exercises[exerciseIndex].sets.count - 1
                                if setIndex < exercises[exerciseIndex].sets.count {
                                    removeSet(at: exerciseIndex, setIndex: setIndex)
                                }
                            }
                        } else if let exerciseIndex = pendingDeleteExerciseIndex,
                           let setIndex = pendingDeleteSetIndex,
                           exerciseIndex < exercises.count,
                           setIndex < exercises[exerciseIndex].sets.count {
                            removeSet(at: exerciseIndex, setIndex: setIndex)
                        }
                    },
                    clear: {
                        pendingDeleteExerciseIndex = nil
                        pendingDeleteSetIndex = nil
                        pendingDeleteGroupIndices = nil
                        pendingDeleteGroupSetIndex = nil
                        showDeleteSetAlert = false
                    })
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showRemoveExerciseAlert,
                    title: "Remove this exercise?",
                    message: "The exercise and all its sets will be removed from this workout.",
                    confirmLabel: "Remove",
                    destructive: true,
                    onConfirm: {
                        if let index = removeExerciseIndex, index < exercises.count {
                            // Patch 185: removing the timed
                            // exercise drops its running timer.
                            if holdTimerRun?.exerciseIndex == index {
                                holdTimerRun = nil
                            }
                            // Patch 204 + 206 (F151/F173):
                            // Review removal tombstones the
                            // id and removes the recorded
                            // row at once; the removed
                            // exercise is stashed so
                            // re-adding it this session
                            // restores its sets.
                            removedExerciseStash[exercises[index].exerciseId] = exercises[index]
                            guard recordReviewRemoval(exerciseId: exercises[index].exerciseId) else {
                                return
                            }
                            exercises.remove(at: index)
                            // Repair the superset link: if
                            // the previous exercise was
                            // supersetted with the removed
                            // one, it must not silently
                            // re-point at the next exercise.
                            if index > 0 {
                                exercises[index - 1].isSupersetWithNext = false
                            }
                        }
                    },
                    clear: {
                        removeExerciseIndex = nil
                        showRemoveExerciseAlert = false
                    })
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showEmptyFinishAlert,
                    title: "Finish with no completed sets?",
                    message: "No set is ticked complete. Finishing still saves the workout and counts it as a completion.",
                    confirmLabel: "Finish anyway",
                    destructive: false,
                    cancelLabel: "Keep editing",
                    onConfirm: {
                        confirmedEmptyFinish = true
                        finish()
                    },
                    clear: { showEmptyFinishAlert = false })
            if showFinishSaveFailedAlert {
                // Patch 565: non-modal banner — the workout
                // and its saved snapshot are untouched, and
                // Finish itself is the retry.
                PlatonFeedbackBanner(
                    message: "Couldn't save this workout — it is still here, saved as in progress. Tap Finish to try again."
                ) { showFinishSaveFailedAlert = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
        }
    }

    // MARK: - Live-workout sections (SH-5)

    /// The live-workout ScrollView content, extracted from the
    /// body exactly as the Patch 27 DEXA sections were extracted
    /// from DashboardView: wording and gating identical.
    @ViewBuilder
    private var liveWorkoutContent: some View {
        // Patch 261: history fingerprint ONCE per body pass,
        // threaded into every card/row. Before, each
        // previousSets/mostRecentNote/feedback lookup (several
        // per exercise card) re-hashed the whole session
        // history to validate the history cache.
        let fingerprint = historyFingerprint
        // Patch 355: LazyVStack — exercise cards (set tables,
        // thumbnails, per-exercise history walks) build as
        // they scroll into view instead of all up front, so
        // opening/returning renders the header + first cards
        // immediately. Cards are opaque (Patch 352), so lazy
        // recycling cannot ghost; set text/focus state lives
        // in this view's dictionaries, not in the rows.
        LazyVStack(alignment: .leading, spacing: PlatonLayout.gap) {
            liveNameHeader
            // Patch 265: equatable child — skipped while the
            // counts/start are unchanged (see
            // `LiveProgressHeader`).
            // Patch 276: header counts EXERCISES again (user
            // veto of Patch 274's set count); the return bar
            // matches, so both read e.g. 0/8 exercises.
            Group {
                LiveProgressHeader(
                    completedExercises: completedExercises,
                    totalExercises: totalExercises,
                    startTime: existingSession == nil ? startTime : nil,
                    reviewDurationMinutes: existingSession?.durationMinutes
                )
                .equatable()
                if let profile, profile.mesocycleEnabled {
                    mesocycleGuidance(profile: profile)
                }
            }
            if exercises.isEmpty {
                // Empty live workout: a card holding the
                // shared proper empty state (Patch 535)
                // with its Add exercise action pill.
                PlatonCard {
                    // Patch 535: proper empty state; the
                    // existing Add exercise destination is
                    // now the empty state's action pill
                    // (same `showAddExercise`, nothing new).
                    PlatonEmptyState(
                        icon: "dumbbell",
                        title: "No exercises yet",
                        message: "Add the first one from the Exercise Library.",
                        compact: true,
                        actionTitle: "Add exercise",
                        // Patch 658: resign before the
                        // search presents (Patch 683:
                        // keyboard-down, resign still
                        // clears a focused set field).
                        action: {
                            PlatonKeyboard.resign()
                            showAddExercise = true
                        }
                    )
                    .padding(.vertical, PlatonLayout.space2)
                }
            } else {
                // Patch 553: the real exercise cards, hold
                // a header and drag in place. A superset
                // group card is one unit; singles are
                // theirs. Release commits this workout's
                // order only — Finish still asks about
                // future sessions.
                HoldDragReorderList(
                    items: liveExerciseGroupUnits,
                    spacing: PlatonLayout.gap,
                    accessibilityName: { $0.name },
                    onDraggingChanged: { dragging in
                        liveReorderDragging = dragging
                        if dragging {
                            exerciseReorderTip.invalidate(reason: .actionPerformed)
                            closeLiveOverlays()
                            focusedSetField = nil
                        }
                    },
                    onCommit: { from, to, _ in
                        commitLiveHoldDrag(fromUnit: from, toUnit: to)
                    },
                    gestureOnWholeRow: false
                ) { unit, _, handle in
                    if unit.indices.count == 1 {
                        AnyView(exerciseCard(index: unit.indices[0], fingerprint: fingerprint, dragHandle: handle))
                            .platonTipAnchor(
                                exerciseReorderTip,
                                isActive: unit.indices[0] == 0 && exercises.count > 1,
                                arrowEdge: .top
                            ) {
                                exerciseReorderTip.invalidate(reason: .actionPerformed)
                            }
                    } else {
                        AnyView(supersetGroupCard(indices: unit.indices, fingerprint: fingerprint, dragHandle: handle))
                            .platonTipAnchor(
                                exerciseReorderTip,
                                isActive: unit.indices[0] == 0 && exercises.count > 1,
                                arrowEdge: .top
                            ) {
                                exerciseReorderTip.invalidate(reason: .actionPerformed)
                            }
                    }
                }
                liveAddExerciseRow
            }
        }
        .padding(PlatonLayout.margin)
        // Patch 380: reserve the rest bar's extra 16pt lift so
        // the last card can still scroll fully clear of it.
        // Patch 733: cover over the tab pill, so no
        // 106pt tab clearance here — the extra room
        // is for the rest bar overlay alone (its
        // 44pt row + one gap), so the last exercise
        // scrolls clear above it while resting.
        .padding(.bottom, PlatonLayout.hitTarget + PlatonLayout.gap)
    }

    /// Consecutive runs of superset-linked exercises form one
    /// group card (reference `renderLive` grouping): an
    /// exercise stays in the current group while its
    /// `isSupersetWithNext` link points forward. A lone
    /// exercise is a group of one.
    private var exerciseGroups: [[Int]] {
        var groups: [[Int]] = []
        var current: [Int] = []
        for index in exercises.indices {
            current.append(index)
            if !exercises[index].isSupersetWithNext {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// Whether the exercise at `index` is in a superset group:
    /// it links forward, or the previous exercise links into it.
    private func isInSupersetGroup(_ index: Int) -> Bool {
        guard exercises.indices.contains(index) else { return false }
        if exercises[index].isSupersetWithNext { return true }
        return index > 0 && exercises[index - 1].isSupersetWithNext
    }

    /// Removes the exercise at `index` from its superset group:
    /// its own forward link is cleared, and the previous
    /// exercise's forward link is cleared too, so the exercise
    /// becomes a single (the rest of the group stays grouped).
    private func removeFromSuperset(at index: Int) {
        guard exercises.indices.contains(index) else { return }
        exercises[index].isSupersetWithNext = false
        if index > 0 { exercises[index - 1].isSupersetWithNext = false }
        // Patch 438: no silent program write — the scope ask
        // on leave/finish decides future sessions.
    }

    /// Merges the source exercise's group with the partner
    /// exercise's group (W-22, reference `doSuperset`): the
    /// partner group's items are appended to the source group's
    /// items, and the merged run is inserted at the source
    /// group's position — so non-adjacent groups DO reorder,
    /// as in the reference splice. Same-group picks are a
    /// no-op. LIMITATION (flagged): the native model has ONLY
    /// forward `isSupersetWithNext` links, no group object, so
    /// the merge is a chain-link splice over consecutive runs,
    /// not a group-object merge; logged sets are never lost
    /// (only links change). The merged group renders expanded
    /// (the reference clears `collapsed` on merge).
    private func groupSuperset(source sourceIndex: Int, partner partnerIndex: Int) {
        guard exercises.indices.contains(sourceIndex),
              exercises.indices.contains(partnerIndex),
              sourceIndex != partnerIndex else { return }
        let groups = exerciseGroups
        guard let srcGroup = groups.first(where: { $0.contains(sourceIndex) }),
              let dstGroup = groups.first(where: { $0.contains(partnerIndex) }),
              srcGroup != dstGroup else { return }
        // Patch 248: earliest member position, original
        // member order (see groupPlanSuperset).
        let srcStart = min(srcGroup.min() ?? sourceIndex, dstGroup.min() ?? partnerIndex)
        var merged: [LoggedExercise] = (srcGroup + dstGroup).sorted().map { exercises[$0] }
        // Patch 248: pad members with blank planned sets to
        // the round count (max member sets).
        let rounds = merged.map { $0.sets.count }.max() ?? 0
        for i in merged.indices {
            merged[i].isSupersetWithNext = i < merged.count - 1
            while merged[i].sets.count < rounds { merged[i].sets.append(LoggedSet()) }
        }
        // Uncollapse the merged group (reference clears
        // `collapsed` on every merge branch).
        collapsedGroupIDs.remove(exercises[min(srcGroup[0], dstGroup[0])].id)
        let removed = Set(srcGroup + dstGroup)
        var result: [LoggedExercise] = []
        var inserted = false
        for (i, exercise) in exercises.enumerated() {
            if removed.contains(i) {
                if i == srcStart, !inserted {
                    result.append(contentsOf: merged)
                    inserted = true
                }
                continue
            }
            result.append(exercise)
        }
        if !inserted { result.append(contentsOf: merged) }
        exercises = result
        // Patch 438: grouping is an edit like swap/add/remove
        // — scope asked on leave/finish, not written silently.
    }

    /// Patch 269: apply one `ExerciseReorder` permutation
    /// to the live list. The new order persists through the
    /// existing paths: the in-progress snapshot is flushed
    /// NOW (not coalesced), so leaving and resuming keeps
    /// it, and Finish saves the session in this order. The
    /// program template is deliberately NOT rewritten here
    /// — a live reorder is this workout's order (equipment
    /// busy, performed out of order) until the Finish ask
    /// ("Future sessions too / This workout only", Patch
    /// 438/543) says otherwise; the preview / day editor
    /// reorder the plan itself. Index-addressed overlays
    /// close first so no menu can point at the wrong
    /// exercise afterwards, and a collapsed group's key
    /// (its first member's id) follows a member reorder.
    private func applyLiveReorder(_ result: (order: [Int], linked: [Bool])?, animated: Bool = true) -> Bool {
        guard let result,
              ExerciseReorder.isValid(order: result.order, linked: result.linked,
                                      count: exercises.count) else { return false }
        // Patch 543: index-keyed live state follows its
        // exercise — a running rest/hold must keep
        // lighting (and stopping on) the card it started
        // on, not whichever card lands in its old slot.
        var newPosition: [Int: Int] = [:]
        for (position, oldIndex) in result.order.enumerated() {
            newPosition[oldIndex] = position
        }
        if let restExerciseIndex {
            self.restExerciseIndex = newPosition[restExerciseIndex]
        }
        if var run = holdTimerRun, let moved = newPosition[run.exerciseIndex] {
            run.exerciseIndex = moved
            holdTimerRun = run
        }
        if let pendingDeleteExerciseIndex {
            self.pendingDeleteExerciseIndex = newPosition[pendingDeleteExerciseIndex]
        }
        if let editTimeExerciseIndex {
            self.editTimeExerciseIndex = newPosition[editTimeExerciseIndex]
        }
        closeLiveOverlays()
        swapExerciseIndex = nil
        supersetSource = nil
        let oldGroups = ExerciseReorder.groups(
            linkedWithNext: exercises.map(\.isSupersetWithNext))
        let collapsedFirstIDs = oldGroups.compactMap { group -> UUID? in
            let firstID = exercises[group[0]].id
            return collapsedGroupIDs.contains(firstID) ? firstID : nil
        }
        let current = exercises
        // Patch 553: hold-drag release already settled the
        // card; animating the commit too double-draws it.
        withAnimation(animated ? PlatonMotion.spring : nil) {
            exercises = result.order.enumerated().map { position, oldIndex in
                var row = current[oldIndex]
                row.isSupersetWithNext = result.linked[position]
                return row
            }
        }
        if !collapsedFirstIDs.isEmpty {
            var positionOf: [UUID: Int] = [:]
            for (position, exercise) in exercises.enumerated() {
                positionOf[exercise.id] = position
            }
            for group in oldGroups {
                let oldFirstID = current[group[0]].id
                guard collapsedFirstIDs.contains(oldFirstID) else { continue }
                let newFirst = group.min {
                    (positionOf[current[$0].id] ?? 0) < (positionOf[current[$1].id] ?? 0)
                }
                if let newFirst {
                    collapsedGroupIDs.remove(oldFirstID)
                    collapsedGroupIDs.insert(current[newFirst].id)
                }
            }
        }
        flushPersistInProgressState()
        return true
    }

    /// Patch 269: accessibility move up/down, one step.
    /// Patch 571 (#20): announces the landing position.
    private func stepLiveExercise(at index: Int, direction: Int) -> Bool {
        guard exercises.indices.contains(index) else { return false }
        let id = exercises[index].id
        let name = exercises[index].exerciseName
        let moved = applyLiveReorder(ExerciseReorder.stepped(
            linkedWithNext: exercises.map(\.isSupersetWithNext),
            index: index, direction: direction))
        let position = exercises.firstIndex(where: { $0.id == id }) ?? index
        PlatonFeedback.announceReorder(
            name: name, position: position + 1,
            count: exercises.count, moved: moved)
        return moved
    }

    // MARK: - Patch 553 exercise hold-and-drag

    /// One draggable unit: a single exercise or a whole
    /// superset group card.
    private struct LiveExerciseGroupUnit: Identifiable {
        var id: UUID
        var indices: [Int]
        var name: String
    }

    private var liveExerciseGroupUnits: [LiveExerciseGroupUnit] {
        exerciseGroups.compactMap { group in
            guard let first = group.first, exercises.indices.contains(first) else { return nil }
            return LiveExerciseGroupUnit(
                id: exercises[first].id,
                indices: group,
                name: exercises[first].exerciseName)
        }
    }

    /// Release commits THIS workout's order through the
    /// one `ExerciseReorder` rule. The program template
    /// is not touched: the structure signature now
    /// differs from the baseline, so Finish (and Back)
    /// asks "Future sessions too / This workout only".
    private func commitLiveHoldDrag(fromUnit: Int, toUnit: Int) -> Bool {
        let units = liveExerciseGroupUnits
        guard units.indices.contains(fromUnit),
              units.indices.contains(toUnit), fromUnit != toUnit,
              let from = units[fromUnit].indices.first,
              let to = toUnit > fromUnit
                ? units[toUnit].indices.last
                : units[toUnit].indices.first
        else { return false }
        return applyLiveReorder(ExerciseReorder.moved(
            linkedWithNext: exercises.map(\.isSupersetWithNext),
            from: from, to: to, after: toUnit > fromUnit),
            animated: false)
    }

    /// `.live-addrow` (W-41/W-43): the "+ Add exercise" row
    /// after all cards — 700, 52pt min-height, r16, 1.5px
    /// dashed border, surface background, 14px padding.
    /// Patch 370: no top padding — the parent stack's uniform
    /// `gap` separates it from the last card. The dashed
    /// values belong to THIS row, not to "+ Add Set" (which
    /// is a plain `.live-foot` button inside each card).
    private var liveAddExerciseRow: some View {
        // Patch 658: resign a focused set field
        // before the search presents, so Back does
        // not resurrect its keyboard (Patch 683:
        // the search itself opens keyboard-down).
        Button("+ Add exercise") {
            PlatonKeyboard.resign()
            showAddExercise = true
        }
            .platonFont(PlatonType.body, weight: .bold)
            .foregroundStyle(PlatonColor.accent)
            // Patch 537: slimmer Add exercise row (the
            // 44pt floor still governs its height).
            .padding(PlatonLayout.space8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                    .strokeBorder(PlatonColor.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
            .buttonStyle(PlatonPressOpacityStyle())
            // Patch 659 (729): reveal scroll target — the
            // new card sits directly above this row.
            .id(PlatonRevealAnchor.addButton)
    }

    @ViewBuilder
    private var addExerciseDestination: some View {
        AddExerciseSheet(
            workoutName: workoutName,
            onAdd: { entry in handleAddExercise(entry) },
            onRemove: { entry in handleRemoveExercise(entry) },
            initialSelectedIds: Set(exercises.map(\.exerciseId))
        )
    }

    @ViewBuilder
    private var notesHistoryDestination: some View {
        if let exercise = notesHistoryExercise {
            // Patch 402: back to the live workout, one level.
            NotesHistoryView(exercise: exercise, sessions: sessions,
                             onBack: { notesHistoryExercise = nil }) { text in
                // The live exercise holds one note: a new note
                // from the sheet prepends to it (newest first),
                // mirroring the recorded-session fallback, so
                // an unsaved live note is never lost.
                if let index = exercises.firstIndex(where: { $0.id == exercise.id }) {
                    let existing = exercises[index].note
                    exercises[index].note = existing.map { "\(text)\n\($0)" } ?? text
                }
            }
        }
    }


    @ViewBuilder
    private var detailDestination: some View {
        if let entry = detailEntry {
            // Patch 402: back to the live workout, one level.
            ExerciseDetailView(entry: entry, onBack: { detailEntry = nil })
        }
    }

    @ViewBuilder
    private var wrapUpDestination: some View {
        if let data = wrapUpData {
            WrapUpView(
                workoutName: workoutName,
                durationMinutes: data.duration,
                workingVolume: data.volume,
                hasPreviousCompletion: data.hasPreviousCompletion,
                workoutDate: date,
                excludedWarmupSets: data.excludedWarmupSets,
                excludedDeloadSets: data.excludedDeloadSets,
                anyLoggedSets: data.anyLoggedSets,
                rows: data.rows,
                allSetsComplete: data.allSetsComplete,
                // Patch 147 (F93): the wrap-up labels the same
                // stored values with the history unit ("kg"
                // when kilograms), never a hardcoded "lbs".
                weightUnit: profile?.unitsWeight == .kilograms ? "kg" : "lbs",
                // Patch 206 (W1-17): the exact saved exercise
                // count for the hero/share.
                savedExerciseCount: justFinishedSession?.exercises.count,
                // Patch 246: feedback chips write onto the
                // just-finished session's exercise and save.
                onFeedback: { exerciseId, feedback in
                    guard let session = justFinishedSession else { return false }
                    var updated = session.exercises
                    for index in updated.indices where updated[index].exerciseId == exerciseId {
                        updated[index].feedback = feedback
                    }
                    session.exercises = updated
                    return modelContext.platonSaveChecked()
                }
            )
        }
    }

    /// Adds an exercise from the picker, seeded with the
    /// same mesocycle cuts as a program day (Patch 674's
    /// one rule): deload sets % in a deload week, and —
    /// Patch 684, closing 674's flag — the readiness −1
    /// when it was applied today and this workout is
    /// today's, instead of the full 3 sets every other
    /// surface had already cut.
    private func handleAddExercise(_ entry: ExerciseEntry) {
        // Patch 206 (F173): re-adding an exercise removed
        // earlier this session restores its sets/note from
        // the in-memory stash (appended at the end, forward
        // superset link cleared — its old neighbours were
        // repaired at removal).
        if var stashed = removedExerciseStash.removeValue(forKey: entry.id) {
            stashed.isSupersetWithNext = false
            exercises.append(stashed)
            // Patch 659 (729): stage for the return reveal.
            newRowReveal.stage(rowID: stashed.id, name: entry.name)
            return
        }
        let deloadSetsPct: Double? = {
            guard let profile, profile.mesocycleEnabled,
                  let start = profile.mesocycleStartDate,
                  phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
            else { return nil }
            return profile.mesocyclePercentages(on: date).deloadSetsPct
        }()
        // Patch 684: the readiness cut, same gate as
        // `mesocycleSetCuts` — today only, applied today,
        // never while the mesocycle is off/paused/prestart
        // (Patch 677).
        let readinessCut = Calendar.current.isDateInToday(date)
            && mesocycleReadinessCutApplies(
                enabled: profile?.mesocycleEnabled ?? false,
                startDate: profile?.mesocycleStartDate,
                today: Date(),
                hardWeeks: profile?.mesocycleHardWeeks ?? 0,
                deloadWeeks: profile?.mesocycleDeloadWeeks ?? 1,
                extraDeloadWeeks: max(0, profile?.mesocycleDeloadExtensionWeeks ?? 0),
                appliedDayKey: readinessAppliedDay)
        let setCount = ExerciseReorder.seededSetCounts(
            linkedWithNext: [false], setCounts: [3],
            deloadSetsPct: deloadSetsPct,
            readinessCut: readinessCut)[0]
        let newExercise = LoggedExercise(
            exerciseId: entry.id, exerciseName: entry.name,
            sets: Array(repeating: LoggedSet(), count: setCount)
        )
        exercises.append(newExercise)
        // Patch 659 (729): stage for the return reveal.
        newRowReveal.stage(rowID: newExercise.id, name: entry.name)
    }

    /// Removes every instance of an exercise (the `.lib-add`
    /// toggle is id-based membership: tapping "Added ✓"
    /// removes the exercise from the session, mirroring the
    /// reference filter that drops all items with the id).
    private func handleRemoveExercise(_ entry: ExerciseEntry) {
        // Patch 204 + Patch 206 (F151/F173): this toggle is
        // the second removal entry point. In Review mode the
        // recorded row is removed durably at once
        // (`recordReviewRemoval`); the removed exercise is
        // stashed so re-adding it this session restores its
        // sets; and each removal repairs the previous
        // exercise's superset link so it never re-points at
        // the next exercise.
        if let removed = exercises.first(where: { $0.exerciseId == entry.id }) {
            removedExerciseStash[entry.id] = removed
        }
        guard recordReviewRemoval(exerciseId: entry.id) else { return }
        var kept: [LoggedExercise] = []
        for exercise in exercises {
            if exercise.exerciseId == entry.id {
                if !kept.isEmpty {
                    kept[kept.count - 1].isSupersetWithNext = false
                }
            } else {
                kept.append(exercise)
            }
        }
        exercises = kept
    }

    /// Swaps an exercise, keeping the set count but blanking the
    /// sets (assistant-chosen): old weights/reps, effort ratings,
    /// and ticks belong to the old exercise and must not carry
    /// over. The exercise note is cleared for the same reason;
    /// the superset link is positional and is kept.
    private func handleSwapExercise(_ replacement: ExerciseEntry, at index: Int) {
        guard index < exercises.count else { swapExerciseIndex = nil; return }
        // Patch 206 (F178): never swap in an exercise already
        // in the workout (the sheet excludes them; this
        // guards every other caller).
        guard !exercises.enumerated().contains(where: { $0.offset != index && $0.element.exerciseId == replacement.id }) else {
            swapExerciseIndex = nil
            return
        }
        // Patch 295: in Review, tombstone the swapped-out
        // exercise (and clear any tombstone on the
        // replacement) durably before swapping — otherwise
        // the template merge re-appended the old exercise
        // on the next Review open. A failed save aborts
        // the swap with the workout untouched.
        if let session = existingSession {
            let swappedOutId = exercises[index].exerciseId
            var tombstones = session.removedExerciseIds.filter { $0 != replacement.id }
            if swappedOutId != replacement.id, !tombstones.contains(swappedOutId) {
                tombstones.append(swappedOutId)
            }
            session.removedExerciseIds = tombstones
            guard modelContext.platonSaveChecked() else {
                swapExerciseIndex = nil
                return
            }
        }
        exercises[index].exerciseId = replacement.id
        exercises[index].exerciseName = replacement.name
        let setCount = max(1, exercises[index].sets.count)
        exercises[index].sets = Array(repeating: LoggedSet(), count: setCount)
        exercises[index].note = nil
        swapExerciseIndex = nil
    }

    // MARK: - Live header (W-28/W-29)

    /// `.live-head` (W-28): eyebrow (`.wo-eyebrow`, 18/500
    /// muted) + session name (`.live-name`, 31/700, −0.02em) +
    /// Finish as the link-bg pill (`.live-finish`, L1546–1551:
    /// check-circle 17pt, gap 7, 11/18 padding, 46pt min-height,
    /// r99) in the
    /// same row. The pill reuses the shared link gradient + ink
    /// (the `.pop-start` fill) — it is NOT a `PlatonButtonStyle`
    /// composition, so no 52pt/700 stacking applies.
    /// Patch 182 (D-FINISH): the pill is state-driven — the
    /// FILLED link-gradient form (pre-178 values, restored
    /// verbatim) when every set is complete, the OUTLINED form
    /// (Patch 178) otherwise, including an empty workout. Same
    /// rule in Review mode: a recorded session's sets are all
    /// complete at seed, so the filled form is correct there
    /// too, and it reverts if a set is edited to incomplete.
    /// Patch 179 (D1): the philosopher mark in the live header —
    /// the round avatar + green presence dot next to Finish, as in
    /// the reference. Rendering mirrors the Dashboard header
    /// button exactly (44pt; Patch 636 wider crop A: 1.85× zoom,
    /// 50%/6% origin, hair/laurel no longer cropped; Patch 78
    /// glass-line ring + shadow; Patch 642 small header
    /// shadow, matching Dashboard). No top nudge here — this
    /// avatar sits in the live header row beside Finish, and
    /// Patch 636's 5pt drop is for the Dashboard avatar + gear
    /// pair at the safe-area top.
    /// The dot is a static presence indicator, not a live status.
    /// Tapping pushes the existing PhilosopherStubView; no Q&A
    /// functionality is added here.
    private var philosopherHeaderButton: some View {
        Button { showPhilosopher = true } label: {
            Group {
                if let uiImage = UIImage(named: "philosopher") {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .scaleEffect(1.85, anchor: UnitPoint(x: 0.5, y: 0.06))
                        .clipShape(Circle())
                } else {
                    Image(systemName: "scroll.fill")
                        .platonFont(PlatonType.title2)
                        .foregroundStyle(PlatonColor.accent)
                }
            }
            .frame(width: 44, height: 44)
            .overlay {
                Circle()
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            }
            .platonShadow(.header)
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(PlatonColor.volt)
                    .frame(width: 12, height: 12)
                    .overlay {
                        Circle()
                            .stroke(PlatonColor.sheetBg, lineWidth: 2)
                    }
                    .offset(x: 2, y: 2)
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Ask the philosopher")
        .frame(minWidth: 44, minHeight: 44)
    }

    private var liveNameHeader: some View {
        // Patch 178.2 (H1): the back chevron lives in-content,
        // leading, vertically centered on the header block
        // (reference dimensions shot: a bare chevron left of
        // "Today's Workout"). The tap action is IDENTICAL to
        // the old toolbar item's — `dismiss()` (Patch 183:
        // leaving never discards; the resumable snapshot
        // already persists the live state, and ending the
        // workout lives on the return bar's trash icon).
        // Glyph 22pt is a screenshot estimate (veto-flagged).
        HStack(alignment: .center, spacing: PlatonLayout.space4) {
            Button {
                // Patch 438: edited structure asks its scope
                // before leaving.
                if needsSaveScopeAsk {
                    pendingSaveScopeAction = 0
                    showSaveScopeDialog = true
                } else {
                    // Patch 238: back-save — flush the coalesced
                    // snapshot before leaving, so the return bar
                    // behind this cover reads the final state.
                    flushPersistInProgressState()
                    dismiss()
                }
            } label: {
                // Patch 206 (F229): sheet-top circle geometry.
                Image(systemName: "chevron.left")
                    .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                    // Patch 562: the whole 44pt frame is the
                    // hit target, like the shared top bar —
                    // without the content shape only the
                    // 31.5pt circle answered.
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Back")
            VStack(alignment: .leading, spacing: 0) {
                Text(liveEyebrow)
                    // Patch 206 (F229): sub medium muted eyebrow.
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                HStack(alignment: .center, spacing: PlatonLayout.space10) {
                    Text(workoutName)
                        // Patch 206 (F229): page-title token size
                        // + tracking (was a literal 31).
                        .platonFont(PlatonType.title, weight: .bold)
                        .tracking(PlatonType.trackingPageTitle)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, PlatonLayout.space2)
                philosopherHeaderButton
                Button { finish() } label: {
                    HStack(spacing: PlatonLayout.space7) {
                        Image(systemName: "checkmark.circle")
                            .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                        Text("Finish")
                    }
                    // Patch 206 (F229): platonPrimary geometry
                    // (body bold, 10v/20h, minHeight 44, capsule)
                    // without the full-width frame, which would
                    // squeeze the header title.
                    .platonFont(PlatonType.body, weight: .bold)
                    .padding(.vertical, PlatonLayout.space10)
                    .padding(.horizontal, PlatonLayout.margin)
                    .frame(minHeight: 44)
                    .background {
                        if isWorkoutComplete {
                            PlatonGradient.primaryButton
                        } else {
                            Color.clear
                        }
                    }
                    .foregroundStyle(isWorkoutComplete ? PlatonColor.buttonInk : PlatonColor.accent)
                    .clipShape(Capsule())
                    .overlay {
                        if !isWorkoutComplete {
                            Capsule().stroke(PlatonColor.accent, lineWidth: 1.5)
                        }
                    }
                }
                // Patch 572: one disabled dim — the style's.
                // The label carried its own too (0.45 x 0.45).
                .buttonStyle(PlatonPressOpacityStyle())
                .disabled(didFinish)
            }
            }
        }
    }

    private var liveEyebrow: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today's Workout" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
           calendar.isDate(tomorrow, inSameDayAs: date) {
            return "Tomorrow's Workout"
        }
        let dayLabel = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if existingSession != nil { return "Completed · \(dayLabel)" }
        return dayLabel
    }

    /// Patch 315: only the card that started the rest reads
    /// running; every other Rest pill stays normal.
    private func restFootState(for index: Int) -> LiveFootState {
        restRemaining != nil && restExerciseIndex == index ? .running : .normal
    }
    private func restFootState(forGroup indices: [Int]) -> LiveFootState {
        restRemaining != nil && restExerciseIndex.map(indices.contains) == true ? .running : .normal
    }

    // Patch 181: the Rest foot shows the picked duration
    // ("Rest: 1:30", reference shared footer). `restFootLabel`
    // is the ONE label for both the single-card feet and the
    // group foot, so the duration shows on singles too
    // (uniformity — PROMINENT veto flag: the reference shows
    // no single foot fully, so this is a judgment call).
    /// Patch 100 (N13): the per-card Rest button never
    /// shows the running time — the small bottom card
    /// (`restBarOverlay`) is the ONLY running-rest display.
    /// Patch 206 (W1-15): the dead finished state is gone;
    /// the button reads running or normal only.
    // Patch 703: per-exercise / per-pairing rest.
    private func canonicalRestId(_ index: Int) -> String {
        ExerciseLibrary.canonicalExerciseId(exercises[index].exerciseId)
    }
    private func savedRestSeconds(forExercise index: Int) -> Int {
        if let saved = profile?.exerciseRestSeconds[canonicalRestId(index)] {
            return saved
        }
        return profile?.restSecondsPreference ?? restSeconds
    }
    private func supersetPairKey(_ indices: [Int]) -> String {
        indices.map { canonicalRestId($0) }.sorted().joined(separator: "+")
    }
    private func savedSupersetRest(_ indices: [Int]) -> (between: Int, after: Int) {
        if let saved = profile?.supersetRestSeconds[supersetPairKey(indices)],
           saved.count == 2 {
            return (saved[0], saved[1])
        }
        // Mockup defaults: between 0:10, after = last
        // member's own rest.
        return (10, indices.last.map { savedRestSeconds(forExercise: $0) } ?? 90)
    }
    private func groupIndices(containing index: Int) -> [Int] {
        exerciseGroups.first { $0.contains(index) } ?? [index]
    }
    /// Auto-rest duration for a just-completed set:
    /// single = its own; superset non-last member =
    /// between; last member = after-superset.
    private func autoRestSeconds(forExercise index: Int) -> Int {
        let group = groupIndices(containing: index)
        guard group.count > 1 else { return savedRestSeconds(forExercise: index) }
        let pair = savedSupersetRest(group)
        return index == group.last ? pair.after : pair.between
    }
    private func restFootLabel(for index: Int) -> String {
        "Rest: \(mmssShort(savedRestSeconds(forExercise: index)))"
    }
    private func restFootLabel(forGroup indices: [Int]) -> String {
        let pair = savedSupersetRest(indices)
        return "Rest \(mmssShort(pair.between)) · \(mmssShort(pair.after))"
    }
    private func openRestPicker(forExercise index: Int) {
        closeLiveOverlays()
        restPickerExerciseIndex = index
        restPickerGroupIndices = nil
        restDraftSingle = snappedRestStep(savedRestSeconds(forExercise: index))
        showRestPicker = true
    }
    private func openRestPicker(forGroup indices: [Int]) {
        closeLiveOverlays()
        restPickerExerciseIndex = nil
        restPickerGroupIndices = indices
        restPickerSegment = 0
        let pair = savedSupersetRest(indices)
        restDraftBetween = snappedRestStep(pair.between)
        restDraftAfter = snappedRestStep(pair.after)
        showRestPicker = true
    }
    private func snappedRestStep(_ seconds: Int) -> Int {
        restSteps.min { abs($0 - seconds) < abs($1 - seconds) } ?? 90
    }

    private func mesocycleGuidance(profile: Profile) -> some View {
        // Phase uses the SCHEDULE DAY's date (`date`, M-20 rule):
        // reviewing a backdated session shows that date's phase,
        // while the Workout tab block uses today. Intentional,
        // documented at both sites.
        let currentPhase = currentMesoPhase()
        // `.meso-strip` titles, verbatim from the reference
        // strip renderer (W-40).
        let stripTitle: String = {
            switch currentPhase {
            case .deload: return "Mesocycle · Deload week"
            case .peak: return "Mesocycle · Week \(profile.mesocycleHardWeeks) of \(profile.mesocycleHardWeeks) · Peak"
            case .build(let week): return "Mesocycle · Week \(week) of \(profile.mesocycleHardWeeks) · Build"
            case .off: return "Mesocycle · Off"
            case nil: return "Mesocycle · Not started"
            }
        }()
        // Phase guidance, verbatim from the reference guidance
        // renderer (W-40). The no-start and off lines have no
        // quoted reference copy and are flagged in the fix log.
        let guidance: String = {
            // Patch 268: ramp weeks state their reps %.
            if let rampPct = mesocycleRampPct(profile: profile, phase: currentPhase, on: date) {
                var week = profile.mesocycleHardWeeks
                if case .build(let buildWeek) = currentPhase { week = buildWeek }
                let pct = Int((rampPct * 100).rounded())
                return currentPhase == .peak
                    ? "Ramp week \(week) of \(profile.mesocycleHardWeeks): reps \(pct)% + 1 rep — 0–2 in reserve."
                    : "Ramp week \(week) of \(profile.mesocycleHardWeeks): reps \(pct)%"
            }
            switch currentPhase {
            case nil:
                return "No mesocycle has started. Set a start date in Settings to see the current phase here."
            case .deload:
                // Patch 268: exact one line from settings.
                // Patch 268.1: no "Deload Week:" prefix —
                // the strip title already says it, and the
                // prefix wrapped "Reps: 60%" to line two.
                let percentages = profile.mesocyclePercentages(on: date)
                return deloadWeekSummary(
                    weightPct: percentages.deloadWeightPct,
                    setsPct: percentages.deloadSetsPct,
                    repsPct: percentages.deloadRepsPct)
            case .peak:
                // Patch 677: ramp-off peak asks usual + 1.
                return "Peak week: target is your usual plus 1 rep — 0–2 reps in reserve. Failure only on the last set of stable machine/isolation work — compounds stop with 1–2 reps left in the tank."
            case .build(let week) where week == 1:
                return "Week 1 of \(profile.mesocycleHardWeeks): leave 2–3 reps in reserve on every set."
            case .build(let week) where week == 2:
                return "Week 2 of \(profile.mesocycleHardWeeks): leave 1–2 reps in reserve on every set."
            case .build(let week):
                return "Week \(week) of \(profile.mesocycleHardWeeks): leave 0–1 reps in reserve — nearly to failure."
            case .off:
                return "This is not an active mesocycle week."
            }
        }()
        // Peak-week 1RM estimates live PER EXERCISE after the
        // set rows (`.amrap-note` / `.est`, W-42) — the old
        // strip-level estimates block is gone.
        return MesoStrip {
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text(stripTitle)
                    // Patch 178.2 (H3): title 14 → 18
                    // (`title3`, nearest token to the ~17–18pt
                    // reference estimate, veto-flagged).
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingRow)
                Text(guidance)
                    // Patch 178.2 (H3): guidance 14 → 16
                    // (`body`, the nearest token to the
                    // ~15–16pt reference estimate, veto-flagged).
                    .platonFont(PlatonType.body, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(2)
                    // Patch 268.1: the deload percentages
                    // line never wraps — it scales down a
                    // touch first. Other phases' longer
                    // guidance still wraps as before.
                    .lineLimit(currentPhase == .deload ? 1 : nil)
                    .minimumScaleFactor(currentPhase == .deload ? 0.75 : 1)
            }
        }
    }

    /// Starts (or restarts) the rest countdown. At zero the timer
    /// clears, a "Rest done" banner shows, and the phone gives one
    /// haptic tap — the countdown never ends silently. Never fires
    /// in Review mode (`existingSession != nil`): the rest row is
    /// hidden there too, and set completion guards the same way,
    /// so no rest path can fire while editing a recorded session.
    /// Patch 381: a local notification is scheduled for the
    /// deadline (see `resumeRestCountdown`), so completion
    /// also plays the default notification sound and reaches
    /// the Lock Screen; the banner + haptic remain.
    /// The countdown counts down to a persisted deadline (UH-6),
    /// so it survives pushes and backgrounding; the task only
    /// re-derives the remainder from that deadline.
    private func startRestCountdown(exerciseIndex: Int? = nil, secondsOverride: Int? = nil) {
        focusedSetField = nil
        guard existingSession == nil else { return }
        let duration = secondsOverride
            ?? exerciseIndex.map { autoRestSeconds(forExercise: $0) }
            ?? restSeconds
        // Patch 703: 0:00 = no rest. Auto between-
        // exercise rests pass silently; an explicit
        // Start now at 0:00 shows the done banner.
        guard duration > 0 else {
            if secondsOverride != nil {
                restExerciseName = exerciseIndex.flatMap {
                    exercises.indices.contains($0) ? exercises[$0].exerciseName : nil
                }
                restBannerVisible = true
                PlatonHaptics.success()
            }
            return
        }
        restDeadline = Date().addingTimeInterval(Double(duration))
        restRemaining = duration
        // A new rest hides any previous done banner. The
        // exercise name is the one that started THIS rest (the
        // effort-rated set's exercise, or nil for a
        // wheel-started rest) — it names the done banner's
        // subline when the rest finishes.
        restBannerVisible = false
        restExerciseName = exerciseIndex.flatMap {
            exercises.indices.contains($0) ? exercises[$0].exerciseName : nil
        }
        restExerciseIndex = exerciseIndex
        // Patch 315: banner names the NEXT set's exercise —
        // first incomplete set scanning forward from the one
        // just finished (same exercise while sets remain,
        // else the next exercise; nil when all complete).
        restNextExerciseName = nil
        if let exerciseIndex {
            for index in exerciseIndex..<exercises.count
            where exercises[index].sets.contains(where: { !$0.isComplete }) {
                restNextExerciseName = exercises[index].exerciseName
                break
            }
        }
        resumeRestCountdown()
        // Patch 195/251.1: mirror the full card into the rest
        // Live Activity (start ends any existing rest activity
        // first, so at most one is live). The deadline is the
        // single source of truth here and in the activity.
        // Patch 399: the extension is parked
        // (`isExtensionAvailable == false`), so building
        // the card state — synchronous thumbnail decode +
        // up to nine JPEG encodes — was pure waste on
        // every rest-starting tick. `end()` still runs so
        // stale-activity cleanup is kept;
        // state building returns with the extension.
        if RestLiveActivity.isExtensionAvailable, let deadline = restDeadline {
            let state = restActivityState(deadline: deadline, exerciseIndex: exerciseIndex)
            lastRestActivityState = state
            RestLiveActivity.start(state: state)
        } else {
            RestLiveActivity.end()
        }
    }

    /// Patch 251.1: build the Live Activity card state for a
    /// rest starting after `exerciseIndex` (nil = wheel-started
    /// rest: card names the first exercise with work left).
    /// Next set = first incomplete set of that exercise, else
    /// the next exercise with an incomplete set (superset
    /// rounds included: members are consecutive, so the scan
    /// naturally lands on the partner's next round). Weight/
    /// reps come from the set itself when entered, else the
    /// last completed set of the same exercise; when neither
    /// is known the parenthetical is omitted, never invented.
    private func restActivityState(deadline: Date, exerciseIndex: Int?) -> RestActivityAttributes.ContentState {
        let startIndex = exerciseIndex ?? 0
        var targetIndex: Int?
        var targetSetIndex: Int?
        if !exercises.isEmpty {
            for offset in 0..<exercises.count {
                let index = (startIndex + offset) % exercises.count
                if let setIndex = exercises[index].sets.firstIndex(where: { !$0.isComplete }) {
                    targetIndex = index
                    targetSetIndex = setIndex
                    break
                }
            }
        }
        guard let targetIndex, let targetSetIndex else {
            // Everything complete (or no exercises): card still
            // shows the workout + countdown, honestly labelled.
            return RestActivityAttributes.ContentState(
                deadline: deadline,
                workoutName: workoutName,
                workoutStart: startTime,
                exerciseTitle: restExerciseName ?? workoutName,
                nextSetText: "All sets complete",
                thumbnailData: nil
            )
        }
        let exercise = exercises[targetIndex]
        let set = exercise.sets[targetSetIndex]
        var weight = set.weight
        var reps = set.reps
        if weight <= 0 || reps <= 0,
           let last = exercise.sets.last(where: { $0.isComplete }) {
            if weight <= 0 { weight = last.weight }
            if reps <= 0 { reps = last.reps }
        }
        var nextSetText = "Next: Set \(targetSetIndex + 1) of \(exercise.sets.count)"
        if let seconds = set.seconds, seconds > 0 {
            nextSetText += " (\(mmssShort(Int(seconds))))"
        } else if weight > 0, reps > 0 {
            nextSetText += " (\(weight.cleanNumber) lbs × \(reps) rep\(reps == 1 ? "" : "s"))"
        } else if reps > 0 {
            nextSetText += " (\(reps) rep\(reps == 1 ? "" : "s"))"
        }
        return RestActivityAttributes.ContentState(
            deadline: deadline,
            workoutName: workoutName,
            workoutStart: startTime,
            exerciseTitle: supersetLetterPrefix(for: targetIndex) + exercise.exerciseName,
            nextSetText: nextSetText,
            thumbnailData: Self.restThumbnailData(exerciseId: exercise.exerciseId)
        )
    }

    /// Patch 251.1: "B: " when the exercise sits in a superset
    /// group (chain of `isSupersetWithNext`), else "". Letter
    /// is the member's position inside its group.
    private func supersetLetterPrefix(for index: Int) -> String {
        guard exercises.indices.contains(index) else { return "" }
        var groupStart = index
        while groupStart > 0, exercises[groupStart - 1].isSupersetWithNext {
            groupStart -= 1
        }
        var groupEnd = index
        while groupEnd < exercises.count - 1, exercises[groupEnd].isSupersetWithNext {
            groupEnd += 1
        }
        guard groupEnd > groupStart else { return "" }
        let letter = Character(UnicodeScalar(UInt8(65 + min(index - groupStart, 25))))
        return "\(letter): "
    }

    /// Patch 251.1: tiny JPEG for the card, shrunk until it
    /// fits the content-state budget (~4 KB total; thumbnail
    /// capped at 2,400 bytes). Nil when the exercise has no
    /// photo or no size fits — the widget then shows its
    /// glyph fallback instead of the request throwing.
    private static func restThumbnailData(exerciseId: String) -> Data? {
        guard let fileName = ThumbnailMap.imageName(forExerciseId: exerciseId) else { return nil }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext, subdirectory: "ExerciseThumbnails")
            ?? Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        for maxPixel in [112, 88, 64] {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true
            ] as CFDictionary) else { continue }
            let image = UIImage(cgImage: cg)
            for quality in [0.55, 0.4, 0.28] {
                if let data = image.jpegData(compressionQuality: quality),
                   data.count <= 2400 {
                    return data
                }
            }
        }
        return nil
    }

    /// (Re)starts the countdown task against the persisted
    /// deadline. Patch 238: the task no longer ticks
    /// `restRemaining` once a second — that @State write
    /// invalidated the whole live view every tick. The
    /// displayed remainder now derives from the deadline
    /// inside `RestCountdownText`'s TimelineView, and this
    /// task only sleeps until the deadline, then runs the
    /// unchanged finish branch (bar dismisses at 0:00,
    /// banner + haptic, Live Activity ends). The generation
    /// guard still stops a stale task (stopped, adjusted,
    /// restarted, cover dismissed) from finishing a newer
    /// countdown: a superseded task wakes at its old
    /// deadline, sees the generation moved, and does
    /// nothing. Backgrounding suspends the sleep exactly
    /// as it suspended the old tick loop;
    /// `restoreRestCountdownIfNeeded` on re-appear remains
    /// the correction path.
    private func resumeRestCountdown() {
        guard let deadline = restDeadline, existingSession == nil else { return }
        // Patch 381: (re)schedule the completion alert at this
        // deadline. This one call covers start, ±15/wheel
        // adjustments, Lock Screen card moves adopted on
        // re-appear, and ordinary resumes; the fixed request
        // identifier replaces any previous pending alert.
        RestTimerNotificationService.schedule(
            deadline: deadline,
            body: restNextExerciseName.map { "Next: \($0)" }
                ?? "Time for your next set"
        )
        // Patch 572: read the denied state each rest, so
        // the bar's note is current (never prompts).
        Task { @MainActor in
            restNotificationsDenied = await WeighInReminderService.notificationsDenied()
        }
        restGeneration += 1
        let generation = restGeneration
        Task {
            let interval = deadline.timeIntervalSinceNow
            if interval > 0 {
                try? await Task.sleep(nanoseconds: UInt64(min(interval, 2_592_000) * 1_000_000_000))
            }
            if restGeneration == generation {
                restRemaining = nil
                restDeadline = nil
                restExerciseIndex = nil
                // Patch 200: no persistent done state — the bar
                // dismisses at 0:00; the banner + haptic below
                // are the completion signal.
                restBannerVisible = true
                PlatonHaptics.success()
                // Patch 195: natural completion ends the rest
                // Live Activity — the island vanishes at 0:00
                // by design; there is no lingering "done"
                // state. The in-app done banner above is
                // unchanged.
                RestLiveActivity.end()
            }
        }
    }

    /// On re-appear (including return from a pushed sub-page):
    /// re-sync the displayed remainder from the deadline, finish
    /// the rest if the deadline passed while away, or restart
    /// the task against the deadline. Never fires in Review mode.
    private func restoreRestCountdownIfNeeded() {
        guard existingSession == nil else { return }
        // Patch 251.1: a -15/+15/SKIP tapped on the Lock
        // Screen card already moved/ended the activity;
        // adopt the same outcome here so bar and island agree.
        let pending = RestActivityPending.consume()
        if pending.skipped {
            // Patch 381: a Lock Screen skip cancels the alert too.
            RestTimerNotificationService.cancel()
            if restDeadline != nil {
                restGeneration += 1
                restRemaining = nil
                restDeadline = nil
                restExerciseIndex = nil
                restBannerVisible = false
            }
            return
        }
        if let pendingDeadline = pending.deadline, restDeadline != nil {
            restDeadline = pendingDeadline
            if var state = lastRestActivityState {
                state.deadline = pendingDeadline
                lastRestActivityState = state
            }
        } else if let pendingDeadline = pending.deadline,
                  pendingDeadline > Date(),
                  pendingDeadline.timeIntervalSinceNow <= 600 {
            // Patch 539: "+30 sec" tapped on the rest-done
            // banner while away — the in-app rest had already
            // finished, so there is no deadline to move; the
            // recorded one starts the bar again. The 10-minute
            // bound keeps a stale record from resurrecting a
            // rest long after the fact.
            restDeadline = pendingDeadline
            restRemaining = Int(ceil(pendingDeadline.timeIntervalSinceNow))
            restBannerVisible = false
        }
        guard let deadline = restDeadline else { return }
        let remaining = Int(ceil(deadline.timeIntervalSinceNow))
        if remaining <= 0 {
            // Patch 381: the scheduled alert should already
            // have delivered at the deadline; make sure no
            // pending copy can fire late, but keep the
            // delivered Lock Screen alert visible.
            RestTimerNotificationService.cancelPending()
            restGeneration += 1
            restRemaining = nil
            restDeadline = nil
            restExerciseIndex = nil
            // Patch 200: no persistent done state (see the
            // natural-completion branch above) — the bar
            // dismisses and only the banner shows.
            restBannerVisible = true
            // Patch 195: the deadline passed while away, so the
            // rest already finished — end the Live Activity
            // here, mirroring the natural-completion branch.
            RestLiveActivity.end()
        } else {
            restRemaining = remaining
            resumeRestCountdown()
        }
    }

    private func stopRestCountdown() {
        // Patch 381: SKIP / Stop timer cancels the scheduled
        // completion alert (adjust-to-zero reschedules an
        // immediate one right after calling this).
        RestTimerNotificationService.cancel()
        restGeneration += 1
        restRemaining = nil
        restDeadline = nil
        restExerciseIndex = nil
        restBannerVisible = false
        // Patch 195: stopping ends the rest Live Activity.
        // This one call covers SKIP, the rest-wheel "Stop
        // timer", and the adjust-to-zero path (which calls
        // this function, then shows the done banner —
        // Patch 200: no persistent done state is set).
        RestLiveActivity.end()
    }

    // MARK: - Rest overlays (W-38)

    /// `REST_STEPS` from the reference: 30…300 step 15 —
    /// identical to the values the old inline wheel used.
    private var restSteps: [Int] { [0, 5, 10, 15, 20, 25, 30] + Array(stride(from: 45, through: 300, by: 15)) }

    /// Patch 100 (N13): zero-padded `mm:ss` — "01:29",
    /// never "1:28". Used by the bottom rest card and the
    /// rest wheel; the running rest shows ONLY in the
    /// bottom card (see `restFootLabel`).

    /// Patch 178.2 (H9c/T2): the NON-padded sibling of
    /// `fmtRest` — "1:30", never "01:30". Used ONLY by the
    /// foot label (`restFootLabel`), the timed Previous cell,
    /// and the hold time cell, matching the reference "Rest:
    /// 1:30" convention. The running rest COUNTDOWN
    /// (`restBarOverlay`) and the rest wheel keep zero-padded
    /// `fmtRest` — the countdown in the shots reads "00:44" /
    /// "01:19" — so `fmtRest` itself is untouched.

    private func closeLiveOverlays() {
        // Patch 175: opening or closing an overlay ends typing
        // — the keypad never survives behind a menu, popover,
        // or dialog. No flow re-focuses after an overlay: every
        // caller is a tap or gesture away from the fields.
        focusedSetField = nil
        setTypeExerciseIndex = nil
        setTypeSetIndex = nil
        effortExerciseIndex = nil
        effortSetIndex = nil
        showRestPicker = false
        restPickerExerciseIndex = nil
        restPickerGroupIndices = nil
    }

    /// Adjusts the running countdown (the `.restbar`
    /// `−15`/`+15` controls, and Patch 206 W1-15 wheel
    /// changes). Adjusting past zero finishes the rest:
    /// Patch 200 — the bar dismisses at 0:00 and the done
    /// banner shows, with the same haptic as a natural
    /// finish. No running timer: no-op.
    private func adjustRest(by seconds: Int) {
        guard let deadline = restDeadline else { return }
        let newDeadline = deadline.addingTimeInterval(Double(seconds))
        if Int(ceil(newDeadline.timeIntervalSinceNow)) <= 0 {
            stopRestCountdown()
            // Patch 200: no persistent done state — the bar
            // dismisses at 0:00; the banner + haptic below
            // are the completion signal.
            restBannerVisible = true
            PlatonHaptics.success()
            // Patch 381: adjusting through zero is a timer
            // completion, so it gets the same sound/alert,
            // delivered immediately.
            RestTimerNotificationService.schedule(
                deadline: Date(),
                body: restNextExerciseName.map { "Next: \($0)" }
                    ?? "Time for your next set"
            )
        } else {
            restDeadline = newDeadline
            restRemaining = Int(ceil(newDeadline.timeIntervalSinceNow))
            // Patch 195/251.1: mirror the moved deadline into
            // the running Live Activity, card fields intact.
            if var state = lastRestActivityState {
                state.deadline = newDeadline
                lastRestActivityState = state
                RestLiveActivity.update(state: state)
            }
            // Patch 238: reschedule the finish task at the
            // moved deadline. The old tick loop captured the
            // ORIGINAL deadline, so ±15 and wheel changes
            // (Patch 206 W1-15) moved the displayed remainder
            // for one tick and then snapped back, finishing
            // at the unadjusted time; now the adjustment
            // actually moves the finish, as W1-15 intended.
            resumeRestCountdown()
        }
    }

    /// Rest wheel (W-38; Patch 568: a detent sheet,
    /// "Rest timer" / "Scroll to pick your rest") with the
    /// 200px `.rest-wheel` (surface-2, r16, 40px selection
    /// band, 40px items, top/bottom fade mask) and the
    /// `.pop-start` / `.pop-stop` actions. The wheel is a
    /// SwiftUI wheel Picker: the selected-row 18/700 treatment
    /// is not achievable on the native picker (all rows share
    /// one style), so rows render 16/600 faint + tabular and
    /// the selection band carries the state — device check.
    private var restPickerOverlay: some View {
        // Patch 703 (approved mockup v2): single sheet
        // saved per exercise everywhere; superset sheet
        // segmented Between exercises | After superset,
        // both timers belong to the pairing only.
        // Start now runs the draft once, Save remembers
        // (both segments) without starting.
        let isSuperset = restPickerGroupIndices != nil
        let singleName = restPickerExerciseIndex.flatMap {
            exercises.indices.contains($0) ? exercises[$0].exerciseName : nil
        } ?? "Exercise"
        return Color.clear.platonDialogHost()
            .platonPickerSheet(
                isPresented: Binding(
                    get: { showRestPicker && existingSession == nil },
                    set: { if !$0 { closeLiveOverlays() } }),
                title: isSuperset ? "Superset rest" : "Rest — \(singleName)",
                subtitle: isSuperset
                    ? (restPickerSegment == 0
                        ? "Rest after A, before B — inside the same round."
                        : "Rest after A and B are both done, before the next round.")
                    : "Saved for \(singleName) in every workout.",
                onClose: { closeLiveOverlays() }) {
                VStack(spacing: 0) {
                    if isSuperset {
                        Picker("Superset rest", selection: $restPickerSegment) {
                            Text("Between exercises").tag(0)
                            Text("After superset").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .padding(.bottom, PlatonLayout.space11)
                    }
                    ZStack {
                        Picker("Rest duration", selection: isSuperset
                            ? (restPickerSegment == 0 ? $restDraftBetween : $restDraftAfter)
                            : $restDraftSingle) {
                            ForEach(restSteps, id: \.self) { seconds in
                                Text(mmssPadded(seconds)).tag(seconds)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                        .platonFont(PlatonType.body, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .frame(height: 200)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.26),
                                    .init(color: .black, location: 0.74),
                                    .init(color: .clear, location: 1),
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .fill(PlatonColor.linkSoft)
                            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.glassLine, lineWidth: 1))
                            .frame(height: 40)
                            .padding(.horizontal, PlatonLayout.compactPadH)
                            .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                    HStack(spacing: PlatonLayout.gap) {
                        Button("Start now") {
                            let draft = isSuperset
                                ? (restPickerSegment == 0 ? restDraftBetween : restDraftAfter)
                                : restDraftSingle
                            let target = restPickerExerciseIndex
                                ?? restPickerGroupIndices?.first
                            closeLiveOverlays()
                            startRestCountdown(exerciseIndex: target, secondsOverride: draft)
                        }
                        .platonPopStart()
                        Button("Save") {
                            if let profile {
                                if let indices = restPickerGroupIndices {
                                    profile.saveSupersetRestSeconds(
                                        between: restDraftBetween,
                                        after: restDraftAfter,
                                        forPairKey: supersetPairKey(indices))
                                } else if let index = restPickerExerciseIndex,
                                          exercises.indices.contains(index) {
                                    profile.saveExerciseRestSeconds(
                                        restDraftSingle,
                                        forExerciseId: exercises[index].exerciseId)
                                }
                                modelContext.platonSaveChecked()
                            }
                            closeLiveOverlays()
                        }
                        .platonSecondary()
                    }
                    .padding(.top, PlatonLayout.space11)
                    if restRemaining != nil {
                        Button("Stop timer") {
                            closeLiveOverlays()
                            stopRestCountdown()
                        }
                        .platonDanger()
                        .padding(.top, PlatonLayout.space11)
                    }
                }
            }
    }

    /// `.restbar` (W-38): surface-solid, top glass-line border,
    /// 24pt top corners, padding 8/20/(8 + safe area), no
    /// grab handle (Patch 198), label 20/600, time 30/700
    /// tabular min-width 126, `−15`/`+15` adjust + SKIP in
    /// link 18/16. Shown ONLY while a countdown is running
    /// (Patch 200: the reference `finishRestBar` done state
    /// — label "Rest done", time "00:00", lingering until
    /// Skip or a new rest — is deliberately not kept; the
    /// bar dismisses at 0:00 and the done banner + haptic
    /// are the completion signal).
    @ViewBuilder
    private var restBarOverlay: some View {
        if existingSession == nil, restRemaining != nil {
            // W-19: the 8pt bottom padding gains the bottom
            // safe area (reference `.restbar`: `padding: 12px 20px
            // calc(18px + env(safe-area-inset-bottom))`, L1824–1833).
            GeometryReader { proxy in
                // Patch 176: the full-height positioning frame
                // lives on this outer (transparent) stack. The
                // bar below hugs its content, so the stretched
                // empty middle is gone; the bar is one timer
                // row tall, pinned to the bottom.
                VStack(spacing: 0) {
                    // Patch 315: no dim backdrop — the screen
                    // greyed out while resting (user video);
                    // content stays at full brightness.
                    Color.clear
                        .allowsHitTesting(false)
                    VStack(spacing: 0) {
                        HStack(spacing: PlatonLayout.space4) {
                            Text("Rest")
                                .platonFont(PlatonType.title2, weight: .bold)
                                .tracking(PlatonType.trackingSection)
                                .foregroundStyle(PlatonColor.text)
                            Spacer()
                            PlatonRepeatButton(action: { adjustRest(by: -15) }) {
                                Text("−15")
                                    .platonFont(PlatonType.title3, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Subtract 15 seconds")
                            // Patch 198: 30pt local size in this bar
                            // only — the shared PlatonType.timer
                            // token stays 38pt for any other use.
                            // Patch 238: the ticking text is the
                            // isolated `RestCountdownText` child
                            // (deadline-derived, TimelineView);
                            // the fallback keeps the old static
                            // text if no deadline is set.
                            Group {
                                if let restDeadline {
                                    RestCountdownText(deadline: restDeadline)
                                } else {
                                    Text(mmssPadded(restRemaining ?? 0))
                                }
                            }
                            .platonFont(PlatonType.hero, weight: .bold)
                            .monospacedDigit()
                            // Patch 206 (F230): ~84pt timer box
                            // (was 126).
                            .frame(minWidth: 84)
                            .foregroundStyle(PlatonColor.text)
                            // Patch 177: second spacer balances the
                            // first, so the time sits centered.
                            Spacer()
                            PlatonRepeatButton(action: { adjustRest(by: 15) }) {
                                Text("+15")
                                    .platonFont(PlatonType.title3, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Add 15 seconds")
                            Button("SKIP") { stopRestCountdown() }
                                .platonFont(PlatonType.body, weight: .semibold)
                                .tracking(PlatonType.trackingEyebrow)
                                .foregroundStyle(PlatonColor.accent)
                                .frame(minHeight: 44)
                        }
                        // Patch 572: notifications off means
                        // no rest sound and no Lock Screen
                        // alert — say so here, with the way
                        // back, instead of silent expiry.
                        if restNotificationsDenied {
                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Text("Notifications are off, so rest won't sound. Tap to open Settings.")
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                        }
                    }
                    // Patch 249: hug the row — 6pt above, and
                    // below only the home-indicator inset (the
                    // old 8 + inset left a blank white expanse
                    // under the timer row, Dec 15 screenshot).
                    .padding(.top, PlatonLayout.space6)
                    .padding(.horizontal, PlatonLayout.margin)
                    // Patch 274: proxy inset includes the KEYBOARD when up,
                    // but this overlay's bottom already sits at the keyboard's
                    // top edge (only the container region is ignored) —
                    // padding by the full inset double-counted it and
                    // floated the bar a keyboard-height above the keys,
                    // hiding the edited row in the gap. Cap at the
                    // home-indicator inset: flush above keyboard when
                    // typing, clear of the indicator when not.
                    // Patch 321: the ignored bottom container can
                    // report a zero inset, leaving the timer row
                    // clipped by the physical screen edge. Keep an
                    // 8pt floor so the row always sits a tiny bit
                    // clear, without floating it above the keyboard.
                    // Patch 380: Michael's Dec 20 screenshot still
                    // had the row crowding the home indicator, so
                    // add a further 16pt lift in every state. The
                    // card background still reaches the bottom
                    // edge; only the timer row moves up.
                    .padding(.bottom, max(min(proxy.safeAreaInsets.bottom, 34), 8) + 8)
                    .background(PlatonColor.surfaceSolid)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: PlatonLayout.radiusRow, topTrailingRadius: PlatonLayout.radiusRow, style: .continuous))
                    .overlay(alignment: .top) {
                        Rectangle().fill(PlatonColor.glassLine).frame(height: 1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            // Patch 249: the overlay was bounded by the bottom
            // safe area, so the bar floated 34pt above the
            // screen edge with workout content peeking out
            // underneath it (Dec 15 screenshot). Extend dim +
            // bar to the physical bottom edge; the bar's own
            // bottom padding (capped proxy inset with Patch
            // 321's 8pt floor above) keeps the timer row clear
            // of the screen edge.
            .ignoresSafeArea(.container, edges: .bottom)
            // Patch 395: also ignore the KEYBOARD safe area —
            // Michael, Dec 21: while typing a set value the
            // rest card rode up with the keyboard. The card
            // now stays pinned to the
            // physical bottom (behind the keyboard while
            // typing, revealed unchanged when it drops); the
            // countdown, sound, and Lock Screen alert run on
            // regardless.
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }

    /// `.rest-banner` (W-38): volt-45% border, r18, padding
    /// 15/16, 34px SOLID volt circle with a 17px volt-ink
    /// check, title 700/16 "Rest complete" + the subline
    /// ("Time for your next set" / "Time for your next
    /// {exercise} set"), 32px dismiss circle, and the
    /// reference shadow. The banner AUTO-HIDES 8s after it
    /// appears (`setTimeout(hideRestBanner, 8000)` in the
    /// reference); the X hides it early. Patch 200: the done
    /// bar dismisses at 0:00 instead of staying.
    @ViewBuilder
    private var restBannerOverlay: some View {
        if existingSession == nil, restBannerVisible {
            HStack(spacing: PlatonLayout.gap) {
                ZStack {
                    Circle().fill(PlatonColor.volt)
                    PlainCheckShape()
                        .stroke(PlatonColor.voltInk, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .frame(width: PlatonLayout.glyphChevron, height: PlatonLayout.glyphChevron)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text("Rest complete")
                        .platonFont(PlatonType.body, weight: .bold)
                    Text(restNextExerciseName.map { "Time for your next \($0) set" } ?? (restExerciseName == nil ? "Time for your next set" : "All sets complete"))
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                Button { restBannerVisible = false } label: {
                    Image(systemName: "xmark")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(width: 32, height: 32)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(Circle())
                        // Patch 295: 44pt hit target.
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Dismiss")
            }
            .padding(.vertical, PlatonLayout.cardPadV)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: 398)
            .background(PlatonColor.surfaceSolid)
            // Patch 206 (F230): one rest radius (the bar's
            // radiusRow) + the shared menu shadow.
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous).stroke(PlatonColor.volt.opacity(0.45), lineWidth: 1))
            .platonShadow(.menu)
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.top, PlatonLayout.space10)
            .onAppear {
                // Patch 572: VoiceOver hears rest complete —
                // the banner was visual only.
                PlatonFeedback.announce(
                    "Rest complete. "
                    + (restNextExerciseName.map { "Time for your next \($0) set." }
                       ?? "Time for your next set."))
            }
            .task(id: restBannerVisible) {
                // Reference auto-hide: the done banner hides
                // 8s after it appears; the X hides it early
                // (cancelling this task). Patch 200: the done
                // bar dismisses at 0:00 instead of staying.
                guard restBannerVisible else { return }
                do {
                    try await Task.sleep(nanoseconds: 8_000_000_000)
                } catch { return }
                restBannerVisible = false
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Exercise cards

    /// One exercise card: the item (header + body + foot)
    /// in a `PlatonCard`. A fully-completed exercise carries
    /// the 1px volt-45% border (W-30) at the card's 28pt
    /// radius.
    private func exerciseCard(index: Int, fingerprint: Int, dragHandle: HoldDragHandle? = nil) -> some View {
        let exercise = exercises[index]
        let isDone = isExerciseDone(exercise)
        // Patch 206 (F165): done border via the shared
        // highlighted card (was a radius-28 overlay literal).
        // Patch 537 (mockup A, slim table): tighter card
        // chrome — collapsed cards shortest, expanded a
        // touch slimmer; the old extra 2pt item padding is
        // gone. Mesocycle card untouched (Michael's call).
        let isCollapsed = collapsedExerciseIDs.contains(exercise.id)
        return PlatonCard(highlighted: isDone, verticalPadding: isCollapsed ? 6 : 8) {
            exerciseItem(index: index, groupLetter: nil, fingerprint: fingerprint, dragHandle: dragHandle)
        }
        // Patch 659 (729): reveal anchor (instance id) +
        // brief ring; regular-density card radius.
        .id(PlatonRevealAnchor.row(exercise.id))
        .platonRevealHighlight(
            newRowReveal.highlightedRowID == exercise.id,
            cornerRadius: PlatonLayout.radiusL)
    }

    /// One exercise inside a card: the header (thumbnail,
    /// name, badges, kebab + collapse chevron), the notes row
    /// (expanded-only, Patch 180: collapsed cards show header
    /// only), then — unless collapsed — the body and the
    /// foot. Single cards only since Patch 181: superset-group
    /// items render their headers + notes in
    /// `supersetGroupCard` and share one interleaved table +
    /// foot. `groupLetter` is nil for a single exercise; it
    /// drives the header letter badge and the set-chip
    /// suffixes in groups.
    private func exerciseItem(index: Int, groupLetter: String?, fingerprint: Int, dragHandle: HoldDragHandle? = nil) -> some View {
        let exercise = exercises[index]
        // Patch 180: group members have no individual collapse
        // — the group chevron controls the group (reference
        // group items show no per-item chevron, so a member
        // must never strand in a collapsed state with no way
        // to expand). Per-item collapse still applies to
        // singles.
        let isCollapsed = groupLetter == nil && collapsedExerciseIDs.contains(exercise.id)
        // Patch 537: stack spacing 6 -> 4 and NOTES moves
        // inline beside the target subline in the header
        // (expanded only, Patch 180's rule kept), so the
        // separate notes row no longer costs a full line.
        return VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            exerciseCardHeader(index: index, groupLetter: groupLetter, showNotes: !isCollapsed, fingerprint: fingerprint, dragHandle: dragHandle, onHeaderTap: groupLetter == nil ? { toggleExerciseCollapse(id: exercise.id) } : nil)
            if !isCollapsed {
                exerciseBody(index: index, groupLetter: groupLetter, fingerprint: fingerprint)
                exerciseFoot(index: index)
            }
        }
    }

    /// The `.lset-head` column row (W-33): margin-top 18 (the
    /// parent stack's 8 + 10 here), padding 0/10, muted
    /// 11/700 0.06em. Columns match the set rows: badge 32
    /// (44 in a superset group, Patch 178), Previous ≥60,
    /// LBS/REPS flex, EFFORT 52, delete 18. Shared by the
    /// single-card body and the superset shared table
    /// (Patch 181) so the two tables can never drift apart.
    /// Set-table column header (Patch 181: shared by single
    /// cards and the grouped table). Timed holds (Patch 185)
    /// get SET / PREVIOUS / TIME — no LBS/REPS/EFFORT
    /// columns, matching the timed row. The 44pt + 18pt
    /// trailing spacers mirror the play button and delete
    /// cell so TIME centers over its cell.
    private func setTableHeader(groupLetter: String?, timed: Bool = false) -> some View {
        // Patch 353: PREVIOUS widens 64 → 80 so heavy
        // previous sets never truncate, and the LBS/REPS
        // boxes match at 50pt each (were 52 / 40). The
        // flexible spacer between the weight and reps
        // groups is gone, so REPS pulls left next to LBS;
        // the one remaining spacer mirrors the set row
        // exactly and keeps EFFORT anchored right.
        // Patch 293.1: fixed narrow columns, arrow own column,
        // no delete column (delete lives in set-number dialog).
        HStack(spacing: PlatonLayout.space4) {
            Text("SET").frame(width: groupLetter == nil ? 28 : 40, alignment: .leading)
            // Patch 353.4: even gaps (user Dec 20, 2026,
            // reference screenshot: "look at their
            // spacing" / "yes, even gaps"). The fixed
            // 353.2/353.3 leading pads are gone; four
            // equal flexible spacers share the leftover
            // width between SET / PREVIOUS / LBS / REPS /
            // EFFORT, so every column gap matches at any
            // width (superset badge included — gaps just
            // shrink together). Timed holds keep the
            // 353.3 offset; TIME stays flexible.
            if !timed {
                Spacer(minLength: 0)
            }
            Text("PREVIOUS").lineLimit(1).fixedSize().frame(width: 80, alignment: .leading).padding(.leading, timed ? 10 : 0)
            if timed {
                Text("TIME").frame(maxWidth: .infinity, alignment: .center)
                Text("").frame(width: 40)
            } else {
                Spacer(minLength: 0)
                // Patch 320.3: one display-only suggestion
                // arrow directly right of each box. Weight
                // label follows units.
                Text(profile?.unitsWeight == .kilograms ? "KG" : "LBS").frame(width: 50, alignment: .center)
                // Patch 353.1: arrow slots 20 → 15 (user
                // Dec 20, 2026). The arrow stays attached
                // to its box inside the column group.
                Text("").frame(width: 15)
                Spacer(minLength: 0)
                Text("REPS").frame(width: 50, alignment: .center)
                Text("").frame(width: 15)
                Spacer(minLength: 0)
                // `span.r` (L1669 + JS L37131): right-aligned
                // with 4px right padding, inside the 52pt
                // column (padding applied BEFORE the frame
                // so the 4px sits inside the column).
                Text("EFFORT").lineLimit(1).fixedSize().frame(width: 40, alignment: .center)
            }
        }
        .platonFont(PlatonType.caption, weight: .bold)
        .tracking(PlatonType.trackingEyebrow)
        .foregroundStyle(PlatonColor.muted)
        .padding(.horizontal, PlatonLayout.compactPadH)
        // Patch 537: slimmer table head (10 -> 6).
        .padding(.top, PlatonLayout.space6)
    }

    /// The card body below the header: the `.lset-head` column
    /// row, the set rows, and (Peak week) the AMRAP notes after
    /// the sets. The notes row lives in `exerciseItem` above
    /// the body (Patch 178) and renders expanded-only
    /// (Patch 180: collapsed cards show header only). Muscle-percentage rows NEVER render here (W-17a,
    /// preview-only override): the `TargetMusclesView` that
    /// lived at the top of this body is removed. The
    /// per-exercise "Deload target:" text line is gone too: the
    /// deload badge in the header carries the same target (V-35).
    private func exerciseBody(index: Int, groupLetter: String?, fingerprint: Int) -> some View {
        let exercise = exercises[index]
        let previous = previousSets(for: exercise, fingerprint: fingerprint)

        return Group {
                setTableHeader(groupLetter: groupLetter, timed: isTimedHoldExercise(exercise))

                ForEach(exercise.sets.indices, id: \.self) { setIndex in
                    setRow(exerciseIndex: index, setIndex: setIndex, previous: previous, groupLetter: groupLetter, fingerprint: fingerprint)
                        .id(exercise.sets[setIndex].id.uuidString)
                }

                // (The "+ Add Set" button lives in the
                // per-card foot below the sets; the most recent
                // prior note is the NOTES button's text above.)

            amrapNotes(index: index)
        }
    }

    // MARK: - Remove set (Patch 382, swipe Patch 396)

    /// Whether a set carries anything worth confirming
    /// before deletion: a tick, weight, reps, a hold time,
    /// an effort rating, or a note. A blank set (the usual
    /// accidental "+ Add Set") deletes instantly.
    private func setHasData(_ set: LoggedSet) -> Bool {
        set.isComplete || set.weight != 0 || set.reps != 0
            || (set.seconds ?? 0) > 0 || set.effort != nil
            || !(set.note ?? "").isEmpty
    }

    /// Removes one set, dropping its running hold timer
    /// (Patch 185) and keyboard focus if it held either.
    private func removeSet(at exerciseIndex: Int, setIndex: Int) {
        guard exerciseIndex < exercises.count,
              setIndex < exercises[exerciseIndex].sets.count else { return }
        let removedId = exercises[exerciseIndex].sets[setIndex].id
        if holdTimerRun?.setId == removedId {
            holdTimerRun = nil
        }
        if focusedSetField?.hasPrefix(removedId.uuidString) == true {
            focusedSetField = nil
        }
        exercises[exerciseIndex].sets.remove(at: setIndex)
    }

    /// Patch 396: swipe-left Delete on a set row (Michael,
    /// Dec 21: removing a set "needs to be a swipe
    /// action" — the Patch 382 foot "−" pill went
    /// unnoticed). A single exercise deletes that exact
    /// set; a superset member deletes its whole ROUND —
    /// the set at the same position from every member —
    /// mirroring the shared "+ Add Set", so rounds never
    /// fall out of step. The last remaining set of an
    /// exercise is never removed (the exercise itself is
    /// removed from its menu instead). A set/round
    /// carrying data asks first via the existing delete
    /// dialog; a blank one goes instantly.
    private func requestRemoveSet(exerciseIndex: Int, setIndex: Int, groupIndices: [Int]?) {
        // Patch 536: the swipe was used — retire its tip.
        swipeSetDeleteTip.invalidate(reason: .actionPerformed)
        closeLiveOverlays()
        // Patch 674: a grouped exercise deletes its
        // ROUND even when the caller passed no group
        // (the set-type sheet did, and ragged the
        // group). The affected members are the ones
        // holding a set at this position; a ragged
        // tail round deletes from its holder alone,
        // and no holder may be left with zero sets.
        let effectiveGroup = groupIndices ?? (isInSupersetGroup(exerciseIndex)
            ? ExerciseReorder.addSetTargetIndices(
                linkedWithNext: exercises.map(\.isSupersetWithNext),
                at: exerciseIndex)
            : nil)
        if let effectiveGroup {
            guard let affected = ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: effectiveGroup,
                setCounts: exercises.map { $0.sets.count },
                position: setIndex) else { return }
            if affected.contains(where: { setHasData(exercises[$0].sets[setIndex]) }) {
                pendingDeleteExerciseIndex = nil
                pendingDeleteSetIndex = nil
                pendingDeleteGroupIndices = affected
                pendingDeleteGroupSetIndex = setIndex
                showDeleteSetAlert = true
            } else {
                for index in affected {
                    removeSet(at: index, setIndex: setIndex)
                }
            }
        } else {
            guard exerciseIndex < exercises.count,
                  exercises[exerciseIndex].sets.count > 1,
                  setIndex < exercises[exerciseIndex].sets.count else { return }
            if setHasData(exercises[exerciseIndex].sets[setIndex]) {
                pendingDeleteExerciseIndex = exerciseIndex
                pendingDeleteSetIndex = setIndex
                pendingDeleteGroupIndices = nil
                pendingDeleteGroupSetIndex = nil
                showDeleteSetAlert = true
            } else {
                removeSet(at: exerciseIndex, setIndex: setIndex)
            }
        }
    }

    /// Whether the swipe Delete is offered on this row:
    /// never on an exercise's last remaining set, and for
    /// a superset round never when a member would be left
    /// with none.
    private func canRemoveSet(exerciseIndex: Int, setIndex: Int, groupIndices: [Int]?) -> Bool {
        // Patch 674: same round rule as the delete
        // itself, via the one helper.
        let effectiveGroup = groupIndices ?? (isInSupersetGroup(exerciseIndex)
            ? ExerciseReorder.addSetTargetIndices(
                linkedWithNext: exercises.map(\.isSupersetWithNext),
                at: exerciseIndex)
            : nil)
        if let effectiveGroup {
            return ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: effectiveGroup,
                setCounts: exercises.map { $0.sets.count },
                position: setIndex) != nil
        }
        return exerciseIndex < exercises.count
            && exercises[exerciseIndex].sets.count > 1
    }

    /// `.live-foot` inside the card (W-39/W-41): gap 12,
    /// margin-top 16 (the parent stack's 8 + 8 here). Buttons
    /// flex 1 in the shared foot geometry (surface-2, line
    /// border, r18, 600/16, 14/10, 52pt, tabular); Rest
    /// carries the `.running` / `.finished` states and opens
    /// the rest wheel popup. Superset groups use the shared
    /// `groupSharedFoot` instead of this foot (Patch 181). No
    /// Rest button in Review mode.
    private func exerciseFoot(index: Int) -> some View {
        // Patch 178.2 (H9a): the thin full-width divider
        // between the set table and the footer buttons
        // (reference dimensions shot), with ~16pt below it;
        // the ~16pt above it is the parent stack gap plus
        // this 10pt top padding. Same divider in
        // `groupSharedFoot`. Divider size/spacing are
        // screenshot estimates (veto-flagged).
        // Patch 537: the last set row's hairline is the
        // divider now — no second rule, tighter top gap.
        // Buttons already stand at the 44pt floor.
        // Patch 652 (Michael, Dec 29, 2026): +8pt above
        // the footer — last set sat right on the line.
        // Same in `groupSharedFoot`; timed singles use
        // this foot, so they match.
        HStack(spacing: PlatonLayout.gap) {
            if existingSession == nil {
                Button {
                    openRestPicker(forExercise: index)
                } label: {
                    HStack(spacing: PlatonLayout.gapRow) {
                        Image(systemName: "timer")
                            .platonFont(PlatonType.title3)
                        Text(restFootLabel(for: index))
                    }
                }
                .buttonStyle(PlatonButtonStyle(isPrimary: restFootState(for: index) == .running))
            }
            // Patch 396: no foot "−" pill — removing a
            // set is the row's swipe-left Delete.
            Button("+ Add Set") {
                exercises[index].sets.append(LoggedSet())
            }
            .platonSecondary()
        }
        .padding(.top, PlatonLayout.space8 * 2)
    }

    /// A superset member's letter by position ("A" for the
    /// first item, "B" for the second, …, clamped to "Z").
    /// Patch 181 helper — the letters array previously lived
    /// inline in `supersetGroupCard`.
    private func supersetLetter(at position: Int) -> String {
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z"]
        // Patch 282 (W68): past Z continue AA, AB… instead of
        // every member reading "Z".
        return position < letters.count
            ? letters[position]
            : letters[(position / letters.count) - 1] + letters[position % letters.count]
    }

    /// The ONE shared set table of a superset group (Patch 181,
    /// reference): a single column header, then the members'
    /// sets interleaved round-robin by set position (1A, 1B,
    /// 2A, 2B), then each member's AMRAP/1RM notes. Sets stay
    /// stored per exercise — the interleave is render-time
    /// only; every row reuses `setRow` with its own exercise
    /// index, so Previous alignment, working numbers, effort
    /// circles, delete buttons, and keyboard focus behave
    /// exactly as in a single card. Ragged groups zip by
    /// position (A 3 sets, B 2 → 1A, 1B, 2A, 2B, 3A).
    /// Non-working sets interleave by position too — no rule
    /// is proven for them in the reference (veto-flagged).
    private func groupSetsTable(indices: [Int], fingerprint: Int) -> some View {
        // Previous sets are looked up per member ONCE — the
        // lookup walks past sessions, so it must not run per
        // row (it runs once per card in `exerciseBody`).
        let previousByMember = indices.map { previousSets(for: exercises[$0], fingerprint: fingerprint) }
        let letters = indices.indices.map { supersetLetter(at: $0) }
        let maxSets = indices.map { exercises[$0].sets.count }.max() ?? 0
        // Patch 178.2 (T3): the shared table stacks in its OWN
        // VStack at 6pt, so set-row gaps are a uniform 10pt
        // (6 + each row's 4pt top padding) exactly as in
        // single cards — the outer card VStack's 8pt used to
        // space the group's rows at 12pt. Member stacking and
        // the table/foot gaps still use the outer 8pt.
        return VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            // Patch 185: the shared header is the timed one
            // only when EVERY member is a hold; a mixed group
            // keeps the standard header and its hold rows
            // still render TIME cells (flagged in the
            // companion — no mixed group exists in the
            // current program data).
            setTableHeader(groupLetter: letters.first, timed: indices.allSatisfy { isTimedHoldExercise(exercises[$0]) })
            ForEach(0..<maxSets, id: \.self) { position in
                ForEach(indices.indices, id: \.self) { memberPosition in
                    let itemIndex = indices[memberPosition]
                    if position < exercises[itemIndex].sets.count {
                        setRow(exerciseIndex: itemIndex, setIndex: position, previous: previousByMember[memberPosition], groupLetter: letters[memberPosition], groupIndices: indices, fingerprint: fingerprint)
                                .id(exercises[itemIndex].sets[position].id.uuidString)
                    }
                }
            }
            ForEach(indices, id: \.self) { itemIndex in
                amrapNotes(index: itemIndex)
            }
        }
    }

    /// The ONE shared foot of a superset group (Patch 181,
    /// reference): Rest (picked duration, same wheel picker
    /// and countdown as a single card) + a single "+ Add Set"
    /// that appends one blank set to EVERY member — a full
    /// round (user decision D-ADD, Dec 11, 2026; each member
    /// gets the same blank `LoggedSet()` the per-item button
    /// appended, no new prefill). Replaces the old full-width
    /// `groupRestFoot` and the per-item Add Set buttons inside
    /// groups. The Rest button hides in Review mode, exactly
    /// as in `exerciseFoot`; Add Set stays available there,
    /// as the per-item buttons were.
    private func groupSharedFoot(indices: [Int]) -> some View {
        // Patch 178.2 (H9a): same table/footer divider as
        // `exerciseFoot` (reference dimensions shot). Divider
        // size/spacing are screenshot estimates (veto-flagged).
        // Patch 537: same slim foot as `exerciseFoot` —
        // last row hairline divides, tighter top gap.
        // Patch 652: same +8pt footer breathing room.
        HStack(spacing: PlatonLayout.gap) {
            if existingSession == nil {
                Button {
                    openRestPicker(forGroup: indices)
                } label: {
                    HStack(spacing: PlatonLayout.gapRow) {
                        Image(systemName: "timer")
                            .platonFont(PlatonType.title3)
                        Text(restFootLabel(forGroup: indices))
                    }
                }
                .buttonStyle(PlatonButtonStyle(isPrimary: restFootState(forGroup: indices) == .running))
            }
            // Patch 396: no foot "−" pill — removing a
            // round is any member row's swipe-left
            // Delete.
            Button("+ Add Set") {
                for index in indices {
                    exercises[index].sets.append(LoggedSet())
                }
            }
            .platonSecondary()
        }
        .padding(.top, PlatonLayout.space8 * 2)
    }

    /// A superset group card (W-45): one shared card for
    /// consecutive superset-linked exercises, with the
    /// `.lss-head` (`.ss-pill` + group collapse chevron), the
    /// items separated by dividers, one shared interleaved
    /// set table, and one shared foot (Patch 181).
    /// The per-exercise "Superset" chip stays gone — the
    /// group header is the only superset marker. A group with
    /// every exercise complete carries the volt border, like
    /// a completed single card.
    private func supersetGroupCard(indices: [Int], fingerprint: Int, dragHandle: HoldDragHandle? = nil) -> some View {
        let groupKey = exercises[indices[0]].id
        let isCollapsed = collapsedGroupIDs.contains(groupKey)
        let isDone = indices.allSatisfy { isExerciseDone(exercises[$0]) }
        // Patch 537: same slim chrome as single cards.
        return PlatonCard(highlighted: isDone, verticalPadding: isCollapsed ? 6 : 8) {
            VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                HStack(spacing: PlatonLayout.space7) {
                    // Patch 378: the SUPERSET pill itself toggles
                    // the group too — the bare chevron alone was
                    // undiscoverable (Michael, Dec 20: "There's
                    // no way" to collapse a superset).
                    Button {
                        toggleGroupCollapse(groupKey: groupKey, isCollapsed: isCollapsed)
                    } label: {
                    HStack(spacing: PlatonLayout.space7) {
                        Image(systemName: "link")
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.accent)
                        Text("SUPERSET")
                            // Patch 178.2 (H8): text 11 → 14
                            // (`sub`, nearest token to the
                            // ~14–15pt reference estimate) and
                            // — the fix that matters most — the
                            // SAME accent blue as the icon and
                            // border (was the lighter
                            // `linkLight`), so the pill reads
                            // uniform blue. Padding 4/9 → 6/12
                            // (~30–32pt tall, veto-flagged).
                            .platonFont(PlatonType.sub, weight: .bold)
                            .tracking(PlatonType.trackingEyebrow)
                            .foregroundStyle(PlatonColor.accent)
                            // Patch 674: pill label never
                            // wraps (header sweep).
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.vertical, PlatonLayout.space6)
                    .padding(.horizontal, PlatonLayout.margin)
                    .overlay(
                        Capsule()
                            .stroke(PlatonColor.accent, lineWidth: 1.5)
                    )
                    .contentShape(Capsule())
                    }
                    .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
                    .disabled(liveReorderDragging)
                    .accessibilityLabel(isCollapsed ? "Expand superset" : "Collapse superset")
                    Spacer()
                    collapseChevronButton(isCollapsed: isCollapsed) {
                        toggleGroupCollapse(groupKey: groupKey, isCollapsed: isCollapsed)
                    }
                }
                // Patch 618: whole SUPERSET header row
                // toggles, not just pill/chevron. Child
                // buttons keep their own taps; the
                // hold-drag recogniser cancels touches
                // on lift, so reorder never toggles.
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !liveReorderDragging else { return }
                    toggleGroupCollapse(groupKey: groupKey, isCollapsed: isCollapsed)
                }
                if !isCollapsed {
                    // Patch 181: member headers + notes only —
                    // the sets live in ONE shared interleaved
                    // table below (reference), with ONE shared
                    // foot. The per-item bodies/feet are gone;
                    // `exerciseItem` is singles-only now.
                    ForEach(indices, id: \.self) { itemIndex in
                        // Patch 178.2 (H10a): NO rule between
                        // expanded members — the reference shows
                        // a clean gap only, so the 1px divider
                        // that used to render before every
                        // non-first member is gone.
                        // Patch 178: the item's superset letter
                        // ("A" for the first item, "B" for the
                        // second, …) by position in the group
                        // (Patch 181: `supersetLetter(at:)`).
                        let letter = supersetLetter(at: indices.firstIndex(of: itemIndex) ?? 0)
                        // Patch 537: NOTES inline in the
                        // member header, as on singles.
                        exerciseCardHeader(index: itemIndex, groupLetter: letter, showNotes: true, fingerprint: fingerprint, dragHandle: dragHandle, onHeaderTap: { toggleGroupCollapse(groupKey: groupKey, isCollapsed: false) })
                    }
                    groupSetsTable(indices: indices, fingerprint: fingerprint)
                    groupSharedFoot(indices: indices)
                } else {
                    // Patch 180: a collapsed group shows every
                    // member's header-only variant (reference):
                    // thumbnail, name, DONE pill, kebab — no
                    // letter badge, notes row, or per-item
                    // chevron.
                    // Patch 178.2 (H10b): the collapsed members
                    // stack at ~18pt (reference collapsed crop
                    // estimate, veto-flagged) in their OWN
                    // VStack, so the expanded-member stacking
                    // (the outer VStack's 8pt) and the set-row
                    // gaps (T3) are untouched.
                    VStack(alignment: .leading, spacing: PlatonLayout.space8) {
                        ForEach(indices, id: \.self) { itemIndex in
                            exerciseCardHeader(index: itemIndex, groupLetter: nil, headerOnly: true, fingerprint: fingerprint, dragHandle: dragHandle, onHeaderTap: { toggleGroupCollapse(groupKey: groupKey, isCollapsed: true) })
                        }
                    }
                }
            }
        }
    }

    /// Patch 378: one toggle for the group chevron and the
    /// SUPERSET pill, so both surfaces fold/unfold identically.
    /// Patch 618: one toggle for a single card's
    /// chevron and whole header tap.
    private func toggleExerciseCollapse(id: UUID) {
        PlatonDisclosure.toggle {
            if collapsedExerciseIDs.contains(id) {
                collapsedExerciseIDs.remove(id)
            } else {
                collapsedExerciseIDs.insert(id)
            }
        }
    }

    private func toggleGroupCollapse(groupKey: UUID, isCollapsed: Bool) {
        // Patch 569 (#12): shared disclosure — sprang
        // already, now ticks like every expand/collapse.
        PlatonDisclosure.toggle {
            if isCollapsed {
                collapsedGroupIDs.remove(groupKey)
            } else {
                collapsedGroupIDs.insert(groupKey)
            }
        }
    }

    /// Collapse chevron (Patch 178): a BARE glyph, no circle
    /// chrome — the reference shows a plain chevron, and the
    /// governing `.live-iconbtn` circle rule does not apply to
    /// exercise/group headers. The 44pt frame keeps the tap
    /// target usable; only the visible chrome is gone.
    /// Patch 378: `.contentShape(Rectangle())` makes the whole
    /// 44pt frame tappable — without it only the glyph's own
    /// pixels took the tap, so near-misses did nothing and the
    /// superset read as uncollapsible. Singles share this
    /// button, so their chevrons get the same full target.
    private func collapseChevronButton(isCollapsed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .platonDisclosureChevron(expanded: !isCollapsed) // Patch 569 (#12)
                // Patch 206 (F221): shared chevron glyph size.
                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(PlatonColor.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
        .disabled(liveReorderDragging)
        .accessibilityLabel(isCollapsed ? "Expand" : "Collapse")
    }

    /// `.live-notes` (Patch 180): one pencil row directly under
    /// the exercise header, on EXPANDED cards only — collapsed
    /// cards show header only (reference). Expanded cards show
    /// the exercise's own note (else the most recent prior
    /// note); with no note the row is the pencil + "NOTES"
    /// label (reference dimensions shot: Seated Cable Row,
    /// chevron up, pencil + NOTES). No HISTORY hint — no shot
    /// shows it. Note storage/editing behaviour is unchanged
    /// — presentation only.
    private func exerciseNotesInline(index: Int, fingerprint: Int) -> some View {
        let exercise = exercises[index]
        let noteText = exercise.note ?? mostRecentNote(for: exercise, fingerprint: fingerprint)?.note
        // Patch 537 (mockup A): NOTES sits inline beside
        // the target subline (or DONE) instead of its own
        // row. Same tap, same history sheet; an existing
        // note shows its first line, truncated, in the
        // sub role so it matches the subline it rides on.
        // Patch 674: the label never wraps. Beside a long
        // ramp target the button was squeezed until
        // "NOTES" broke NO/TE/S down the card — the
        // target text carried fixedSize and won every
        // point. The pencil + label now hold their full
        // content width (fixedSize, one line, high
        // layout priority) and the target truncates
        // instead. An existing note still truncates to
        // one line; only the bare NOTES label is fixed.
        return Button {
            notesHistoryExercise = exercise
        } label: {
            HStack(spacing: PlatonLayout.space5) {
                Image(systemName: "pencil")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .fixedSize()
                if let noteText {
                    Text(noteText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("NOTES")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .tracking(PlatonType.trackingEyebrow)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .layoutPriority(noteText == nil ? 2 : 0)
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false)) // Patch 565: 564 drag-inert, no dim
        .disabled(liveReorderDragging)
        .accessibilityLabel(noteText != nil ? "Exercise notes. Open notes history." : "Notes. Open notes history.")
    }

    /// Peak-week AMRAP notes (W-42): after the set rows, the
    /// `.amrap-note` ("AMRAP — push for max reps on this last
    /// set.", effort-max 14% bg / 45% border, r12, 11/13
    /// padding, 700/14) renders in Peak week whenever the
    /// exercise has sets; the `.est` note ("Estimated 1RM:
    /// {value} lbs (Epley estimate — not a measured max)",
    /// link-soft bg / glass-line border, parenthetical muted
    /// 500) renders only when the LAST set is done with
    /// positive weight and reps, from that last set alone:
    /// `round(weight × (1 + reps/30))` — the JS formula
    /// directly, not the shared `estimated1RM` (whose reps≤1
    /// guard differs). "lb" matches the surrounding native
    /// strings; the reference `wUnit()` reads "lbs".
    @ViewBuilder
    private func amrapNotes(index: Int) -> some View {
        // Patch 185: no AMRAP line for timed holds — "push
        // for max reps" is nonsense for a hold (the same
        // rationale `isTimedHold` states in Overload.swift).
        if currentMesoPhase() == .peak, !exercises[index].sets.isEmpty,
           !isTimedHoldExercise(exercises[index]) {
            Text("Last set: 0–1 reps in reserve (failure only if stable machine/isolation).")
                .platonFont(PlatonType.sub, weight: .bold)
                .foregroundStyle(PlatonColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, PlatonLayout.space8)
                .padding(.horizontal, PlatonLayout.margin)
                .background(PlatonColor.effortMax.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.effortMax.opacity(0.45), lineWidth: 1))
            let lastSet = exercises[index].sets[exercises[index].sets.count - 1]
            if lastSet.isComplete, lastSet.weight > 0, lastSet.reps > 0 {
                // Shared Epley rule (Patch 93.4): the inline
                // formula overstated 1-rep sets (100 lb × 1 read
                // "Estimated 1RM: 103 lbs"); a 1-rep set's
                // estimate is the weight itself.
                let estimate = cappedInt(estimated1RM(weight: lastSet.weight, reps: lastSet.reps))
                // Patch 560: baseline HStack.
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("Estimated 1RM: \(estimate) lbs")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .foregroundStyle(PlatonColor.text)
                    Text(" (Epley estimate — not a measured max)")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, PlatonLayout.space8)
                .padding(.horizontal, PlatonLayout.margin)
                .background(PlatonColor.linkSoft)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.glassLine, lineWidth: 1))
            }
        }
    }

    private func setRow(exerciseIndex: Int, setIndex: Int, previous: [LoggedSet], groupLetter: String?, groupIndices: [Int]? = nil, fingerprint: Int) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        // Previous is aligned by set TYPE and position among
        // same-type sets, not by raw set index: a warmup first set
        // last time must not display as Previous for a working
        // first set this time, and an unticked first set last
        // time (already filtered out of `previous`) must not
        // shift every later Previous value up by one. The same
        // aligned set feeds the overload suggestion below.
        let sameTypePrevious = previous.filter { $0.type == set.type }
        let sameTypePosition = exercises[exerciseIndex].sets.prefix(setIndex).filter { $0.type == set.type }.count
        let previousSet = sameTypePosition < sameTypePrevious.count ? sameTypePrevious[sameTypePosition] : nil
        // Patch 185: timed holds carry no weight/reps math —
        // the 1RM/PR computation below is gated off for them
        // (a hold's "best" is its longest time, shown as
        // Previous, never a poundage PR).
        let isHold = isTimedHoldExercise(exercises[exerciseIndex])
        // Working-set numbers count WORKING sets only (W-33):
        // warmup/drop/deload sets show their letter, never a
        // number. The PR circle replaces the badge only on
        // the trophy set.
        let workingNumber: Int? = set.type == .working
            ? exercises[exerciseIndex].sets.prefix(setIndex).filter { $0.type == .working }.count + 1
            : nil
        // Patch 521: ONE PR trophy per exercise per session
        // (Patch 394), now under the both-count rule judged
        // against ALL earlier-days history, not the previous
        // session's estimated 1RM: prior 100x5, today 100x6
        // is a PR and 105x5 is also a PR; the trophy sits on
        // the heaviest PR set (then most reps, then
        // earliest), so identical PR sets still show exactly
        // one trophy (Michael, Dec 21: 95x8 twice vs previous
        // 95x7). Bodyweight reps at zero weight count.
        let trophy = isHold ? nil : livePRTrophyPosition(
            exerciseIndex: exerciseIndex, fingerprint: fingerprint)
        let isPR = trophy?.exerciseIndex == exerciseIndex
            && trophy?.setIndex == setIndex

        // Patch 386: the scaled target runs by week, not by
        // last session. The same exercise Monday and
        // Thursday reads the same ramp/deload target, and
        // the reps ghost follows that weekly target instead
        // of Monday's actual reps. Previous still shows
        // Monday; only the target/ghost are weekly. Warmup
        // and deload-type sets keep their previous ghost.
        let history = historyEntry(for: exercises[exerciseIndex], fingerprint: fingerprint)
        // Patch 512: the range Edit day prescribed for this
        // exercise (Bench 5-8) judges the live target and
        // overload arrow — not the library default (6-10).
        let prescribedRange = prescribedRepRange(exerciseIndex: exerciseIndex)
        let weeklyTargetReps: Int? = {
            guard set.type == .working || set.type == .drop
            else { return nil }
            return scaledRepTarget(
                entry: LiveExerciseLookup.entry(forId: exercises[exerciseIndex].exerciseId),
                history: history,
                prescribedRange: prescribedRange)?.target
        }()
        // Patch 512: deload weight ghost scales the USUAL
        // (pre-deload baseline) load, like the rep target —
        // never Monday's already-scaled deload weight again
        // on Thursday (100 -> 80 -> 64). Tap-Previous still
        // copies the Previous numbers exactly (Patch 501);
        // only this display ghost / effort-tick fill moves.
        // Patch 676: the scaled ghost rounds DOWN to the
        // equipment load step (95 at 80% ghosts 75, not
        // 76), and a ramp week after a deload ghosts the
        // usual load again instead of carrying Monday's
        // deload load into week 1.
        let ghostWeight: Double? = {
            guard let previousSet, previousSet.weight > 0 else { return nil }
            let previousWasDeload: Bool = {
                guard let previousDate = history.previousDate,
                      let profile, let start = profile.mesocycleStartDate
                else { return false }
                return phase(startDate: start, today: previousDate,
                      hardWeeks: profile.mesocycleHardWeeks,
                      deloadWeeks: profile.mesocycleDeloadWeeks,
                      extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) == .deload
            }()
            let baselineSetWeight: Double? = {
                guard let baselineSets = history.scaledBaselineSets else { return nil }
                let sameTypeBaseline = baselineSets.filter { $0.type == set.type }
                guard sameTypePosition < sameTypeBaseline.count,
                      sameTypeBaseline[sameTypePosition].weight > 0
                else { return nil }
                return sameTypeBaseline[sameTypePosition].weight
            }()
            if currentMesoPhase() == .deload {
                let pct = profile?.mesocyclePercentages(on: date).deloadWeightPct ?? 1
                let kind = LiveExerciseLookup.entry(
                    forId: exercises[exerciseIndex].exerciseId)
                    .map { equipmentKind(forEquipment: $0.equipment) } ?? .other
                if let baselineSetWeight {
                    return mesocycleDeloadGhostWeight(
                        usualWeight: baselineSetWeight, weightPct: pct, kind: kind)
                }
                // No baseline session to scale: if Previous
                // was itself performed in a deload week it
                // already carries the deload load — show it
                // as-is rather than compounding the
                // percentage a second time.
                if previousWasDeload { return previousSet.weight }
                return mesocycleDeloadGhostWeight(
                    usualWeight: previousSet.weight, weightPct: pct, kind: kind)
            }
            // Hard week after a deload (ramp on or off,
            // Patch 677): ghost the usual load the
            // baseline came from, never the deload load.
            if previousWasDeload, let baselineSetWeight,
               currentMesoPhase() != .deload,
               currentMesoPhase() != .off,
               currentMesoPhase() != nil {
                return baselineSetWeight
            }
            return previousSet.weight
        }()

        // Overload suggestion: this set's previous-session reps
        // against the researched default rep range. Nil inside the
        // range, for timed holds, for exercises with no range, once
        // the set is marked complete, or when either this set or
        // the previous set is a warmup/deload set.
        // Patch 246: live arrow guidance on every counting
        // set with a previous set — up (increase), down
        // (decrease), or repeat (same weight/reps). Driven by
        // previous performance + post-workout feedback; an
        // earlier set THIS session rated Easy/Max overrides
        // for the remaining sets, so guidance adapts live.
        // (The pre-start fatigueSuggestion is mesocycle-level
        // and untouched — different surface, no conflict.)
        let suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)? = {
            guard let previousSet, previousSet.reps > 0, previousSet.isComplete,
                  (previousSet.type == .working || previousSet.type == .drop),
                  (set.type == .working || set.type == .drop),
                  !set.isComplete,
                  let entry = LiveExerciseLookup.entry(forId: exercises[exerciseIndex].exerciseId),
                  // Patch 677: a 0-load previous set on a
                  // loaded exercise is not demonstrated;
                  // no arrow is judged from it.
                  !(exerciseRequiresLoad(entry) && previousSet.weight <= 0),
                  let range = prescribedRange ?? defaultRepRange(for: entry)
            else { return nil }
            let liveEffort = exercises[exerciseIndex].sets.prefix(setIndex)
                .last(where: { $0.isComplete && ($0.type == .working || $0.type == .drop) })?.effort
            let feedback: ExerciseFeedback? = switch liveEffort {
            case .easy: .tooEasy
            case .max: .tooHard
            case .ideal: .justRight
            case nil: history.feedback
            }
            // Patch 386: a ramp week never steps up from
            // last session (Monday must not raise Thursday);
            // with no progression suggestion the arrow target
            // is the weekly scaled target, not Monday's reps.
            // A too-hard step-down still wins over the target.
            // Patch 677: ramp-off hard weeks run on the
            // weekly usual too, so they take the same rule
            // — week 1 after a deload never steps up from
            // the deload's reduced reps.
            let isRampWeek = weeklyTargetReps != nil
            let result = progressionSuggestion(
                feedback: feedback,
                previousReps: previousSet.reps, repRange: range,
                kind: equipmentKind(forEquipment: entry.equipment), weight: previousSet.weight,
                isDeloadWeek: currentMesoPhase() == .deload,
                isRampWeek: isRampWeek)
                ?? (weight: previousSet.weight, reps: weeklyTargetReps ?? previousSet.reps)
            return (weight: result.weight, reps: result.reps, range: range, aboveRange: previousSet.reps > range.upperBound)
        }()

        // Row gap: `.lset` margin-top 12 — the parent stack's
        // 8 + 4 here. The suggestion caption row below the
        // sets is gone (E-2): the reference carries only the
        // row-level suggestion indicator, and the `suggestion`
        // computation above still feeds it.
        // Patch 396: swipe-left Delete on the row itself.
        // A superset member's swipe removes its whole
        // round; a single exercise's removes that set.
        return SwipeDeleteSetRow(
            canDelete: canRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex, groupIndices: groupIndices),
            deleteLabel: groupIndices == nil ? "Delete set" : "Delete round"
        ) {
            requestRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex, groupIndices: groupIndices)
        } content: {
            setRowGrid(exerciseIndex: exerciseIndex, setIndex: setIndex, previousSet: previousSet, workingNumber: workingNumber, isPR: isPR, suggestion: suggestion, ghostReps: weeklyTargetReps, ghostWeight: ghostWeight, groupLetter: groupLetter)
        }
        // Patch 537: no extra row top padding — flat rows
        // pitch at the stack spacing alone.
        // Patch 536: swipe-delete tip on the first
        // exercise's second set row only (the first
        // row carries the Previous tip), and only
        // while that row can really be swiped away.
        .platonTipAnchor(
            swipeSetDeleteTip,
            isActive: exerciseIndex == 0 && setIndex == 1
                && canRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex, groupIndices: groupIndices),
            arrowEdge: .top
        ) {
            swipeSetDeleteTip.invalidate(reason: .actionPerformed)
        }
    }


    // MARK: - Set-row grid (UH-8 / UM-24)

    /// Exercise-card header (W-31/W-32, Patch 178): 60×60
    /// thumbnail (`.live-thumb`), the name as a 19/600
    /// link-colored button opening the form guide
    /// (`.live-exname`, tracking −0.16pt), the rep-range
    /// subline (or the DONE pill when complete) plus the
    /// status-badge row, the superset letter badge in a group,
    /// a bare ⋮ button opening the bottom action menu, and —
    /// AFTER the kebab — the per-exercise collapse chevron (a
    /// second bare glyph). The old "Superset" chip and the
    /// Swap/Superset/Remove text buttons are gone: the menu
    /// owns those actions (W-32). A long name wraps (2 lines)
    /// without pushing the menu button off-screen.
    /// `headerOnly` (Patch 180) renders the collapsed-group
    /// member variant: thumbnail, name, DONE pill, kebab —
    /// no letter badge, badge row, notes row, or per-item
    /// chevron (reference collapsed-group crop).
    private func exerciseCardHeader(index: Int, groupLetter: String?, headerOnly: Bool = false, showNotes: Bool = false, fingerprint: Int, dragHandle: HoldDragHandle? = nil, onHeaderTap: (() -> Void)? = nil) -> some View {
        let exercise = exercises[index]
        let entry = LiveExerciseLookup.entry(forId: exercise.exerciseId)
        let history = historyEntry(for: exercise, fingerprint: fingerprint)
        let previous = history.previous
        let isDone = isExerciseDone(exercise)
        let targetSubline = repRangeSubline(
            for: exercise, entry: entry, previous: previous,
            history: history,
            prescribedRange: prescribedRepRange(exerciseIndex: index))
        // Patch 379: an expanded superset member keeps its
        // ramp/deload/target line after completion. Before,
        // DONE replaced that line, so the target disappeared
        // from both members as soon as the superset was done
        // (Michael, Dec 20). Singles and collapsed header-only
        // members keep their existing DONE-only presentation.
        let showsTargetSubline = targetSubline != nil
            && (!isDone || (groupLetter != nil && !headerOnly))
        // Patch 397: PR rides beside DONE on the same row
        // instead of the badge row below it, so a PR card is
        // exactly as tall as a DONE-only card (Michael,
        // Dec 21). The remaining badges (PEAK WEEK) keep
        // the row below.
        let badgeSpecs = liveBadgeSpecs(index: index, fingerprint: fingerprint)
        let prBadge = badgeSpecs.first { $0.style == .pr }
        // Patch 537: collapsed headers carry a smaller
        // thumbnail so collapsed cards stand shorter;
        // expanded keeps 46.
        let isCollapsedSingle = groupLetter == nil && !headerOnly
            && collapsedExerciseIDs.contains(exercise.id)
        // Patch 674 header sweep: thumbnail, letter
        // badge, kebab, and chevron hold their fixed
        // widths (layoutPriority 1); the name/subline
        // stack between them is the only flexible part,
        // so a long name or ramp target truncates/wraps
        // there instead of squeezing a control or the
        // NOTES label.
        return HStack(alignment: .top, spacing: PlatonLayout.gap) {
            // Patch 699: the drag area is the whole pill
            // except its controls — thumbnail + name stack
            // (middle included) hold-drag; the letter
            // badge, kebab, and chevron sit outside it.
            HStack(alignment: .top, spacing: PlatonLayout.gap) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: (headerOnly || isCollapsedSingle) ? 40 : 46)
                .layoutPriority(1)
            // Patch 178.2 (H4): name/subline gap 5 → 7pt (the
            // ~6–8pt reference estimate, veto-flagged).
            VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                // Patch 699: name is plain text, not a
                // Button — a Button across the middle of
                // the pill competed with the hold-drag
                // recogniser, so only the left side lifted
                // (Michael, Dec 30). Patch 709: the name
                // carries NO tap gesture of its own — its
                // old tap returned early whenever a header
                // toggle existed, but as the child gesture
                // it still swallowed the tap, so the
                // middle of the header never toggled. The
                // header tap below (Patch 618) now answers
                // across the whole header, name included.
                // Form guide stays on the kebab menu.
                Text(exercise.exerciseName)
                        // Patch 206 (F229): title3 bold, text ink.
                        // No "per side" qualifier — no data
                        // source for it (see `repRangeSubline`).
                        .platonFont(PlatonType.title3, weight: .bold)
                        .tracking(PlatonType.trackingCardTitle)
                        .foregroundStyle(PlatonColor.text)
                        // Patch 295: long names wrap to two
                        // lines (the header comment's rule)
                        // instead of truncating at one.
                        // Patch 674: past two lines the
                        // tail truncates — the name block
                        // is the header's flexible part,
                        // never the controls beside it.
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                // Patch 178: the rep range is a gray subline
                // under the name (reference); a fully-completed
                // exercise shows the DONE pill in the subline's
                // place instead. Patch 379 keeps both lines on
                // expanded superset members (target first, DONE
                // below it). Patch 397: PR sits beside DONE;
                // PEAK WEEK stays in the badge row below.
                if showsTargetSubline, let targetSubline {
                    // Patch 537: NOTES inline beside the
                    // ramp/target subline (mockup A).
                    // Patch 674: the target is the
                    // flexible text now — one line,
                    // tail-truncated. Its old fixedSize
                    // claimed its full width first and
                    // squeezed NOTES into NO/TE/S.
                    HStack(spacing: PlatonLayout.gapRow) {
                        Text(targetSubline)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(0)
                        if showNotes {
                            exerciseNotesInline(index: index, fingerprint: fingerprint)
                        }
                        Spacer(minLength: 0)
                    }
                } else if showNotes && !isDone {
                    exerciseNotesInline(index: index, fingerprint: fingerprint)
                }
                if isDone {
                    HStack(spacing: PlatonLayout.space7) {
                        liveBadgeChip(spec: LiveBadgeSpec(text: "DONE", style: .done))
                        if let prBadge {
                            liveBadgeChip(spec: prBadge)
                        }
                        // Patch 537: no target subline on a
                        // done single — NOTES rides the DONE
                        // row instead of its own line.
                        if showNotes && !showsTargetSubline {
                            exerciseNotesInline(index: index, fingerprint: fingerprint)
                        }
                    }
                }
                // Patch 180: no badge row in header-only mode
                // (collapsed group members — reference).
                // Patch 397: PR already rode beside DONE
                // above, so only the other badges render here.
                if !headerOnly {
                    liveBadges(specs: badgeSpecs.filter { $0.style != .pr })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(dragHandle ?? HoldDragHandle(gesture: nil))
            // Patch 178: superset letter badge — a blue
            // rounded square at the header's trailing edge.
            // Single exercises carry no badge. Patch 180:
            // hidden in header-only mode (collapsed group
            // members show no badge — reference), and a ~7pt
            // top offset centers the badge on the name block
            // (reference); size, color, and letter unchanged.
            if let groupLetter, !headerOnly {
                Text(groupLetter)
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.buttonInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                    .background(PlatonColor.accent)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                    .padding(.top, PlatonLayout.space7)
                    .layoutPriority(1)
            }
            // Patch 563 (Apple-feel #8): native Menu on the
            // kebab. The simultaneous tap keeps Patch 175's
            // rule — opening the menu ends typing and closes
            // any other live overlay first.
            liveMenu(index: index)
                .simultaneousGesture(TapGesture().onEnded { closeLiveOverlays() })
                .accessibilityLabel("Exercise options")
                .layoutPriority(1)
            // Patch 180: no per-item chevron inside groups —
            // reference group items show a kebab but no
            // chevron; only the group-level chevron controls
            // the group. Per-item collapse still applies to
            // singles (and never to header-only variants).
            if groupLetter == nil && !headerOnly {
                collapseChevronButton(isCollapsed: collapsedExerciseIDs.contains(exercise.id)) {
                    toggleExerciseCollapse(id: exercise.id)
                }
                .accessibilityLabel(collapsedExerciseIDs.contains(exercise.id) ? "Expand exercise" : "Collapse exercise")
                .layoutPriority(1)
            }
        }
        // Patch 618: tapping anywhere on the header
        // (thumbnail, name, subline, badges, empty
        // space) toggles expand/collapse, not just
        // the chevron. Child buttons — kebab menu,
        // NOTES, chevron — keep their own taps and
        // win over this gesture; body inputs are
        // outside the header and never toggle.
        // Scroll drags cancel the tap, and the
        // hold-drag recogniser cancels touches on
        // lift (Patch 585), so reorder/long-press
        // never toggle on release.
        .contentShape(Rectangle())
        .onTapGesture {
            guard !liveReorderDragging, let onHeaderTap else { return }
            onHeaderTap()
        }
        // Patch 699: hold rearranges (drag area above,
        // whole pill except kebab/chevron); kebab holds
        // options. Set fields below never start a drag.
        .accessibilityActions {
            Button("Move exercise up") { _ = stepLiveExercise(at: index, direction: -1) }
            Button("Move exercise down") { _ = stepLiveExercise(at: index, direction: 1) }
        }
    }

    private func liveBadges(specs: [LiveBadgeSpec]) -> some View {
        return Group {
            if !specs.isEmpty {
                BadgeFlow(spacing: PlatonLayout.space7) {
                    ForEach(specs) { spec in
                        liveBadgeChip(spec: spec)
                    }
                }
            }
        }
    }

    /// Patch 206 (F228): status badge as the shared chip
    /// (soft kind; DONE carries a check, PR its trophy).
    private func liveBadgeChip(spec: LiveBadgeSpec) -> some View {
        let color: Color = switch spec.style {
        case .range: PlatonColor.muted
        case .deload: PlatonColor.aqua
        case .peak: PlatonColor.effortMax
        case .done: PlatonColor.volt
        case .pr: PlatonColor.amber
        }
        // Patch 674: a header chip holds its full width
        // — beside DONE/PR, NOTES truncates/wraps
        // nothing; in the badge flow the whole chip
        // wraps to the next line instead of shrinking.
        return PlatonChip(
            text: spec.text,
            color: color,
            uppercase: true,
            systemImage: spec.style == .done ? "checkmark" : spec.systemImage,
            kind: spec.style == .range ? .plain : .soft
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Patch 512: the rep range prescribed for this live
    /// exercise in the program/accessory rows it came
    /// from (Edit day Bench 5-8), matched by canonical id
    /// and occurrence among same-exercise rows. Nil when
    /// the exercise is not in those rows (added live,
    /// day-only builder/addition rows — their range is
    /// not carried into the live seed) — callers then use
    /// the library default exactly as before.
    private func prescribedRepRange(exerciseIndex: Int) -> ClosedRange<Int>? {
        guard exercises.indices.contains(exerciseIndex),
              let rows = programRowsForSaveScope else { return nil }
        let canonicalId = ExerciseLibrary.canonicalExerciseId(
            exercises[exerciseIndex].exerciseId)
        let occurrence = exercises.prefix(exerciseIndex).filter {
            ExerciseLibrary.canonicalExerciseId($0.exerciseId) == canonicalId
        }.count
        let matching = rows.filter {
            ExerciseLibrary.canonicalExerciseId($0.exerciseId) == canonicalId
        }
        guard occurrence < matching.count else { return nil }
        let row = matching[occurrence]
        guard row.repRangeLower > 0,
              row.repRangeUpper >= row.repRangeLower else { return nil }
        return row.repRangeLower...row.repRangeUpper
    }

    /// Patch 386: the weekly scaled target (ramp,
    /// ramp-off hard week, or deload), or nil in an
    /// ordinary week. All scale
    /// the baseline usual, never last time: ramp anchors
    /// before the cycle started and deload anchors
    /// before the current deload week started (see
    /// `historyEntry`), so training the same exercise
    /// twice in one week — Monday and Thursday — reads
    /// the same target both days. Monday's performance
    /// cannot raise, lower, or re-scale Thursday's. With
    /// no qualifying baseline the range midpoint scales.
    /// Patch 676: the usual is expressed at the load
    /// actually being lifted (a weight change adjusts
    /// the reps), clamped to range top + 2, and the
    /// final target clamps to range top + 3.
    private func scaledRepTarget(
        entry: ExerciseEntry?, history: LiveHistoryCache.Entry,
        prescribedRange: ClosedRange<Int>? = nil
    ) -> (label: String, target: Int)? {
        // Patch 512: prescribed range wins over the library
        // default; either alone is enough for a target.
        guard let profile,
              let range = prescribedRange ?? entry.flatMap({ defaultRepRange(for: $0) })
        else { return nil }
        // Patch 501.1: named mesoPhase, not phase — a local
        // `phase` shadows the global phase(startDate:today:)
        // function called below (compile error Dec 24, 2026).
        let mesoPhase = currentMesoPhase()
        let baseline: Int? = history.scaledBaselineBestReps.map { reps in
            let adjusted = mesocycleLoadAdjustedReps(
                reps: reps,
                fromWeight: history.scaledBaselineWeight ?? 0,
                toWeight: history.scaledBaselineReferenceWeight ?? 0)
            return min(adjusted, range.upperBound + 2)
        }
        // Patch 500/649: demonstrated performance this
        // cycle caps/re-anchors the scaled target (see
        // `mesocycleRampTargetAdjusted`) — every session,
        // best earlier week wins, not only the latest.
        if mesoPhase == .deload {
            let raw = singleRepTarget(
                baselineBestReps: baseline, repRange: range,
                repsPct: profile.mesocyclePercentages(on: date).deloadRepsPct)
            return ("Deload", mesocycleRangeClampedTarget(
                mesocycleDeloadTargetAdjusted(
                    rawTarget: raw, demonstrated: history.demonstratedSessions,
                    repRange: range,
                    deloadRepsPct: profile.mesocyclePercentages(on: date).deloadRepsPct,
                    baselineWeight: history.scaledBaselineReferenceWeight),
                repRange: range))
        }
        if let rampPct = mesocycleRampPct(
            profile: profile, phase: mesoPhase, on: date) {
            // Patch 420: ramp-end/peak target = baseline + 1
            // rep overload term, so following targets
            // progresses cycle to cycle.
            let raw = singleRepTarget(
                baselineBestReps: baseline, repRange: range, repsPct: rampPct,
                overloadReps: rampPct >= 0.999 ? 1 : 0)
            return ("Ramp", mesocycleRampTargetAdjusted(
                rawTarget: raw,
                baselineBestReps: baseline,
                demonstrated: history.demonstratedSessions,
                currentRepsPct: rampPct,
                baselineWeight: history.scaledBaselineReferenceWeight,
                repRange: range))
        }
        // Patch 677: ramp-off hard weeks ask the usual
        // (peak usual + 1) from the same weekly baseline,
        // so the deload's reduced reps never carry into
        // the next cycle and stall there.
        if mesoPhase == .peak {
            return ("Peak", mesocycleHardWeekTarget(
                baselineBestReps: baseline, repRange: range,
                isPeak: true,
                demonstrated: history.demonstratedSessions,
                baselineWeight: history.scaledBaselineReferenceWeight))
        }
        if let mesoPhase, case .build = mesoPhase {
            return ("Usual", mesocycleHardWeekTarget(
                baselineBestReps: baseline, repRange: range,
                isPeak: false,
                demonstrated: history.demonstratedSessions,
                baselineWeight: history.scaledBaselineReferenceWeight))
        }
        return nil
    }

    /// The target subline under the exercise name (Patch
    /// 268 — a SINGLE rep number, never a range; user Dec
    /// 16, 2026). Ramp/deload read the weekly scaled
    /// target above; ordinary weeks repeat the top
    /// completed working set last time (Patch 676: never
    /// a drop set; midpoint without history). Nil for
    /// exercises with no rep range (timed holds, cardio,
    /// functional, recovery).
    private func repRangeSubline(for exercise: LoggedExercise, entry: ExerciseEntry?, previous: [LoggedSet], history: LiveHistoryCache.Entry, prescribedRange: ClosedRange<Int>? = nil) -> String? {
        guard let range = prescribedRange ?? entry.flatMap({ defaultRepRange(for: $0) }) else { return nil }
        if let scaled = scaledRepTarget(
            entry: entry, history: history,
            prescribedRange: prescribedRange) {
            // Patch 268.2 (user Dec 16, 2026): no trailing
            // weight/% clause — it truncated to "· 100..."
            // on the card. The strip above already states
            // the week's percentages.
            return "\(scaled.label) target: \(scaled.target) rep\(scaled.target == 1 ? "" : "s")"
        }
        let previousBest = mesocycleTopSet(previous.map {
            MesocycleSetPerformance(
                weight: $0.weight, reps: $0.reps,
                type: $0.type, isComplete: $0.isComplete)
        }, requiresLoad: exerciseRequiresLoad(entry))?.reps
        let target = singleRepTarget(
            baselineBestReps: previousBest, repRange: range, repsPct: 1)
        return "Target: \(target) rep\(target == 1 ? "" : "s")"
    }

    /// Status badge specs (Patch 178; shared chips since
    /// Patch 206 F228): peak
    /// and PR. The range/deload text moved to the rep-range
    /// subline and DONE moved to the subline slot, so neither
    /// renders in the badge row anymore.
    private func liveBadgeSpecs(index: Int, fingerprint: Int) -> [LiveBadgeSpec] {
        var specs: [LiveBadgeSpec] = []
        if currentMesoPhase() == .peak {
            specs.append(LiveBadgeSpec(text: "PEAK WEEK — 0–2 RIR", style: .peak))
        }
        let exercise = exercises[index]
        let isDone = isExerciseDone(exercise)
        // Patch 185: no PR badge for timed holds — a hold's
        // best is its longest time, never a poundage PR.
        // Patch 521: the badge follows the set trophy (the
        // both-count rule against earlier-days history),
        // on the card that carries it, once the card is
        // done — the same timing as before.
        if isDone, !isTimedHoldExercise(exercise),
           livePRTrophyPosition(exerciseIndex: index, fingerprint: fingerprint)?
               .exerciseIndex == index {
            specs.append(LiveBadgeSpec(text: "PR", style: .pr, systemImage: "trophy.fill"))
        }
        return specs
    }

    /// The mesocycle phase for the SCHEDULE DAY's date (M-20
    /// rule), shared by the guidance strip and the card badges.
    private func currentMesoPhase() -> CyclePhase? {
        guard let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate else { return nil }
        return phase(startDate: start, today: date, hardWeeks: profile.mesocycleHardWeeks, deloadWeeks: profile.mesocycleDeloadWeeks, extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
    }

    /// One set row (W-33/W-34/W-37, Patch 178): the `.lset`
    /// container (r18, 8/10 padding, 60pt min-height, volt 13%
    /// when done) with the reference columns in order — 32×40
    /// well badge (44 wide with a superset letter, or the 40px
    /// PR circle), Previous, LBS, REPS, the suggestion
    /// indicator when one applies, the 38px effort circle, and
    /// the 18px delete. Column widths are fixed frames, so rows align without a Grid
    /// and the single-row form fits at every Dynamic Type size
    /// (the old `ViewThatFits` two-variant grid is retired:
    /// fixed frames cannot overflow the way the proportional
    /// Grid could). The separate checkmark column and the
    /// effort chip are gone: the effort circle IS the
    /// completion control, exactly as in the reference — a
    /// set is completed by rating its effort (see
    /// `applyEffort`), and the tick-only path is removed with
    /// the checkmark. This is a deliberate behaviour change
    /// toward the reference; it is flagged in the fix log.
    private func setRowGrid(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?, workingNumber: Int?, isPR: Bool, suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)?, ghostReps: Int? = nil, ghostWeight: Double? = nil, groupLetter: String?) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        let isDone = set.isComplete
        let isMutedType = set.type == .warmup || set.type == .deload
        // Patch 185: timed holds branch the row below (play
        // button + time cell instead of weight/reps fields,
        // suggestion chevron, and effort circle).
        let isHold = isTimedHoldExercise(exercises[exerciseIndex])
        // The running stopwatch for THIS row, if any: matched
        // on the set's id, so a stale run (set deleted or
        // swapped) can never render or write into another set.
        let isTimingThisRow = holdTimerRun.map {
            $0.exerciseIndex == exerciseIndex && $0.setIndex == setIndex && $0.setId == set.id
        } ?? false
        // `.sug-arrow` (W-37, Patch 178): ONE row-level
        // indicator, judged the way the reference judges it —
        // counting sets only, from a counting previous set, and
        // only when the suggestion actually moves a field (a
        // zero-increment suggestion leaves the weight
        // unchanged, so no weight arrow — the reference returns
        // null for the weight there). The per-field computation
        // is unchanged; only the indicator's placement, glyph,
        // and color changed: a blue double-chevron in the row
        // between the REPS field and the effort circle, hidden
        // on done rows. Up wins when the fields disagree.
        let weightArrow: SugArrowDirection? = {
            guard let suggestion, let previousSet, suggestion.weight != previousSet.weight else { return nil }
            return suggestion.weight > previousSet.weight ? .up : .down
        }()
        let repsArrow: SugArrowDirection? = {
            guard let suggestion, let previousSet, suggestion.reps != previousSet.reps else { return nil }
            return suggestion.reps > previousSet.reps ? .up : .down
        }()
        // Patch 246: repeat guidance shows too (equal glyph).
        let showSuggestion = !isDone && suggestion != nil
        return VStack(alignment: .leading, spacing: PlatonLayout.space2) {
        HStack(spacing: PlatonLayout.space4) {
            SetTypeBadgeButton(workingNumber: workingNumber, set: set, isPR: isPR, groupLetter: groupLetter) {
                setTypeExerciseIndex = exerciseIndex
                setTypeSetIndex = setIndex
            }
            // Patch 353.4: even gaps, mirroring the
            // header exactly — four equal flexible
            // spacers between badge / Previous / LBS /
            // REPS / effort, fixed pads gone. Timed
            // holds keep the 353.3 Previous offset.
            if !isHold {
                Spacer(minLength: 0)
            }
            // Patch 426: tap Previous to fill the blank
            // fields (BWS report item 3 — seamless flow:
            // repeating last time is one tap, no typing,
            // no keyboard). Fillable only while the set
            // is incomplete and a field is still blank;
            // typed values are never overwritten.
            // Patch 501: the tap copies the Previous
            // numbers exactly (user Dec 23, 2026: tapping
            // 95 x 8 put the 11-rep ramp target in, not
            // the 8 he tapped). The ramp target still
            // shows as the reps ghost and on the target
            // line; it just no longer rides this tap.
            previousSetCell(
                previousSet, timed: isHold,
                canFill: canFillFromPrevious(
                    exerciseIndex: exerciseIndex, setIndex: setIndex,
                    previousSet: previousSet,
                    timed: isHold, isTiming: isTimingThisRow),
                onFill: {
                    fillFromPrevious(
                        exerciseIndex: exerciseIndex, setIndex: setIndex,
                        previousSet: previousSet,
                        timed: isHold)
                })
                .padding(.leading, isHold ? 10 : 0)
                // Patch 536: tap-Previous tip on the
                // first exercise's first set only, and
                // only while Previous values exist and
                // can fill (the blue, tappable state) —
                // never over a dash.
                .platonTipAnchor(
                    tapPreviousTip,
                    isActive: exerciseIndex == 0 && setIndex == 0
                        && canFillFromPrevious(
                            exerciseIndex: exerciseIndex, setIndex: setIndex,
                            previousSet: previousSet,
                            timed: isHold, isTiming: isTimingThisRow),
                    arrowEdge: .top
                ) {
                    tapPreviousTip.invalidate(reason: .actionPerformed)
                }
            if isHold {
                holdPlayButton(exerciseIndex: exerciseIndex, setIndex: setIndex, isRunning: isTimingThisRow)
                holdTimeCell(exerciseIndex: exerciseIndex, setIndex: setIndex, runStart: isTimingThisRow ? holdTimerRun?.start : nil, previousSet: previousSet)
            } else {
                Spacer(minLength: 0)
                // Patch 420 (trap #4): deload weight % scales
                // the ghost load. Patch 512: computed in
                // `setRow` from the pre-deload baseline so
                // it never compounds across the deload week.
                setFieldCell(kind: .weight, exerciseIndex: exerciseIndex, setIndex: setIndex, ghost: ghostWeight.map {
                    displayWeight($0, isMetric: usesKilograms).cleanNumber
                })
                suggestionArrow(direction: weightArrow, highlighted: showSuggestion)
                Spacer(minLength: 0)
                // Patch 386: in a ramp/deload week the reps
                // ghost is the weekly target, not last
                // session's actual reps.
                setFieldCell(kind: .reps, exerciseIndex: exerciseIndex, setIndex: setIndex, ghost: ghostReps.map { String($0) } ?? previousSet.flatMap { $0.reps > 0 ? String($0.reps) : nil })
                suggestionArrow(direction: repsArrow, highlighted: showSuggestion)
                Spacer(minLength: 0)
                effortCircleButton(exerciseIndex: exerciseIndex, setIndex: setIndex, previousSet: previousSet, ghostReps: ghostReps, ghostWeight: ghostWeight)
            }
        }
        // Patch 275: set note is visible (was CSV-only).
        // Edit it from the set-number dialog.
        if let note = set.note, !note.isEmpty {
            Text(note)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .padding(.leading, PlatonLayout.space10)
                .padding(.bottom, PlatonLayout.space4)
        }
        }
        // Patch 537 (mockup A, slim table): flat rows — no
        // surface slab; the controls' own 44pt hit frames
        // set the row height and a hairline under each row
        // separates sets (the last row's hairline divides
        // table from foot). A completed working/drop set
        // keeps its green wash + trophy; warmup/deload rows
        // stay at 0.62 opacity, done or not.
        // Patch 716 (mockup B, Michael Dec 31, 2026): +4pt
        // below the row content, so the divider no longer
        // nearly touches the 40pt LBS/REPS boxes (gap
        // ~2pt -> ~6pt). One shared `setRowGrid`, so single
        // and superset rows match; box size, top gap, and
        // stack spacing above the next row are unchanged.
        .padding(.horizontal, PlatonLayout.compactPadH)
        .padding(.bottom, PlatonLayout.space4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(isDone && !isMutedType ? PlatonColor.voltSoft : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
                .padding(.horizontal, PlatonLayout.compactPadH)
        }
        .opacity(isMutedType ? 0.62 : 1)
    }

    /// Patch 320.3: ONE display-only suggestion arrow per
    /// box (user Dec 19, 2026: "there should only be a
    /// single arrow per thing, one arrow for lbs and one
    /// arrow for reps"). It shows only the suggested
    /// progressive-overload direction — up to increase,
    /// down to decrease — accent while the suggestion is
    /// live, muted on a done row. No Button, no tap
    /// action, no hit testing (Patch 320.1). A repeat /
    /// no-suggestion field leaves the 15pt slot empty so
    /// the columns never jump between rows.
    /// Patch 389 (user Dec 20, 2026): no pill around the
    /// arrow, and the glyph is a double chevron.
    @ViewBuilder
    private func suggestionArrow(direction: SugArrowDirection?, highlighted: Bool) -> some View {
        if let direction {
            Image(systemName: direction == .up ? "chevron.up.2" : "chevron.down.2")
                // Arrows 1pt smaller (user Dec 17, 2026).
                .platonFont(PlatonType.sub - 1, weight: .bold)
                .foregroundStyle(highlighted ? PlatonColor.accent : PlatonColor.muted)
                .frame(width: 15, height: 40)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Color.clear
                .frame(width: 15, height: 40)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Patch 602: no floating Done pill over the set
    /// fields and no keyboard toolbar (Patch 91.7 ban) —
    /// swipe the keyboard down or tap another control.
    /// `.lset-in` (W-34): well fill, borderless when unfocused
    /// (Patch 178.2, T1) with a 1px accent border when focused,
    /// r11, 600/16 centred, 8/2 padding, 36pt min-height,
    /// tabular, "–" placeholder. The `+/−` focus
    /// ring is the focused border; the raw-typing preservation
    /// from the old fields is kept via `setFieldText`. The
    /// suggestion indicator no longer overlays the field
    /// (Patch 178): it renders once per row, between the REPS
    /// field and the effort circle.
    // Patch 331: stored weight is canonical pounds; the KG
    // header (Patch 320) never converted values, so kg users
    // saw lb numbers and typed kg stored as lb (2.2x off).
    private var usesKilograms: Bool { profile?.unitsWeight == .kilograms }
    private func storedWeight(_ displayed: Double) -> Double {
        usesKilograms ? kgToLbs(displayed) : displayed
    }

    private func setFieldCell(kind: SetFieldKind, exerciseIndex: Int, setIndex: Int, ghost: String? = nil) -> some View {
        let setId = exercises[exerciseIndex].sets[setIndex].id
        let key = "\(setId.uuidString)-\(kind == .weight ? "w" : "r")"
        let isWeight = kind == .weight
        // Patch 178.2 (T4): prefilled values on INCOMPLETE
        // rows render dimmed (reference: 2A/2B prefilled
        // values gray, completed rows white) — but never the
        // field being edited. Focus state is the same
        // `focusedSetField` binding the field itself uses.
        // Dimming is the muted text color (estimate-based,
        // veto-flagged); the well background is untouched.
        let set = exercises[exerciseIndex].sets[setIndex]
        let hasValue = isWeight ? set.weight != 0 : set.reps != 0
        let isDimmed = !set.isComplete && hasValue && focusedSetField != key
        let binding = Binding<String>(
            get: {
                if isWeight {
                    return self.setFieldText(for: key, modelValue: displayWeight(self.exercises[exerciseIndex].sets[setIndex].weight, isMetric: self.usesKilograms))
                }
                return self.setFieldText(for: key, modelValue: self.exercises[exerciseIndex].sets[setIndex].reps)
            },
            set: { text in
                // Patch 93.4: keyed by the focus key (set + field),
                // not the set id alone — weight and reps shared one
                // slot, so typing in one field rewrote the other's
                // preserved raw text.
                self.setFieldTexts[key] = text
                if isWeight {
                    if let value = parseSetWeight(text) {
                        self.exercises[exerciseIndex].sets[setIndex].weight = self.storedWeight(value)
                    }
                } else if let value = parseSetReps(text) {
                    self.exercises[exerciseIndex].sets[setIndex].reps = value
                }
            }
        )
        // Patch 277: blank field shows last session's value
        // grayed as the placeholder (45 / 6), not a dash.
        // Typing replaces it; the stored value stays 0
        // until typed or accepted by ticking the set.
        let field = TextField(ghost ?? "–", text: binding)
            // Patch 572: weight and reps are distinguishable
            // by ear — exercise, set, and which field.
            .accessibilityLabel(
                "\(exercises[exerciseIndex].exerciseName), set \(setIndex + 1), "
                + (isWeight ? "weight in \(usesKilograms ? "kilograms" : "pounds")" : "reps"))
            .keyboardType(isWeight ? .decimalPad : .numberPad)
            .platonFont(PlatonType.body, weight: .semibold)
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .textFieldStyle(.plain)
            .focused($focusedSetField, equals: key)
            .foregroundStyle(isDimmed ? PlatonColor.muted : PlatonColor.text)
            .padding(.vertical, PlatonLayout.space6)
            .padding(.horizontal, PlatonLayout.space2)
            // Patch 274: full 44pt field height — at 36 the edited
            // row read as a tiny line squeezed over the keyboard.
            // Patch 353: weight and reps boxes match at
            // 50pt (were 52 / 40 — visibly unmatched).
            // Patch 567 (#19): 44pt hit height, the slim
            // 40pt box unchanged — the fill and focus ring
            // stay 40 tall, centred in the taller target.
            .frame(width: 50, height: 44)
            .background {
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                    .fill(PlatonColor.well)
                    .frame(height: 40)
            }
            .overlay {
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                    // Patch 178.2 (T1): borderless solid boxes
                    // (reference) — no stroke when unfocused;
                    // the accent stroke stays when focused.
                    .stroke(focusedSetField == key ? PlatonColor.accent : Color.clear, lineWidth: 1)
                    .frame(height: 40)
            }
            .contentShape(Rectangle())
        return field
    }

    /// Accessibility label for the row-level suggestion
    /// indicator (Patch 178): one sentence naming every
    /// suggestion the tap applies.
    private func suggestionLabel(weightArrow: SugArrowDirection?, repsArrow: SugArrowDirection?, suggestion: (weight: Double, reps: Int, range: ClosedRange<Int>, aboveRange: Bool)) -> String {
        var parts: [String] = []
        if weightArrow != nil {
            parts.append(weightArrow == .up
                ? "Increase weight to \(suggestion.weight.cleanNumber) pounds"
                : "Decrease weight to \(suggestion.weight.cleanNumber) pounds")
        }
        if repsArrow != nil {
            parts.append(repsArrow == .up
                ? "Increase reps to \(suggestion.reps)"
                : "Decrease reps to \(suggestion.reps)")
        }
        if parts.isEmpty {
            return "Repeat last time: \(suggestion.weight.cleanNumber) pound\(suggestion.weight == 1 ? "" : "s") for \(suggestion.reps) rep\(suggestion.reps == 1 ? "" : "s")"
        }
        return "Apply suggestion: " + parts.joined(separator: ", ")
    }

    /// `.lset-prev` (W-34): muted 12/500 tabular + the 8px
    /// effort dot whenever a previous set exists, coloured by
    /// that set's effort (effort-max when unrated — the
    /// reference default). Timed holds (Patch 185) show the
    /// previous hold as mm:ss; a previous hold with no stored
    /// time shows "—", never "0 × 0".
    /// Patch 426: while the set can still take the previous
    /// values (incomplete, a field blank) the cell is a
    /// button in accent — one tap fills the blanks, the
    /// seamless repeat-last-time path. Once filled or done
    /// it returns to plain muted text, so accent always
    /// means "tap to fill" and never decorates a dead cell.
    @ViewBuilder
    private func previousSetCell(_ previousSet: LoggedSet?, timed: Bool = false, canFill: Bool = false, onFill: @escaping () -> Void = {}) -> some View {
        let label = HStack(spacing: PlatonLayout.space6) {
            Text(previousSet.map { timed ? ($0.seconds.map { mmssShort(Int($0)) } ?? "—") : "\(displayWeight($0.weight, isMetric: usesKilograms).cleanNumber) × \($0.reps)" } ?? "—")
                .platonFont(PlatonType.footnote, weight: canFill ? .semibold : .medium)
                .monospacedDigit()
                .foregroundStyle(canFill ? PlatonColor.accent : PlatonColor.muted)
                .lineLimit(1)
            if previousSet != nil {
                // `.eff-dot` renders UNCONDITIONALLY in the
                // reference when a previous set exists, always
                // in the effort-max colour — never coloured by
                // the previous set's own effort rating.
                Circle()
                    .fill(PlatonColor.effortMax)
                    .frame(width: 6, height: 6)
            }
        }
        // Patch 353: 80pt so heavy previous sets
        // (315 × 12 + dot) never truncate — the width
        // Patch 295's comment promised but the frame
        // never took. Matches the header's PREVIOUS.
        // Patch 426: 44pt tall so the fill tap meets the
        // hit-target rule; the row already stands 44pt
        // on its other controls, so nothing grows.
        .frame(width: 80, height: 44, alignment: .leading)
        .contentShape(Rectangle())
        if canFill {
            Button(action: onFill) { label }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel(previousFillLabel(previousSet, timed: timed))
        } else {
            label
        }
    }

    /// Patch 426: the VoiceOver name for the fill tap,
    /// naming exactly what lands in the blank fields.
    private func previousFillLabel(_ previousSet: LoggedSet?, timed: Bool) -> String {
        guard let previousSet else { return "Previous" }
        if timed {
            let seconds = Int(previousSet.seconds ?? 0)
            return "Fill from previous: \(mmssShort(seconds))"
        }
        let weight = displayWeight(previousSet.weight, isMetric: usesKilograms).cleanNumber
        let unit = usesKilograms ? "kilograms" : "pounds"
        return "Fill from previous: \(weight) \(unit), \(previousSet.reps) reps"
    }

    /// Patch 426: whether tapping Previous would change
    /// anything — the set is incomplete and at least one
    /// field it can fill is still blank. A running hold
    /// timer owns its row, so Previous never fills under it.
    private func canFillFromPrevious(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?, timed: Bool, isTiming: Bool) -> Bool {
        guard let previousSet, !isTiming,
              exerciseIndex < exercises.count,
              setIndex < exercises[exerciseIndex].sets.count
        else { return false }
        let set = exercises[exerciseIndex].sets[setIndex]
        guard !set.isComplete else { return false }
        if timed {
            return (set.seconds ?? 0) == 0 && (previousSet.seconds ?? 0) > 0
        }
        let weightFillable = set.weight == 0 && previousSet.weight > 0
        // Patch 501: exact previous reps only — a ramp
        // target alone (no previous reps) does not make
        // the Previous cell tappable.
        let repsFillable = set.reps == 0 && previousSet.reps > 0
        return weightFillable || repsFillable
    }

    /// Patch 426: one tap on Previous fills only the blank
    /// fields. Patch 501 (user Dec 23, 2026): it copies
    /// the Previous numbers exactly — last session's
    /// weight and reps as shown in the cell he tapped.
    /// Patch 426 filled the ramp/deload target instead
    /// (95 x 8 tapped, 11 landed), which read as the tap
    /// ignoring the last session. The weekly target
    /// still shows as the reps ghost, the target line,
    /// and what ticking effort on a blank set accepts;
    /// only this tap is an exact copy, deload weight %
    /// included. Typed values are never overwritten,
    /// completion and effort are untouched (rating
    /// effort still completes the set), and the keyboard
    /// closes — the tap's whole point is not typing. A
    /// timed hold takes the previous time without
    /// completing, matching the edit-time sheet's
    /// prefill. Light haptic confirms the fill landed.
    private func fillFromPrevious(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?, timed: Bool) {
        guard let previousSet,
              exerciseIndex < exercises.count,
              setIndex < exercises[exerciseIndex].sets.count,
              !exercises[exerciseIndex].sets[setIndex].isComplete
        else { return }
        var filled = false
        if timed {
            if (exercises[exerciseIndex].sets[setIndex].seconds ?? 0) == 0,
               let seconds = previousSet.seconds, seconds > 0 {
                exercises[exerciseIndex].sets[setIndex].seconds = seconds
                filled = true
            }
        } else {
            if exercises[exerciseIndex].sets[setIndex].weight == 0, previousSet.weight > 0 {
                exercises[exerciseIndex].sets[setIndex].weight = previousSet.weight
                filled = true
            }
            if exercises[exerciseIndex].sets[setIndex].reps == 0, previousSet.reps > 0 {
                exercises[exerciseIndex].sets[setIndex].reps = previousSet.reps
                filled = true
            }
        }
        guard filled else { return }
        // Patch 536: the tap was used — retire its tip.
        tapPreviousTip.invalidate(reason: .actionPerformed)
        focusedSetField = nil
        PlatonHaptics.light()
    }

    // MARK: - Timed holds (Patch 185)

    /// The play/stop button on a timed-hold row: a 38pt
    /// circle mirroring the effort circle, in a 44×44 hit
    /// frame (Patch 196) so it aligns under the TIME header's
    /// spacer. Idle shows a play glyph; while this row's
    /// timer runs it shows a stop glyph on the danger fill.
    private func holdPlayButton(exerciseIndex: Int, setIndex: Int, isRunning: Bool) -> some View {
        Button {
            toggleHoldTimer(exerciseIndex: exerciseIndex, setIndex: setIndex)
        } label: {
            ZStack {
                Circle()
                    .fill(isRunning ? PlatonColor.danger : Color.clear)
                    .overlay(Circle().strokeBorder(isRunning ? PlatonColor.danger : PlatonColor.surface3, lineWidth: 2))
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .platonFont(PlatonType.sub, weight: .bold)
                    .foregroundStyle(isRunning ? .white : PlatonColor.text)
            }
            .frame(width: 32, height: 32)
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .frame(width: 40, height: 44)
        .accessibilityLabel(isRunning ? "Stop timer" : "Start timer")
    }

    /// The TIME cell on a timed-hold row: the well-styled
    /// field of `setFieldCell`, as a button opening the
    /// edit-time sheet. While this row's timer runs it shows
    /// the live count (TimelineView, the same declarative
    /// tick as the elapsed-timer cluster) and is not
    /// tappable — the stop button is the way out of a run.
    private func holdTimeCell(exerciseIndex: Int, setIndex: Int, runStart: Date?, previousSet: LoggedSet?) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        let isRunning = runStart != nil
        return Button {
            openEditTime(exerciseIndex: exerciseIndex, setIndex: setIndex, previousSet: previousSet)
        } label: {
            Group {
                if let runStart {
                    TimelineView(.periodic(from: Date(), by: 1.0)) { context in
                        Text(mmssShort(Int(max(0, context.date.timeIntervalSince(runStart)))))
                            .platonFont(PlatonType.body, weight: .semibold)
                            .monospacedDigit()
                    }
                } else if let seconds = set.seconds {
                    Text(mmssShort(Int(seconds)))
                        .platonFont(PlatonType.body, weight: .semibold)
                        .monospacedDigit()
                } else if let ghost = previousSet?.seconds, ghost > 0 {
                    // Patch 277: previous hold grayed until
                    // timed/edited; never stored as logged.
                    Text(mmssShort(Int(ghost)))
                        .platonFont(PlatonType.body, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                } else {
                    Text("–")
                        .platonFont(PlatonType.body, weight: .semibold)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
            .background(PlatonColor.well)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
            // Patch 178.2 (T1): no stroke — the TIME cell is
            // never a focused field, so the borderless-box
            // treatment of `setFieldCell` leaves it stroke-free.
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .disabled(isRunning)
        .accessibilityLabel("Edit hold time")
    }

    /// Start/stop for the hold stopwatch (count-up per the
    /// user's call, Dec 11, 2026). Start only records the run
    /// in transient state — the set is untouched, so an
    /// abandoned run (another row started, back chevron,
    /// delete) writes nothing and the set keeps its stored
    /// value. Stop floors the elapsed time to whole seconds,
    /// stores it, marks the set complete, and auto-starts
    /// rest exactly as effort-rating completion does (same
    /// guards: newly completed, no rest running, live mode).
    private func toggleHoldTimer(exerciseIndex: Int, setIndex: Int) {
        guard exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count else { return }
        let set = exercises[exerciseIndex].sets[setIndex]
        if let run = holdTimerRun, run.exerciseIndex == exerciseIndex, run.setIndex == setIndex, run.setId == set.id {
            holdTimerRun = nil
            let elapsed = max(0, Date().timeIntervalSince(run.start))
            let wasComplete = set.isComplete
            exercises[exerciseIndex].sets[setIndex].seconds = elapsed
            exercises[exerciseIndex].sets[setIndex].isComplete = true
            if !wasComplete, restRemaining == nil, existingSession == nil {
                startRestCountdown(exerciseIndex: exerciseIndex)
            }
        } else {
            // Starting replaces any other running timer; the
            // abandoned run leaves its set untouched.
            holdTimerRun = HoldTimerRun(exerciseIndex: exerciseIndex, setIndex: setIndex, setId: set.id, start: Date())
        }
    }

    /// Open the edit-time sheet for a hold set, prefilling
    /// the wheels: the set's stored time, else the Previous
    /// set's time, else zero (a first-ever hold with no
    /// Previous starts at 0:00).
    private func openEditTime(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet?) {
        guard exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count else { return }
        let total = Int(exercises[exerciseIndex].sets[setIndex].seconds ?? previousSet?.seconds ?? 0)
        editTimeHours = total / 3600
        editTimeMinutes = (total % 3600) / 60
        editTimeSeconds = total % 60
        focusedSetField = nil
        editTimeExerciseIndex = exerciseIndex
        editTimeSetIndex = setIndex
    }

    /// Save from the edit-time sheet: writes the wheeled
    /// time and marks the set complete when it is over zero.
    /// A zero save writes 0 without changing completion —
    /// the set keeps whatever state it had.
    private func saveEditTime(exerciseIndex: Int, setIndex: Int) {
        guard exerciseIndex < exercises.count, setIndex < exercises[exerciseIndex].sets.count else { return }
        let total = TimeInterval(editTimeHours * 3600 + editTimeMinutes * 60 + editTimeSeconds)
        exercises[exerciseIndex].sets[setIndex].seconds = total
        if total > 0 {
            exercises[exerciseIndex].sets[setIndex].isComplete = true
        }
        editTimeExerciseIndex = nil
        editTimeSetIndex = nil
    }

    /// The edit-time sheet content (Patch 185): the
    /// "<Exercise> · Set N" title, h/m/s wheels, Cancel /
    /// Save. The set number is the set's position in the
    /// card (the target shot's "Set 1" is the first set).
    private func editTimeSheetContent(exerciseIndex: Int, setIndex: Int) -> some View {
        let exercise = exercises[exerciseIndex]
        return VStack(spacing: 0) {
            Text("\(exercise.exerciseName) · Set \(setIndex + 1)")
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .frame(maxWidth: .infinity, alignment: .center)
                // Patch 538: sheet-header corner clearance.
                .padding(.top, PlatonLayout.sheetHeaderTop)
            ZStack {
                HStack(spacing: 0) {
                    Picker("Hours", selection: $editTimeHours) {
                        ForEach(0...5, id: \.self) { Text("\($0)h").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    Picker("Minutes", selection: $editTimeMinutes) {
                        ForEach(0..<60, id: \.self) { Text("\($0)m").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    Picker("Seconds", selection: $editTimeSeconds) {
                        ForEach(0..<60, id: \.self) { Text("\($0)s").tag($0) }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
                .platonFont(PlatonType.body, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(PlatonColor.muted)
                .frame(height: 180)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.26),
                            .init(color: .black, location: 0.74),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                    .fill(PlatonColor.linkSoft)
                    .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.glassLine, lineWidth: 1))
                    .frame(height: 40)
                    .padding(.horizontal, PlatonLayout.compactPadH)
                    .allowsHitTesting(false)
            }
            .padding(.top, PlatonLayout.space8)
            HStack(spacing: PlatonLayout.gap) {
                Button("Cancel") {
                    editTimeExerciseIndex = nil
                    editTimeSetIndex = nil
                }
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.accent, lineWidth: 1))
                Button("Save") {
                    saveEditTime(exerciseIndex: exerciseIndex, setIndex: setIndex)
                }
                .platonPopStart()
                .frame(maxWidth: .infinity)
            }
            .padding(.top, PlatonLayout.space13)
            .padding(.bottom, 20)
        }
        .padding(.horizontal, PlatonLayout.margin)
    }

    /// `.leffort` (W-36): the 38px circle, 2px surface-3
    /// border, no fill; when the set is done it takes the
    /// effort colour fill/border with an `effortInk` check
    /// (Patch 561: white in Dark was 1.83:1 on the ideal
    /// yellow; the effort class defaults to Max when done
    /// without a
    /// rating). Tapping opens the effort popup — it is the
    /// only completion control, matching the reference.
    private func effortCircleButton(exerciseIndex: Int, setIndex: Int, previousSet: LoggedSet? = nil, ghostReps: Int? = nil, ghostWeight: Double? = nil) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        let isDone = set.isComplete
        return Button {
            closeLiveOverlays()
            effortExerciseIndex = exerciseIndex
            effortSetIndex = setIndex
            // Patch 512: same non-compounding deload ghost
            // the weight field shows (see `setRow`) — the
            // effort tick must not fill 64 where the field
            // ghosted 80.
            effortGhostWeight = ghostWeight
            // Patch 386: ticking accepts the weekly scaled
            // target in ramp/deload weeks, not last
            // session's reps (see `setRow`).
            effortGhostReps = ghostReps ?? previousSet.flatMap { $0.reps > 0 ? $0.reps : nil }
        } label: {
            ZStack {
                Circle()
                    .fill(isDone ? effortColor(set.effort) : Color.clear)
                    .overlay(Circle().strokeBorder(isDone ? effortColor(set.effort) : PlatonColor.surface3, lineWidth: 2))
                if isDone {
                    // Patch 736: check, or the effort
                    // initial under Differentiate Without
                    // Color (hue-only level cue fixed).
                    EffortTickMark(effort: set.effort)
                }
            }
            .frame(width: 32, height: 32)
        }
        .buttonStyle(PlatonPressOpacityStyle())
        // Patch 175: the 38pt circle stays 38pt, centered in the
        // 52pt EFFORT column so it aligns under the header.
        // Patch 196: the button's hit frame is 44pt tall, matching
        // the other row controls; the circle itself is unchanged.
        // Patch 736 (layout board): width 40 -> `hitTarget`
        // so the icon-only tick is a full 44x44 hit area;
        // the 32pt circle and row height are unchanged
        // (the spacer before it absorbs the 4pt).
        .frame(width: PlatonLayout.hitTarget,
               height: PlatonLayout.hitTarget)
        .accessibilityLabel("Effort\(set.effort.map { ": \($0.label)" } ?? "")")
    }

    // MARK: - Live overlays (W-32/W-35/W-36)

    /// Patch 563 (Apple-feel #8): the live exercise menu as
    /// a native `Menu` on the row's kebab — system morph,
    /// drag-through, tap-outside dismissal. The action set
    /// is unchanged (Form guide / Add a set / Swap /
    /// superset / Remove with its confirm); Edit Sets &
    /// Reps is NOT added here (M16 open point: keep the
    /// live actions). Rows were title-only, so nothing is
    /// lost in the move; Remove takes the destructive role.
    private func liveMenu(index: Int) -> some View {
        Menu {
            liveMenuItems(index: index)
        } label: {
            PlatonKebabGlyph(prominent: true)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(PlatonPressOpacityStyle(dimsWhenDisabled: false))
        .disabled(liveReorderDragging)
    }

    /// Patch 688: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func liveMenuItems(index: Int) -> some View {
            Button("Form Guide / History") {
                closeLiveOverlays()
                guard exercises.indices.contains(index) else { return }
                if let entry = LiveExerciseLookup.entry(forId: exercises[index].exerciseId) {
                    detailEntry = entry
                } else {
                    showMissingFormGuide = true
                }
            }
            Button("Add a set") {
                closeLiveOverlays()
                guard exercises.indices.contains(index) else { return }
                // Patch 674: inside a superset this adds
                // one full ROUND — a blank set on every
                // member, matching the shared "+ Add
                // Set" foot. Appending to the tapped
                // member only left the group ragged
                // (3A with no 3B). A single gains its
                // one set as before.
                for member in ExerciseReorder.addSetTargetIndices(
                    linkedWithNext: exercises.map(\.isSupersetWithNext),
                    at: index) {
                    exercises[member].sets.append(LoggedSet())
                }
            }
            Button("Swap exercise") {
                closeLiveOverlays()
                // Patch 658: resign before the swap
                // sheet's search presents (Patch 683:
                // keyboard-down on open).
                PlatonKeyboard.resign()
                swapExerciseIndex = index
            }
            Button(isInSupersetGroup(index) ? "Remove from superset" : "Create superset") {
                closeLiveOverlays()
                if isInSupersetGroup(index) {
                    removeFromSuperset(at: index)
                } else {
                    supersetSource = SupersetSourceSelection(index: index)
                }
            }
            Button("Remove exercise", role: .destructive) {
                closeLiveOverlays()
                removeExerciseIndex = index
                showRemoveExerciseAlert = true
            }
            .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
    }

    /// Set-type picker (Patch 206, F167; Patch 568: a
    /// detent sheet — a true picker, modal). Rows, badges,
    /// Delete set, and the per-set note are unchanged;
    /// Delete set closes the sheet first and raises the
    /// native delete confirm after it settles.
    private var setTypePopOverlay: some View {
        Color.clear.platonDialogHost()
            .platonPickerSheet(
                item: Binding<LiveSetTarget?>(
                    get: {
                        guard let exerciseIndex = setTypeExerciseIndex,
                              let setIndex = setTypeSetIndex,
                              exerciseIndex < exercises.count,
                              setIndex < exercises[exerciseIndex].sets.count
                        else { return nil }
                        return LiveSetTarget(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    },
                    set: { if $0 == nil { closeLiveOverlays() } }),
                title: "Set type",
                onClose: { closeLiveOverlays() }) { target in
                if target.exerciseIndex < exercises.count,
                   target.setIndex < exercises[target.exerciseIndex].sets.count {
                    setTypeSheetContent(
                        exerciseIndex: target.exerciseIndex,
                        setIndex: target.setIndex)
                }
            }
    }

    private func setTypeSheetContent(exerciseIndex: Int, setIndex: Int) -> some View {
        let currentType = exercises[exerciseIndex].sets[setIndex].type
        // Patch 674: inside a superset Delete removes
        // the whole ROUND (same rule + confirm as the
        // swipe), never one member's set alone — that
        // ragged the group. Nil targets hide the row
        // when the round delete would empty a member.
        let inSuperset = isInSupersetGroup(exerciseIndex)
        let roundTargets = inSuperset
            ? ExerciseReorder.roundDeleteTargetIndices(
                memberIndices: ExerciseReorder.addSetTargetIndices(
                    linkedWithNext: exercises.map(\.isSupersetWithNext),
                    at: exerciseIndex),
                setCounts: exercises.map { $0.sets.count },
                position: setIndex)
            : nil
        return VStack(spacing: PlatonLayout.space4) {
            ForEach([SetType.working, SetType.warmup, SetType.drop, SetType.deload], id: \.self) { type in
                PlatonPickerOptionRow(
                    label: setTypeName(type),
                    description: setTypeDescription(type),
                    isSelected: type == currentType,
                    selectedFill: PlatonColor.stWork.opacity(0.14),
                    action: {
                        exercises[exerciseIndex].sets[setIndex].type = type
                        closeLiveOverlays()
                    }
                ) {
                    setTypeBadge(type)
                }
            }
            // Patch 293.1: delete set lives here (per-row x removed).
            if inSuperset ? roundTargets != nil
                : exercises[exerciseIndex].sets.count > 1 {
                Button(role: .destructive) {
                    if let roundTargets {
                        pendingDeleteExerciseIndex = nil
                        pendingDeleteSetIndex = nil
                        pendingDeleteGroupIndices = roundTargets
                        pendingDeleteGroupSetIndex = setIndex
                    } else {
                        pendingDeleteExerciseIndex = exerciseIndex
                        pendingDeleteSetIndex = setIndex
                        pendingDeleteGroupIndices = nil
                        pendingDeleteGroupSetIndex = nil
                    }
                    closeLiveOverlays()
                    // Patch 568: let the sheet finish
                    // dismissing before the alert presents,
                    // or the system drops one of them.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showDeleteSetAlert = true
                    }
                } label: {
                    Text(inSuperset ? "Delete round" : "Delete set")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                .buttonStyle(PlatonPressOpacityStyle())
            }
            // Patch 275: per-set note, editable here.
            PlatonTextInput(
                placeholder: "Set note (optional)",
                text: Binding(
                    get: { exercises[exerciseIndex].sets[setIndex].note ?? "" },
                    set: { exercises[exerciseIndex].sets[setIndex].note = $0.isEmpty ? nil : $0 }))
                .padding(.top, PlatonLayout.space10)
        }
    }

    private func setTypeName(_ type: SetType) -> String {
        switch type {
        case .working: return "Working set"
        case .warmup: return "Warmup set"
        case .drop: return "Drop set"
        case .deload: return "Light / deload set"
        }
    }

    private func setTypeDescription(_ type: SetType) -> String {
        switch type {
        case .working: return "Your standard tracked set. Counts toward overall volume and progress."
        case .warmup: return "Lighter prep set. Doesn't count toward working volume."
        case .drop: return "Reduced weight right after a working set with no rest in between."
        case .deload: return "Lighter sets for recovery that don't count toward your exercise progress."
        }
    }

    /// The set-type badge (tileLarge square, radiusM).
    private func setTypeBadge(_ type: SetType) -> some View {
        let fill: Color = switch type {
        case .working: PlatonColor.stWorkSolid
        case .warmup: PlatonColor.stWarm.opacity(0.16)
        case .drop: PlatonColor.stDrop.opacity(0.16)
        case .deload: PlatonColor.stLight.opacity(0.16)
        }
        let ink: Color = switch type {
        case .warmup: PlatonColor.stWarm
        case .drop: PlatonColor.stDrop
        case .deload: PlatonColor.stLight
        case .working: PlatonColor.text
        }
        let letter: String = switch type {
        case .working: ""
        case .warmup: "W"
        case .drop: "D"
        case .deload: "L"
        }
        return ZStack {
            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                .fill(fill)
            if type == .working {
                Circle().fill(Color.white).frame(width: 11, height: 11)
            } else {
                Text(letter)
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(ink)
            }
        }
        .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
    }

    /// Effort picker (W-36; Patch 568: a detent sheet —
    /// a true picker, modal; the rest bar no longer paints
    /// above it). Options, "Mark set not done", and the
    /// footnote are unchanged.
    private var effortPopOverlay: some View {
        Color.clear.platonDialogHost()
            .platonPickerSheet(
                item: Binding<LiveSetTarget?>(
                    get: {
                        guard let exerciseIndex = effortExerciseIndex,
                              let setIndex = effortSetIndex,
                              exerciseIndex < exercises.count,
                              setIndex < exercises[exerciseIndex].sets.count
                        else { return nil }
                        return LiveSetTarget(exerciseIndex: exerciseIndex, setIndex: setIndex)
                    },
                    set: { if $0 == nil { closeLiveOverlays() } }),
                title: "Rate effort level",
                subtitle: "Required to complete the set",
                onClose: { closeLiveOverlays() }) { target in
                if target.exerciseIndex < exercises.count,
                   target.setIndex < exercises[target.exerciseIndex].sets.count {
                    effortSheetContent(
                        exerciseIndex: target.exerciseIndex,
                        setIndex: target.setIndex)
                }
            }
    }

    private func effortSheetContent(exerciseIndex: Int, setIndex: Int) -> some View {
        let set = exercises[exerciseIndex].sets[setIndex]
        return VStack(spacing: 0) {
            VStack(spacing: PlatonLayout.space8) {
                ForEach([Effort.easy, Effort.ideal, Effort.max], id: \.self) { effort in
                    EffOptRow(effort: effort, isSelected: set.isComplete && set.effort == effort) {
                        withAnimation(PlatonMotion.spring) {
                            applyEffort(effort, exerciseIndex: exerciseIndex, setIndex: setIndex)
                            closeLiveOverlays()
                        }
                    }
                }
            }
            if set.isComplete {
                Button("Mark set not done") {
                    withAnimation(PlatonMotion.spring) {
                        applyEffort(nil, exerciseIndex: exerciseIndex, setIndex: setIndex)
                        closeLiveOverlays()
                    }
                }
                .platonDanger()
                .padding(.top, PlatonLayout.space11)
            }
            VStack(spacing: 0) {
                Rectangle().fill(PlatonColor.line).frame(height: 1)
                HStack(alignment: .top, spacing: PlatonLayout.space9) {
                    Image(systemName: "sparkles")
                        .platonFont(PlatonType.title3)
                        .foregroundStyle(PlatonColor.accent)
                    Text("Your effort score is a key factor in determining progressive overload recommendations.")
                        .platonFont(PlatonType.body)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(4)
                }
                .padding(.top, PlatonLayout.space11)
            }
            .padding(.top, PlatonLayout.space11)
        }
    }

    /// Display text for a set field: the raw typed text while it
    /// still parses to the stored value (preserving in-progress
    /// typing such as "2."), otherwise the stored value, or ""
    /// for a blank (0) field so the placeholder shows (UM-24).
    private func setFieldText(for key: String, modelValue: Double) -> String {
        if let raw = setFieldTexts[key],
           let parsed = Double(raw.trimmingCharacters(in: .whitespaces)), abs(parsed - modelValue) < 0.001 {
            return raw
        }
        return modelValue == 0 ? "" : modelValue.cleanNumber
    }

    private func setFieldText(for key: String, modelValue: Int) -> String {
        if let raw = setFieldTexts[key],
           let parsed = Int(raw.trimmingCharacters(in: .whitespaces)), parsed == modelValue {
            return raw
        }
        return modelValue == 0 ? "" : String(modelValue)
    }

    /// Effort rating from the set row: rating effort COMPLETES
    /// the set (assistant-chosen rule); Clear only removes the
    /// rating and never un-ticks a completed set. Completing
    /// this way auto-starts the rest timer exactly as the
    /// checkmark does — never in Review mode.
    private func applyEffort(_ newEffort: Effort?, exerciseIndex: Int, setIndex: Int) {
        exercises[exerciseIndex].sets[setIndex].effort = newEffort
        if newEffort != nil {
            // Patch 277: ticking accepts the grayed previous
            // values into fields still blank (bodyweight
            // weight 0 stays 0 — no ghost weight exists).
            // Patch 677: on a loaded exercise with no typed
            // or ghost load, the ghost reps are the target
            // guess, not a performance — they are not
            // filled and the set does not complete, so no
            // 0 x target baseline is fabricated. The rating
            // is kept; adding the load and ticking again
            // completes it.
            let entry = LiveExerciseLookup.entry(
                forId: exercises[exerciseIndex].exerciseId)
            let completion = mesocycleEffortTickCompletion(
                weight: exercises[exerciseIndex].sets[setIndex].weight,
                ghostWeight: effortGhostWeight,
                reps: exercises[exerciseIndex].sets[setIndex].reps,
                ghostReps: effortGhostReps,
                requiresLoad: exerciseRequiresLoad(entry))
            exercises[exerciseIndex].sets[setIndex].weight = completion.weight
            exercises[exerciseIndex].sets[setIndex].reps = completion.reps
            guard completion.isComplete else { return }
            // Patch 175: rating completes the set — typing ends
            // even when a rest is already running and no new
            // rest starts.
            focusedSetField = nil
            let wasComplete = exercises[exerciseIndex].sets[setIndex].isComplete
            exercises[exerciseIndex].sets[setIndex].isComplete = true
            if !wasComplete {
                PlatonHaptics.light()
            }
            if !wasComplete, restRemaining == nil, existingSession == nil {
                startRestCountdown(exerciseIndex: exerciseIndex)
            }
        } else {
            // `.pop-clear` "Mark set not done": clearing the
            // rating also un-completes the set. It never
            // starts a rest timer. (Effort-only completion
            // itself is unchanged: no tick is added.)
            exercises[exerciseIndex].sets[setIndex].isComplete = false
        }
    }

    /// The previous session's sets for one exercise: the
    /// last time the exercise was done, under ANY workout
    /// name (Patch 503, Michael Dec 24: Cable Lateral Raise
    /// done yesterday in a different workout at 12.5 x 8
    /// must show as Previous, not an older same-name Pull B
    /// session at 12.5 x 7 — recency wins, the workout
    /// name never outranks a newer session; this replaces
    /// Patch 276's same-name-first tiers).
    /// Sessions dated on or before the current session's day
    /// (day granularity: the app dates sessions by day),
    /// excluding the session under review. Only COMPLETED sets:
    /// an unticked set is never "last time", so it appears
    /// neither in the Previous column nor in any best/PR
    /// computation built on this list. Sessions are
    /// date-descending, so the first match per tier is that
    /// tier's most recent qualifying session.
    private func previousSets(for exercise: LoggedExercise, fingerprint: Int) -> [LoggedSet] {
        historyEntry(for: exercise, fingerprint: fingerprint).previous
    }

    /// Patch 521: the PR bar for one exercise — heaviest
    /// weight and best reps at each weight from sessions
    /// on EARLIER days than this workout's day (the same
    /// bar `prHistory` judges saved sessions against, so
    /// the live trophy, wrap-up, schedule, and Progress
    /// agree). Same-day sessions do not set the bar for
    /// each other; the session under review never does.
    /// Built for every lift in one pass per fingerprint.
    private func prBaseline(for exercise: LoggedExercise, fingerprint: Int) -> PRBaseline {
        if historyCache.fingerprint != fingerprint {
            historyCache.fingerprint = fingerprint
            historyCache.entries = [:]
            historyCache.prBaselines = [:]
            historyCache.prBaselinesComputed = false
        }
        if !historyCache.prBaselinesComputed {
            historyCache.prBaselinesComputed = true
            let currentDay = Calendar.current.startOfDay(for: date)
            // Patch 678: the one date cutoff — earlier days
            // than this workout, and never after today, so a
            // future-dated preview is not judged against
            // sessions that have not happened yet (the PR
            // engine's future rule, now the live bar's too).
            let today = Calendar.current.startOfDay(for: Date())
            for session in sessions
            where session.id != existingSession?.id
                && Calendar.current.startOfDay(for: session.date) < currentDay
                && Calendar.current.startOfDay(for: session.date) <= today {
                for logged in session.exercises
                where !prExerciseIsTimedHold(logged) {
                    let canonicalId = ExerciseLibrary.canonicalExerciseId(logged.exerciseId)
                    var baseline = historyCache.prBaselines[canonicalId] ?? PRBaseline()
                    for set in logged.sets
                    where prCountingSet(
                        set, requiresLoad: prRequiresLoad(canonicalId: canonicalId)) {
                        baseline.record(weight: set.weight, reps: set.reps)
                    }
                    historyCache.prBaselines[canonicalId] = baseline
                }
            }
        }
        let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
        return historyCache.prBaselines[canonicalId] ?? PRBaseline()
    }

    /// Patch 521: where this exercise's ONE live PR trophy
    /// sits — the heaviest PR set in the session (then most
    /// reps, then earliest), across duplicate cards of the
    /// same lift read together. Nil when no completed
    /// counting set beats the earlier-days bar (including
    /// the first-ever performance, which sets the bar).
    private func livePRTrophyPosition(
        exerciseIndex: Int, fingerprint: Int
    ) -> (exerciseIndex: Int, setIndex: Int)? {
        let exercise = exercises[exerciseIndex]
        guard !isTimedHoldExercise(exercise) else { return nil }
        let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
        let baseline = prBaseline(for: exercise, fingerprint: fingerprint)
        var best: (exerciseIndex: Int, setIndex: Int, weight: Double, reps: Int)?
        for (candidateIndex, candidate) in exercises.enumerated()
        where ExerciseLibrary.canonicalExerciseId(candidate.exerciseId) == canonicalId {
            for (setIndex, set) in candidate.sets.enumerated()
            where prCountingSet(
                    set, requiresLoad: prRequiresLoad(canonicalId: canonicalId))
                && baseline.isPR(weight: set.weight, reps: set.reps) {
                if let current = best {
                    if (set.weight, set.reps) > (current.weight, current.reps) {
                        best = (candidateIndex, setIndex, set.weight, set.reps)
                    }
                } else {
                    best = (candidateIndex, setIndex, set.weight, set.reps)
                }
            }
        }
        guard let best else { return nil }
        return (best.exerciseIndex, best.setIndex)
    }

    /// Patch 238: everything a history result depends on,
    /// as one cheap hash: the workout scope (name, day,
    /// reviewed session) and, per history session, identity
    /// + date + name + stored-blob size. Reading
    /// `exercisesData.count` does not decode. In-place
    /// content edits that keep the same byte count cannot
    /// stale the cache in practice: the only session
    /// editable while this view is open is the reviewed one
    /// (excluded from every lookup, and its identity is in
    /// the fingerprint), a Review removal writes only that
    /// session, and Finish's insert mutates history
    /// only after its last `previousSets` call, with the
    /// view dismissing via the wrap-up. Any @Query refresh
    /// delivering new instances changes identities and
    /// clears the cache. A clear only costs one re-walk.
    private var historyFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(workoutName)
        hasher.combine(Calendar.current.startOfDay(for: date))
        hasher.combine(existingSession.map { ObjectIdentifier($0) })
        // Patch 383/386: the scaled baseline depends on
        // the mesocycle settings (cycle/week boundaries +
        // whether the ramp is on), so a settings change
        // must clear the cache even when no session moved.
        hasher.combine(profile?.mesocycleEnabled)
        hasher.combine(profile?.mesocycleStartDate)
        hasher.combine(profile?.mesocycleHardWeeks)
        hasher.combine(profile?.mesocycleDeloadWeeks)
        hasher.combine(profile?.mesocycleDeloadExtensionWeeks)
        hasher.combine(profile?.mesocycleRampEnabled)
        // Patch 677: the percentage schedule governs
        // candidate/demonstrated un-scaling by date.
        hasher.combine(profile?.mesocyclePercentageScheduleRaw)
        hasher.combine(sessions.count)
        for session in sessions {
            hasher.combine(ObjectIdentifier(session))
            hasher.combine(session.date)
            hasher.combine(session.workoutName == workoutName)
            hasher.combine(session.exercisesData.count)
        }
        return hasher.finalize()
    }

    /// Patch 238: the cached history entry for one
    /// exercise — previous completed sets AND most recent
    /// note from a single walk, computed once per exercise
    /// per fingerprint instead of once per card per render
    /// (the header, the body, and the notes row each walked
    /// and decoded history on every keystroke and every
    /// rest tick). Patch 503: previous = first qualifying
    /// session (on/before this day, not the reviewed
    /// session, date-descending) whose match has completed
    /// sets, whatever the workout was called — the last
    /// time the exercise was done; note = first non-empty
    /// note the same way, completed sets not required.
    /// The two may come from different sessions. Patch
    /// 383/386: in a scaled week (ramp or deload) the same
    /// walk also collects the weekly baseline (most recent
    /// qualifying session before the cutoff, any workout
    /// name — it is the exercise's usual performance, not
    /// a same-day-name result; Patch 502 un-scales scaled
    /// sessions and keeps a deload session only as the
    /// fallback), so the walk continues past settled
    /// previous/note tiers until a non-deload baseline is
    /// found or history runs out.
    private func historyEntry(for exercise: LoggedExercise, fingerprint: Int) -> LiveHistoryCache.Entry {
        if historyCache.fingerprint != fingerprint {
            historyCache.fingerprint = fingerprint
            historyCache.entries = [:]
            historyCache.prBaselines = [:]
            historyCache.prBaselinesComputed = false
        }
        // Patch 512: merged ids share one history — Low
        // Incline Smith sessions count toward Smith Machine
        // Incline Bench Press Previous/PRs and vice versa.
        let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.exerciseId)
        if let cached = historyCache.entries[canonicalId] {
            return cached
        }
        // Patch 678: the one date cutoff (context day,
        // never after today) every history surface shares.
        let currentDay = exerciseHistoryCutoffDay(contextDay: date)
        // Patch 503: one tier per result — most recent
        // qualifying session under any workout name.
        var previous: [LoggedSet]?
        var previousDate: Date?
        var previousFeedback: ExerciseFeedback?
        var note: (date: Date, note: String)?
        // Patch 386: scaled baseline context, in a hard
        // or deload week (Patch 677: ramp-off hard weeks
        // run on the weekly usual too). The target runs by WEEK,
        // not by last session (Michael, Dec 20: incline
        // press Monday and again Thursday must keep the
        // same weekly target — Monday must not move it).
        // Ramp cutoff = current cycle start, so every
        // ramp week scales the same pre-cycle usual and
        // neither the deload nor an earlier ramp week (or
        // Monday of this week) is scaled again. Deload
        // cutoff = current deload week start, so the
        // deload scales the pre-deload usual (normally
        // peak week) and Monday's reduced deload reps are
        // not scaled again on Thursday.
        // Patch 649: the context also carries where
        // demonstrated sessions count from (current cycle
        // start in a ramp week, current week start in a
        // deload) and the current week start, so the walk
        // below collects every demonstrated session the
        // ramp rule reads — best earlier week, not only
        // the latest session.
        let scaledBaselineContext: (start: Date, cutoff: Date, hardWeeks: Int, deloadWeeks: Int, extraDeloadWeeks: Int, demonstratedFrom: Date, currentWeekStart: Date)? = {
            guard let profile, profile.mesocycleEnabled,
                  let start = profile.mesocycleStartDate
            else { return nil }
            let phase = currentMesoPhase()
            let cutoff: Date?
            let demonstratedFrom: Date?
            let currentWeekStart = mesocycleCurrentWeekStartDate(
                startDate: start, today: date,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            let isHardWeek: Bool = switch phase {
            case .build, .peak: true
            case .deload, .off, nil: false
            }
            if isHardWeek {
                cutoff = mesocycleCurrentCycleStartDate(
                    startDate: start, today: date,
                    hardWeeks: profile.mesocycleHardWeeks,
                    deloadWeeks: profile.mesocycleDeloadWeeks,
                    extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
                demonstratedFrom = cutoff
            } else if phase == .deload {
                cutoff = currentWeekStart
                demonstratedFrom = currentWeekStart
            } else {
                cutoff = nil
                demonstratedFrom = nil
            }
            guard let cutoff, let demonstratedFrom, let currentWeekStart
            else { return nil }
            return (start, cutoff, profile.mesocycleHardWeeks,
                    profile.mesocycleDeloadWeeks,
                    profile.mesocycleDeloadExtensionWeeks ?? 0,
                    demonstratedFrom, currentWeekStart)
        }()
        var baselineCandidates: [MesocycleScaledBaselineCandidate] = []
        var baselineCandidateSets: [(candidate: MesocycleScaledBaselineCandidate, sets: [LoggedSet])] = []
        var demonstratedSessions: [MesocycleDemonstratedSession] = []
        var scaledBaselineReferenceWeight: Double?
        // Patch 676: the baseline rule now reads every
        // candidate inside its recency window (peak-miss
        // and outlier guards need the sessions behind
        // the most recent one), so the walk continues
        // until sessions fall behind the window instead
        // of settling on the first non-deload candidate.
        var baselineWindowPassed = scaledBaselineContext == nil
        // Patch 678: deterministic walk order — newest day
        // first, same-day ties by workout name then session
        // identity, the history engine's order reversed —
        // so Previous here is the same session Philosopher
        // and the long-press preview call Previous, instead
        // of whichever same-day session the query returned
        // first. (Baseline/demonstrated rules sort or take
        // best/cap internally; only first-wins reads —
        // Previous, note, reference load — move, onto the
        // agreed order.)
        let orderedSessions = sessions.sorted { a, b in
            if a.date.dayStart != b.date.dayStart {
                return a.date.dayStart > b.date.dayStart
            }
            if a.workoutName != b.workoutName {
                return a.workoutName > b.workoutName
            }
            return String(describing: a.persistentModelID)
                > String(describing: b.persistentModelID)
        }
        for session in orderedSessions
        where session.id != existingSession?.id {
            if previous != nil, note != nil, baselineWindowPassed { break }
            guard Calendar.current.startOfDay(for: session.date) <= currentDay else { continue }
            if let context = scaledBaselineContext,
               let windowStart = Calendar.current.date(
                   byAdding: .day, value: -mesocycleBaselineRecencyDays,
                   to: Calendar.current.startOfDay(for: context.cutoff)),
               Calendar.current.startOfDay(for: session.date) < windowStart {
                baselineWindowPassed = true
            }
            // Patch 678: duplicate cards of one lift in a
            // session read together (the PR engine's rule),
            // not first-card-only — Previous, the note, the
            // baseline, and demonstrated reps all see the
            // same merged performance.
            let cards = session.exercises.filter {
                ExerciseLibrary.canonicalExerciseId($0.exerciseId) == canonicalId
            }
            guard var match = cards.first else { continue }
            if cards.count > 1 {
                match.sets = cards.flatMap(\.sets)
                match.note = cards.compactMap(\.note)
                    .first { !$0.isEmpty } ?? match.note
                match.feedback = cards.compactMap(\.feedback).first
            }
            let completed = match.sets.filter(\.isComplete)
            // Patch 676: top working set only — drop and
            // back-off sets never set the usual, the
            // demonstrated reps, or the reference load.
            // Patch 677: neither does a 0-load set on a
            // loaded exercise.
            let topSet = mesocycleTopSet(completed.map {
                MesocycleSetPerformance(
                    weight: $0.weight, reps: $0.reps,
                    type: $0.type, isComplete: $0.isComplete)
            }, requiresLoad: exerciseRequiresLoad(
                LiveExerciseLookup.entry(forId: exercise.exerciseId)))
            // Patch 649: every demonstrated session inside
            // the current cycle. Sessions are
            // date-descending and the baseline window sits
            // before the cutoff, so the walk passes every
            // current-cycle session before it can break; a
            // prior cycle's session never re-anchors this
            // cycle.
            if let context = scaledBaselineContext, let topSet {
                let sessionPhase = phase(
                    startDate: context.start, today: session.date,
                    hardWeeks: context.hardWeeks,
                    deloadWeeks: context.deloadWeeks,
                    extraDeloadWeeks: context.extraDeloadWeeks)
                // Patch 676: reference load = top load of
                // the most recent non-deload session, so
                // the target is expressed at the load
                // actually being lifted, never at Monday's
                // deload load on Thursday.
                if scaledBaselineReferenceWeight == nil,
                   sessionPhase != .deload, topSet.weight > 0 {
                    scaledBaselineReferenceWeight = topSet.weight
                }
                if Calendar.current.startOfDay(for: session.date)
                    >= Calendar.current.startOfDay(for: context.demonstratedFrom) {
                    demonstratedSessions.append(MesocycleDemonstratedSession(
                        bestReps: topSet.reps,
                        // Patch 677: the % in force on the
                        // session's date; a ramp-off hard
                        // week demonstrates at 100%.
                        repsPct: profile.flatMap { profile in
                            mesocycleRampPct(
                                profile: profile, phase: sessionPhase,
                                on: session.date)
                                ?? (sessionPhase == .deload
                                    || sessionPhase == .off ? nil : 1)
                        },
                        inSameWeek: Calendar.current.startOfDay(for: session.date)
                            >= Calendar.current.startOfDay(for: context.currentWeekStart),
                        weight: topSet.weight,
                        // Patch 677: peak's + 1, ramp on
                        // at 100% or ramp off.
                        overloadReps: sessionPhase == .peak
                            && (profile.flatMap {
                                mesocycleRampPct(
                                    profile: $0, phase: sessionPhase,
                                    on: session.date)
                            } ?? 1) >= 0.999 ? 1 : 0))
                }
            }
            // Patch 383/386/502/676: scaled baseline
            // candidate — the session's top working set,
            // from before the weekly cutoff, carrying the
            // rep % it was performed under (ramp % for
            // build/peak, deload reps % for a deload, 1
            // for pre-mesocycle history, which stands as
            // the usual directly and is never un-scaled).
            if let context = scaledBaselineContext, !baselineWindowPassed,
               Calendar.current.startOfDay(for: session.date)
                < Calendar.current.startOfDay(for: context.cutoff),
               let topSet {
                let candidatePhase = mesocycleBaselinePhase(
                    startDate: context.start, date: session.date,
                    hardWeeks: context.hardWeeks,
                    deloadWeeks: context.deloadWeeks,
                    extraDeloadWeeks: context.extraDeloadWeeks)
                // Patch 677: un-scale at the percentages
                // in force on the session's date — a later
                // edit never reinterprets this session.
                let candidateScalePct: Double = {
                    guard let profile else { return 1 }
                    if candidatePhase == .deload {
                        return profile.mesocyclePercentages(
                            on: session.date).deloadRepsPct
                    }
                    return mesocycleRampPct(
                        profile: profile, phase: candidatePhase,
                        on: session.date) ?? 1
                }()
                let candidate = MesocycleScaledBaselineCandidate(
                    date: session.date, bestReps: topSet.reps,
                    phase: candidatePhase, scalePct: candidateScalePct,
                    weight: topSet.weight)
                baselineCandidates.append(candidate)
                baselineCandidateSets.append((candidate, completed))
            }
            // A session with no completed sets for this
            // exercise must not hide an older session's
            // real sets: keep looking (original rule).
            if !completed.isEmpty, previous == nil {
                previous = completed
                previousDate = session.date
                previousFeedback = match.feedback
            }
            if note == nil, let matchNote = match.note, !matchNote.isEmpty {
                note = (session.date, matchNote)
            }
        }
        // Patch 676: one baseline choice for reps, load,
        // and ghost sets — the ghost scales the same
        // session the usual came from, even when the
        // peak-miss or outlier guard moved the choice
        // to an older session.
        let scaledBaseline = scaledBaselineContext.flatMap {
            mesocycleScaledBaseline(
                candidates: baselineCandidates, before: $0.cutoff)
        }
        // A deload-only baseline's sets already carry the
        // reduced load; they never anchor the ghost.
        let scaledBaselineSets = scaledBaseline.flatMap { baseline -> [LoggedSet]? in
            guard baseline.phase != .deload else { return nil }
            return baselineCandidateSets.first {
                $0.candidate.date == baseline.date
                    && $0.candidate.weight == baseline.weight
            }?.sets
        }
        let entry = LiveHistoryCache.Entry(
            previous: previous ?? [],
            note: note,
            feedback: previousFeedback,
            scaledBaselineBestReps: scaledBaseline?.reps,
            scaledBaselineWeight: scaledBaseline?.weight,
            scaledBaselineReferenceWeight: scaledBaselineReferenceWeight,
            previousDate: previousDate,
            demonstratedSessions: demonstratedSessions,
            scaledBaselineSets: scaledBaselineSets)
        historyCache.entries[canonicalId] = entry
        return entry
    }

    /// The most recent recorded note for one exercise, scoped
    /// the same way as `previousSets` (any workout name,
    /// Patch 503; on or before the current session's day,
    /// excluding the session
    /// under review) except that completed sets are not
    /// required: a note is a note even if no set was ticked.
    /// Sessions are date-descending, so the first match wins.
    private func mostRecentNote(for exercise: LoggedExercise, fingerprint: Int) -> (date: Date, note: String)? {
        // Patch 238: served from the same cached walk as
        // `previousSets` (see `historyEntry`).
        historyEntry(for: exercise, fingerprint: fingerprint).note
    }

    /// Plateau rows for the review, from the shared computation:
    /// the Logic plateau check over this workout's completions,
    /// including the session just finished. The prior list is
    /// deduped by session identity and excludes the just-finished
    /// session, so a refreshed @Query cannot double-count it.
    /// Prior sessions of this workout, oldest first, deduped by
    /// session identity (object identity within this context) and
    /// excluding both the session under review and the session
    /// Finish just saved. Honesty note: object identity only
    /// dedupes instances from one context snapshot; the id
    /// exclusions are what stop the just-finished session from
    /// being counted twice, since `currentExercises` already
    /// carries it as the newest completion. Sessions dated after
    /// this session's day are excluded (same rule as
    /// `previousSets`): a backdated finish never counts
    /// future-dated sessions toward the review trigger or trend.
    private func dedupedPriorSessions() -> [WorkoutSession] {
        var seen = Set<ObjectIdentifier>()
        let currentDay = Calendar.current.startOfDay(for: date)
        return sessions.filter { session in
            guard session.workoutName == workoutName,
                  session.id != existingSession?.id,
                  session.id != justFinishedSession?.id,
                  Calendar.current.startOfDay(for: session.date) <= currentDay else { return false }
            let key = ObjectIdentifier(session)
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }.sorted { $0.date < $1.date }
    }

    private func finish() {
        // Finishing twice must not insert the session twice: the
        // wrap-up push sits on top of this still-open view.
        guard !didFinish else { return }
        // Patch 438: edited structure asks its scope first;
        // answering re-enters finish() with the ask resolved.
        if needsSaveScopeAsk {
            pendingSaveScopeAction = 1
            showSaveScopeDialog = true
            return
        }
        // Patch 185.2 (F141): a hold timer still running when
        // Finish is tapped is stopped here, with the elapsed
        // hold recorded exactly as Stop records it in
        // `toggleHoldTimer` — the elapsed time becomes the
        // set's `seconds` and the set is marked complete — so
        // the hold is saved instead of silently lost, and no
        // timer is left running under the wrap-up (popping
        // back from it would otherwise keep counting from
        // the original start). The rest auto-start from Stop
        // is deliberately NOT repeated: the workout is
        // finishing and the wrap-up is pushing on top. A
        // stale run (indices out of range, or the set id no
        // longer matches after a delete/swap) is cleared
        // without writing into another set. Recording runs
        // before the empty-finish check, so a hold-only
        // workout finishes without the empty dialog; the
        // confirmed retry re-enters with the run already
        // cleared, so nothing is recorded twice.
        if let run = holdTimerRun {
            holdTimerRun = nil
            if run.exerciseIndex < exercises.count,
               run.setIndex < exercises[run.exerciseIndex].sets.count,
               exercises[run.exerciseIndex].sets[run.setIndex].id == run.setId {
                let elapsed = max(0, Date().timeIntervalSince(run.start))
                exercises[run.exerciseIndex].sets[run.setIndex].seconds = elapsed
                exercises[run.exerciseIndex].sets[run.setIndex].isComplete = true
            }
        }
        // An empty finish (zero completed sets) needs explicit
        // confirmation — see finishNeedsEmptyConfirmation.
        // didFinish stays false while the dialog is up, so the
        // confirmed retry re-enters here.
        if finishNeedsEmptyConfirmation(exercises: exercises, confirmedEmptyFinish: confirmedEmptyFinish) {
            showEmptyFinishAlert = true
            return
        }
        didFinish = true
        // Patch 238: cancel any coalesced persist still
        // pending, so it cannot fire after the clear below
        // and resurrect the resume marker.
        persistTask?.cancel()
        persistTask = nil
        // Patch 264: the resumable snapshot is cleared and the
        // rest Live Activity ended only AFTER the session save
        // below succeeds. Before, both happened here and the
        // save was `try?` — a failed save lost the finished
        // session AND its snapshot, then showed the wrap-up as
        // if it had saved. On failure the snapshot is rewritten
        // from the current state and the workout stays open.
        // (Patch 183/195 semantics on success are unchanged:
        // no stale return bar, island ends at finish; the
        // cover-dismiss handlers end it again, idempotently.)
        // Patch 454: Patch 385's `groupingAtFinish` snapshot
        // is gone — Patch 438 removed the silent grouping
        // sync it fed (grouping now asks this-workout-only
        // vs future sessions like every structural edit),
        // leaving the local unused (Xcode warning).
        // Truly blank exercises are dropped before anything
        // else: they were never performed, so they save nothing,
        // appear in no comparison, and count toward no totals. A
        // set carrying any weight or reps — ticked or not — keeps
        // its exercise, and so does an exercise with a note or an
        // effort-rated set, even at 0x0 (SM-6). (An exercise with
        // no sets at all is blank by the same rule.)
        // Patch 443: filter into a local copy — mutating live
        // state before the save meant a failed finish lost the
        // blank template rows on retry/resume.
        let exercisesBeforeFinish = exercises
        // Patch 505: a blank superset member dropped here
        // must not leave its partner linked into the next
        // saved exercise; surviving group mates re-link.
        let keptIndices = exercises.indices.filter {
            !exerciseIsBlankOnFinish(exercises[$0])
        }
        let keptLinks = ExerciseReorder.relinkedAfterRemoval(
            linkedWithNext: exercises.map(\.isSupersetWithNext),
            keptIndices: keptIndices)
        exercises = keptIndices.enumerated().map { position, index in
            var kept = exercises[index]
            kept.isSupersetWithNext = keptLinks[position]
            return kept
        }
        // A review keeps its recorded duration; a new session gets
        // the minutes since this view opened.
        // Patch 443: clamp — a restored start days old or
        // future-dated gave huge/negative durations.
        let duration = existingSession?.durationMinutes
            ?? min(max(Int(Date().timeIntervalSince(startTime) / 60), 0), 10_080)
        let priorSameName = dedupedPriorSessions()

        // Patch 84 (W-55): reference-faithful wrap-up rows,
        // exclusion counts, and anyLogged, per `buildWrapData`
        // (index.html L37888–L37933). Done sets = completed
        // sets; counting sets = completed Working/Drop.
        var wrapRows: [WrapUpExerciseRow] = []
        var excludedWarmupSets = 0
        var excludedDeloadSets = 0
        var anyLoggedSets = false
        // Patch 261: fingerprint once for the whole finish
        // pass, not once per exercise.
        let fingerprint = historyFingerprint
        for (exerciseOffset, exercise) in exercises.enumerated() {
            let previous = previousSets(for: exercise, fingerprint: fingerprint)
            let previousWorking = previous.filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            let currentWorking = exercise.sets.filter { ($0.type == .working || $0.type == .drop) && $0.isComplete }
            let doneSets = exercise.sets.filter(\.isComplete)
            if !doneSets.isEmpty { anyLoggedSets = true }
            excludedWarmupSets += doneSets.filter { $0.type == .warmup }.count
            excludedDeloadSets += doneSets.filter { $0.type == .deload }.count
            // Reference-faithful row (see above): every
            // exercise with counting sets gets one, including
            // new exercises and ones with no previous volume.
            // Patch 521: the PR badge follows the live trophy
            // (both-count rule against earlier-days history),
            // on the row carrying it — not the old
            // weight-then-reps comparison against the
            // previous session alone. Duplicate rows of one
            // lift share the one badge.
            if !currentWorking.isEmpty {
                let vol = currentWorking.reduce(0) { $0 + $1.weight * Double($1.reps) }
                let prevVol: Double? = previousWorking.isEmpty
                    ? nil
                    : previousWorking.reduce(0) { $0 + $1.weight * Double($1.reps) }
                let hasPR = livePRTrophyPosition(
                    exerciseIndex: exerciseOffset,
                    fingerprint: fingerprint)?.exerciseIndex == exerciseOffset
                // Patch 186: set detail for the expandable
                // wrap-up rows — completed counting sets
                // paired BY POSITION with the previous
                // session's counting sets (the `previousSets`
                // order: completed, stored order). A missing
                // previous set at a position reads "Last: —".
                let setDetails: [WrapUpSetDetail] = currentWorking.enumerated().map { index, set in
                    let prev = index < previousWorking.count ? previousWorking[index] : nil
                    return WrapUpSetDetail(
                        weight: set.weight, reps: set.reps, seconds: set.seconds,
                        previousWeight: prev?.weight, previousReps: prev?.reps,
                        previousSeconds: prev?.seconds,
                        isHold: isTimedHoldExercise(exercise)
                    )
                }
                wrapRows.append(WrapUpExerciseRow(
                    exerciseId: exercise.exerciseId,
                    feedback: exercise.feedback,
                    exerciseName: exercise.exerciseName, volume: vol,
                    previousVolume: prevVol,
                    isNew: !priorSameName.isEmpty && prevVol == nil,
                    hasPR: hasPR,
                    sets: setDetails
                ))
            }
        }

        if let existingSession {
            // Review: edit THIS session, by identity. Its
            // same-name twin that day is a different
            // workout and is never touched here.
            existingSession.exercises = exercises
            existingSession.durationMinutes = duration
            justFinishedSession = existingSession
        } else {
            // Patch 522 (Michael, Dec 25: two separate
            // "Push" workouts can exist on the same day):
            // a fresh Finish ALWAYS inserts its own
            // session, main or accessory. Before, a fresh
            // main finish reused the same-day same-name
            // record (Patch 279) — finishing "Push" again
            // later that day silently overwrote the
            // morning session, sets and all, with no
            // warning. An empty same-day record is kept
            // too: it is a session the user confirmed
            // finishing empty, not a placeholder this
            // finish may claim. The new session is born
            // with its stable identity (`sessionUUID`),
            // so Review, the snapshot slot, and backup
            // restore can tell the twins apart.
            let session = WorkoutSession(
                date: date, workoutName: workoutName,
                durationMinutes: duration, exercises: exercises,
                isAccessoryWorkout: isAccessory ? true : nil,
                // Patch 723: stamp the mesocycle week now,
                // while it is known — history must not be
                // reinterpreted by a later anchor shift.
                mesocycleWeekLabel: profile?.mesocycleWeekLabel(on: date)
            )
            modelContext.insert(session)
            justFinishedSession = session
        }
        do {
            try modelContext.save()
        } catch {
            // Patch 264: save failed — nothing about this finish
            // may read as saved. Roll the pending insert/edit/
            // deletes back (a retry must not duplicate the
            // session; same rule as `platonSave`), reopen the
            // finish gate, rewrite the resume snapshot from the
            // current in-memory state, and say so plainly. The
            // wrap-up is not shown.
            modelContext.rollback()
            justFinishedSession = nil
            didFinish = false
            exercises = exercisesBeforeFinish
            persistInProgressState()
            showFinishSaveFailedAlert = true
            return
        }
        // Patch 264 (Patch 183/195 on success): the session is
        // saved, so the resumable snapshot clears and the rest
        // Live Activity ends. Patch 512: only THIS workout's
        // snapshot clears — finishing a Review must not
        // delete a different in-progress workout's marker.
        // Patch 522: "this workout" includes the reviewed
        // session's identity, and an ambiguous pre-522
        // Review snapshot is left alone — it may be the
        // same-name twin's marker.
        if let stored = decodeInProgressSnapshot(from: inProgressWorkoutJSON),
           stored.matches(workoutName: workoutName, date: date,
                          isAccessory: isAccessory,
                          reviewedSessionDate: existingSession?.date,
                          reviewedSessionID: existingSession?.sessionUUID),
           !stored.isAmbiguousLegacyReview(in: sessions) {
            inProgressWorkoutJSON = ""
        }
        RestLiveActivity.end()
        // Patch 438: no silent grouping sync at finish —
        // the save-scope ask already decided future sessions.

        // Patch 186: computed after blank filtering, over
        // the session as saved — every kept exercise has at
        // least one set, so an unticked set anywhere (even a
        // note-only exercise's blank set) reads as partial.
        let allSetsComplete = exercises.allSatisfy { !$0.sets.isEmpty && $0.sets.allSatisfy(\.isComplete) }
        wrapUpData = WrapUpData(
            duration: duration, volume: workingVolume,
            hasPreviousCompletion: !priorSameName.isEmpty,
            rows: wrapRows,
            excludedWarmupSets: excludedWarmupSets,
            excludedDeloadSets: excludedDeloadSets,
            anyLoggedSets: anyLoggedSets,
            allSetsComplete: allSetsComplete
        )
        showWrapUp = true
    }
}

// MARK: - Set type badge + picker

private struct SetTypeBadgeButton: View {
    var workingNumber: Int?
    var set: LoggedSet
    var isPR: Bool
    var groupLetter: String? = nil
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if isPR {
                    // `.lset-num.pr` (W-33): 32×32 circle, NO
                    // background, 1.5px amber-65% border, amber
                    // 17px trophy — not a number. The circle
                    // matches the chip column, as the reference
                    // grid cell does.
                    Circle()
                        .stroke(PlatonColor.amber.opacity(0.65), lineWidth: 1.5)
                        .frame(width: 28, height: 28)
                    Image(systemName: "trophy.fill")
                        .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.amber)
                } else {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                        .fill(badgeFill)
                    Text(badgeText)
                        .platonFont(PlatonType.body, weight: badgeWeight)
                        .monospacedDigit()
                        .foregroundStyle(badgeColor)
                }
            }
            // Patch 178: working sets in a superset group carry
            // the group letter ("1A"), so the chip widens 32 →
            // 36pt to fit. W/D/L/PR keep their existing marks
            // and widths. Patch 196: chip height 40 → 32pt, to
            // the reference measurement.
            .frame(width: showsGroupLetter ? 34 : 28, height: 28)
        }
        .buttonStyle(PlatonPressOpacityStyle())
        // Patch 196: the visible chip is 32pt tall, but the
        // button keeps a 44pt hit frame so set-type taps stay easy.
        // Patch 206 (W1-16): the COLUMN is 44pt in a group
        // (32 single) for every set type, matching the table
        // header — non-working group rows no longer shift.
        .frame(width: groupLetter != nil ? 40 : 28, height: 44)
        .accessibilityLabel("Set type: \(setTypeDisplayName). Change set type.")
    }

    private var setTypeDisplayName: String {
        switch set.type {
        case .working: return "Working set"
        case .warmup: return "Warmup set"
        case .drop: return "Drop set"
        case .deload: return "Light / deload set"
        }
    }

    /// Whether this chip shows a group letter: working sets
    /// only, inside a superset group.
    private var showsGroupLetter: Bool { get { set.type == .working && groupLetter != nil } }

    private var badgeText: String {
        switch set.type {
        case .working: return "\(workingNumber ?? 0)\(showsGroupLetter ? groupLetter! : "")"
        case .warmup: return "W"
        case .drop: return "D"
        case .deload: return "L"
        }
    }

    private var badgeWeight: Font.Weight {
        switch set.type {
        case .working: return .bold
        default: return .heavy
        }
    }

    private var badgeFill: Color {
        switch set.type {
        case .working: return PlatonColor.well
        case .warmup: return PlatonColor.stWarm.opacity(0.18)
        case .drop: return PlatonColor.stDrop.opacity(0.18)
        case .deload: return PlatonColor.stLight.opacity(0.18)
        }
    }

    private var badgeColor: Color {
        switch set.type {
        case .working: return PlatonColor.text
        case .warmup: return PlatonColor.stWarm
        case .drop: return PlatonColor.stDrop
        case .deload: return PlatonColor.stLight
        }
    }
}

/// Shared Add/Swap exercise row (UM-32): name + subline, like
/// the library rows. The List pattern is kept (Patch 28): no
/// shared card row carries this shape inside a List.
/// Shared Add/Swap exercise row (W-26): the `.exrow`
/// geometry, shared with the library view via `ExRowView`.
/// Add rows use the 80pt minimum; swap rows 76pt with the
/// `.swap-reason` line.
private struct ExercisePickerRowView: View {
    var entry: ExerciseEntry
    var minHeight: CGFloat = 94
    var swapReason: String? = nil
    var isSelected: Bool = false
    var libAddIsAdded: Bool? = nil
    var onLibAdd: (() -> Void)? = nil

    var body: some View {
        ExRowView(entry: entry, minHeight: minHeight, swapReason: swapReason, isSelected: isSelected, libAddIsAdded: libAddIsAdded, onLibAdd: onLibAdd)
    }
}

/// Superset partner picker (W-22): the reference
/// `#ss-sheet` / `openSupersetSheet` (HTML L5149,
/// L38652+). Subline names the source exercise and the shared
/// card/rest timer; rows are ALL other exercises in the
/// workout (any exercise id except the source's), as
/// `.swap-row`s with the "muscle · N sets" subline. Tapping
/// a row merges the two groups (see `groupSuperset`); the
/// sheet closes. The muscle string is the granular
/// `primaryMuscles.first`, shown through the shared plain
/// display name (Patch 552, closing the W-46 gap).
/// Patch 248: Identifiable source for item-based picker
/// presentation (ghost-transition fix). Patch 248.1:
/// Hashable (synthesized from `index`) — required by
/// `navigationDestination(item:)`.
/// Patch 568: identifiable set target for the set-type /
/// effort picker sheets (item presentation keeps the target
/// through dismissal).
private struct LiveSetTarget: Identifiable {
    let exerciseIndex: Int
    let setIndex: Int
    var id: String { "\(exerciseIndex)-\(setIndex)" }
}

private struct SupersetSourceSelection: Identifiable, Hashable {
    let index: Int
    var id: Int { index }
}

private struct SupersetPickerSheet: View {
    var sourceIndex: Int
    var exercises: [LoggedExercise]
    var onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    private var source: LoggedExercise { exercises[sourceIndex] }

    /// Every other exercise in the workout, by exercise id
    /// (`x.ex !== e.ex`) — including exercises already in
    /// another superset group, which the merge handles.
    private var otherIndices: [Int] {
        exercises.indices.filter { $0 != sourceIndex && exercises[$0].exerciseId != source.exerciseId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                // `#ss-sub`: `.set-note`, margin-top 16 (the
                // parent stack's 8 + 8 here).
                Text("Group \(source.exerciseName) with another exercise in this workout. They will share one card and one rest timer — no logged sets are lost.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
                    .padding(.top, PlatonLayout.space8)
                    .padding(.bottom, PlatonLayout.space6)
                if otherIndices.isEmpty {
                    PlatonEmptyState(message: "There are no other exercises in this workout yet — add one first, then group them.", compact: true, showsIcon: false)
                } else {
                    VStack(spacing: PlatonLayout.gapRow) {
                        ForEach(otherIndices, id: \.self) { index in
                            Button {
                                onPick(index)
                                dismiss()
                            } label: {
                                supersetRow(index)
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                        }
                    }
                }
            }
            .padding(PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: "Create superset")
    }

    /// `.swap-row` (L1907–1916): gap 13, padding 9/16, r24,
    /// min-height 76, surface fill; name 16/600, subline
    /// 14/500 muted, tabular, top 2. The subline is
    /// "muscle · N sets" (the reference row's subline), not
    /// the `ExRowView` equipment subline.
    private func supersetRow(_ index: Int) -> some View {
        let exercise = exercises[index]
        let entry = LiveExerciseLookup.entry(forId: exercise.exerciseId)
        let muscle = entry?.primaryMuscles.first ?? entry?.group
        let setCount = exercise.sets.count
        let subline = muscle.map { "\(muscleDisplayName($0)) · \(setCount) \(setCount == 1 ? "set" : "sets")" } ?? "\(setCount) \(setCount == 1 ? "set" : "sets")"
        return HStack(spacing: PlatonLayout.space11) {
            ExerciseThumbnailView(exerciseId: exercise.exerciseId, size: 55)
            VStack(alignment: .leading, spacing: 0) {
                Text(exercise.exerciseName)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                Text(subline)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space2)
            }
            Spacer()
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
    }
}

/// Patch 283 (QA W13): the "Create custom exercise" row —
/// one card, shared by the exercise browser (browse / pick /
/// swap) and the live workout's Add exercise page, so an
/// exercise missing from the library is never a dead end on
/// any of them. Patch 661: it sits at the BOTTOM of the
/// list — under typed-search results, under the no-results
/// empty state, and as the last row of every empty-query
/// list (the food sheet's Patch 120.1 precedent, kept in
/// empty-query here so creating is still reachable without
/// typing first). It is never pinned at the top, where it
/// spent a row above every list (Dec 29 video).
private struct CreateCustomExerciseRow: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PlatonLayout.space11) {
                Image(systemName: "plus.circle")
                    .platonFont(PlatonType.hero)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 55, height: 55)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Create custom exercise")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                    Text("Not in the library? Add your own.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, PlatonLayout.space2)
                }
                Spacer()
            }
            .padding(.vertical, PlatonLayout.space9)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Create custom exercise")
    }
}

/// Patch 283 (QA W13): create-custom-exercise form, presented
/// as its own sheet from the browser and the Add exercise
/// page (both can sit inside a sheet with no navigation
/// stack, so a push would strand it). Name required and
/// duplicate-blocked plainly, live, before Create is even
/// tappable; primary muscle and equipment are canonical
/// pickers (no free text to drift from the library
/// vocabulary); type decides how sets log. Nothing is
/// pre-picked for muscle/equipment — the app does not guess
/// what the exercise is. On success the host decides what
/// happens next (add to workout, swap in, open detail).
private struct CreateCustomExerciseView: View {
    var initialName: String = ""
    /// Patch 295: editing an existing custom exercise
    /// (same form, same validation; the id never changes).
    var editingEntry: ExerciseEntry? = nil
    /// Patch 570 (#15): non-nil when PUSHED inside a host
    /// stack (library/picker/swap/detail) instead of
    /// presented as a sheet over it — the value is the
    /// chrome's `paintsField` for that host (field in a
    /// tab/live stack, sheetBg in a picker sheet). Nil
    /// keeps the sheet scaffold (no caller remains, but
    /// the form stays presentable either way).
    var pushedPaintsField: Bool? = nil
    /// Patch 570 (#15): explicit one-level exit for the
    /// pushed form, clearing only the host's binding
    /// (Patch 402 rule); nil falls back to `dismiss()`.
    var onExit: (() -> Void)? = nil
    var onCreated: (ExerciseEntry) -> Void

    private func exitPage() {
        if let onExit { onExit() } else { dismiss() }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var primaryMuscle: String?
    @State private var equipment: String?
    @State private var type: CustomExerciseType = .weightReps
    /// Patch 312: standard rep range, typed as numbers.
    /// Pre-filled 8–12 (the usual standard) or the range
    /// already saved on the exercise being edited.
    @State private var repLowerText: String
    @State private var repUpperText: String
    @State private var saveError: String?

    init(initialName: String = "", editingEntry: ExerciseEntry? = nil, pushedPaintsField: Bool? = nil, onExit: (() -> Void)? = nil, onCreated: @escaping (ExerciseEntry) -> Void) {
        self.initialName = initialName
        self.editingEntry = editingEntry
        self.pushedPaintsField = pushedPaintsField
        self.onExit = onExit
        self.onCreated = onCreated
        _name = State(initialValue: editingEntry?.name ?? initialName)
        _primaryMuscle = State(initialValue: editingEntry?.primaryMuscles.first)
        _equipment = State(initialValue: editingEntry?.equipment)
        _type = State(initialValue: editingEntry?.customType ?? .weightReps)
        _repLowerText = State(initialValue: String(editingEntry?.standardRepRange?.lowerBound ?? 8))
        _repUpperText = State(initialValue: String(editingEntry?.standardRepRange?.upperBound ?? 12))
    }

    /// Patch 312: the typed standard, when it is a real
    /// range (1–100, low not above high).
    private var standardRange: ClosedRange<Int>? {
        guard let lower = Int(repLowerText), let upper = Int(repUpperText),
              (1...100).contains(lower), (1...100).contains(upper),
              lower <= upper
        else { return nil }
        return lower...upper
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The exercise already carrying this name, if any — the
    /// duplicate block, shown as the user types.
    private var duplicate: ExerciseEntry? {
        trimmedName.isEmpty ? nil : ExerciseLibrary.existingExercise(named: trimmedName, excludingId: editingEntry?.id)
    }

    private var canCreate: Bool {
        !trimmedName.isEmpty && duplicate == nil
            && primaryMuscle != nil && equipment != nil
            && (type == .timed || standardRange != nil)
    }

    var body: some View {
        Group {
            if let pushedPaintsField {
                // Patch 570 (#15): pushed page — shared
                // chrome, back chevron, swipe-back.
                formContent
                    .platonSheetTopChrome(
                        title: editingEntry == nil ? "Create custom exercise" : "Edit custom exercise",
                        onBack: exitPage,
                        paintsField: pushedPaintsField
                    ) { EmptyView() }
            } else {
                PlatonSheetScaffold(title: editingEntry == nil ? "Create custom exercise" : "Edit custom exercise", onDismiss: exitPage) {
                    formContent
                }
            }
        }
        // Patch 566 (Apple-feel #14): one grabber rule —
        // partial-detent sheets show it (drag-to-dismiss is
        // the affordance), large-only sheets do not, like
        // Apple's. This form is large-only; the grabber it
        // showed promised a drag the detent never gave.
        .presentationDragIndicator(.hidden)
    }

    private var formContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text(editingEntry == nil
                    ? "It joins your exercise library and can be added to any workout or program, just like a built-in exercise."
                    : "Changes apply everywhere this exercise is used. Workouts you already recorded keep their sets.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)

                fieldLabel("Name")
                PlatonTextInput(placeholder: "e.g. Cable Y Raise", text: $name)
                    .frame(minHeight: 44)
                    .onChange(of: name) { _, newValue in
                        if newValue.count > 60 {
                            name = String(newValue.prefix(60))
                        }
                        saveError = nil
                    }
                if let duplicate {
                    Text("An exercise named \(duplicate.name) already exists. Pick a different name.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                        .lineSpacing(3)
                }

                fieldLabel("Primary muscle")
                menuRow(
                    value: primaryMuscle.map(Self.displayMuscle),
                    placeholder: "Choose a muscle",
                    options: ExerciseLibrary.customExerciseMuscles,
                    optionLabel: Self.displayMuscle
                ) { primaryMuscle = $0 }

                fieldLabel("Equipment")
                menuRow(
                    value: equipment,
                    placeholder: "Choose equipment",
                    options: ExerciseLibrary.customExerciseEquipment,
                    optionLabel: { $0 }
                ) { equipment = $0 }

                fieldLabel("Type")
                VStack(spacing: PlatonLayout.gapRow) {
                    ForEach(CustomExerciseType.allCases, id: \.self) { option in
                        PlatonOptionRow(
                            label: option.label,
                            subtitle: option.detail,
                            isSelected: type == option
                        ) { type = option }
                    }
                }

                // Patch 312: the standard rep range —
                // weight-and-reps and bodyweight only;
                // a timed hold has seconds, not reps.
                if type != .timed {
                    fieldLabel("Standard reps")
                    HStack(spacing: PlatonLayout.space10) {
                        PlatonPInput(placeholder: "8", text: $repLowerText, width: 72, keyboardType: .numberPad, accessibilityName: "Standard reps, low end")
                        Text("to")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                        PlatonPInput(placeholder: "12", text: $repUpperText, width: 72, keyboardType: .numberPad, accessibilityName: "Standard reps, high end")
                        Text("reps")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                        Spacer()
                    }
                    .onChange(of: repLowerText) { _, newValue in
                        repLowerText = String(newValue.filter(\.isNumber).prefix(3))
                        saveError = nil
                    }
                    .onChange(of: repUpperText) { _, newValue in
                        repUpperText = String(newValue.filter(\.isNumber).prefix(3))
                        saveError = nil
                    }
                    Text(standardRange == nil
                        ? "Enter a range like 8 to 12 — the low number can't be above the high one."
                        : "Your target for every set. Adding this exercise to a program or workout starts from this range.")
                        .platonFont(PlatonType.sub, weight: standardRange == nil ? .semibold : .medium)
                        .foregroundStyle(standardRange == nil ? PlatonColor.danger : PlatonColor.muted)
                        .lineSpacing(3)
                }

                if let saveError {
                    Text(saveError)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                        .lineSpacing(3)
                }

                Button(editingEntry == nil ? "Create exercise" : "Save changes") { create() }
                    .platonPrimary()
                    .disabled(!canCreate)
                    .padding(.top, PlatonLayout.space6)
                if !canCreate && duplicate == nil {
                    Text(editingEntry == nil
                        ? "Add a name, a primary muscle, equipment, and a standard rep range to create it."
                        : "Add a name, a primary muscle, equipment, and a standard rep range to save it.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(PlatonLayout.margin)
        }
        .scrollDismissesKeyboard(.interactively)
        // Patch 571 (#17): Return chains Name -> standard
        // reps (the menus between are not fields).
        .platonReturnAdvances()
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .platonFont(PlatonType.body, weight: .semibold)
            .tracking(PlatonType.trackingRow)
            .foregroundStyle(PlatonColor.text)
            .padding(.top, PlatonLayout.space6)
    }

    /// Canonical muscle names are stored lowercase; the form
    /// shows the shared plain display name (Patch 552), the
    /// stored value untouched.
    private static func displayMuscle(_ muscle: String) -> String {
        muscleDisplayName(muscle)
    }

    /// One picker row: current value (or placeholder) +
    /// chevron, opening the canonical options as a menu.
    /// 52pt floor, surface card, form-field radius.
    private func menuRow(
        value: String?,
        placeholder: String,
        options: [String],
        optionLabel: @escaping (String) -> String,
        onPick: @escaping (String) -> Void
    ) -> some View {
        Menu {
            // Patch 567 (#7): checkmark on the current pick;
            // no pick yet (nil) shows none.
            Picker(placeholder, selection: Binding(
                get: { value ?? "" },
                set: { onPick($0) }
            )) {
                ForEach(options, id: \.self) { option in
                    Text(optionLabel(option)).tag(option)
                }
            }
        } label: {
            HStack(spacing: PlatonLayout.space6) {
                Text(value ?? placeholder)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(value == nil ? PlatonColor.muted : PlatonColor.text)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
            .padding(.vertical, PlatonLayout.space11)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    private func create() {
        guard let primaryMuscle, let equipment else { return }
        let result: Result<ExerciseEntry, ExerciseLibrary.CustomExerciseError>
        if let editingEntry {
            result = ExerciseLibrary.updateCustomExercise(
                id: editingEntry.id,
                name: trimmedName,
                primaryMuscle: primaryMuscle,
                equipment: equipment,
                type: type,
                repRange: type == .timed ? nil : standardRange
            )
        } else {
            result = ExerciseLibrary.createCustomExercise(
                name: trimmedName,
                primaryMuscle: primaryMuscle,
                equipment: equipment,
                type: type,
                repRange: type == .timed ? nil : standardRange
            )
        }
        switch result {
        case .success(let entry):
            onCreated(entry)
            exitPage()
        case .failure(.duplicateName(let existingName)):
            saveError = "An exercise named \(existingName) already exists. Pick a different name."
        case .failure(.emptyName):
            saveError = "Give the exercise a name first."
        case .failure(.invalidRepRange):
            saveError = "Enter a standard rep range like 8 to 12."
        case .failure:
            saveError = "That exercise could not be saved. Try again."
        }
    }
}

private struct AddExerciseSheet: View {
    /// The workout the exercises are being added to, for the
    /// `#lib-mode-note` (W-24). Defaults to "" so other call
    /// sites keep compiling; the live destination passes the
    /// real workout name.
    var workoutName: String = ""
    var onAdd: (ExerciseEntry) -> Void
    /// Fires when a selected exercise is toggled off. Nil
    /// means toggling off is impossible (the pill still
    /// shows the state, but taps only add). The live
    /// destination passes the removal handler.
    var onRemove: ((ExerciseEntry) -> Void)? = nil
    /// Exercise ids already in the live session when the
    /// sheet opened: those rows start as "Added ✓".
    var initialSelectedIds: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Ids toggled ON during this visit (union with the
    /// initial set, minus `removedIds`, is the selection).
    @State private var addedIds: Set<String> = []
    /// Initially-selected ids toggled OFF during this visit.
    @State private var removedIds: Set<String> = []
    @State private var detailEntry: ExerciseEntry?
    /// Patch 206 (F173): a selected exercise whose removal is
    /// awaiting confirmation — toggling off used to remove
    /// (and overwrite the snapshot) on a single tap.
    @State private var pendingRemoval: ExerciseEntry?
    /// Patch 283 (QA W13): create-custom-exercise sheet.
    @State private var showCreateCustom = false

    private var results: [ExerciseEntry] {
        ExerciseLibrary.search(query)
    }

    /// Patch 535: the no-results empty state names the
    /// search it could not match.
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Selection is membership: an exercise is selected when
    /// it was already in the session and not toggled off, or
    /// toggled on during this visit. Selection can never
    /// duplicate an exercise.
    private func isSelected(_ entry: ExerciseEntry) -> Bool {
        (initialSelectedIds.contains(entry.id) && !removedIds.contains(entry.id)) || addedIds.contains(entry.id)
    }

    /// The `.lib-add` toggle: the pill is the toggle control.
    /// Tapping a selected exercise removes it (via
    /// `onRemove`, when provided); tapping again adds it
    /// back. Rows update in place — the picker keeps its
    /// scroll position and never dismisses on a toggle.
    private func toggle(_ entry: ExerciseEntry) {
        if isSelected(entry) {
            // Patch 206 (F173): confirm before removing.
            if onRemove != nil {
                pendingRemoval = entry
                return
            }
            performToggleOff(entry)
        } else {
            if initialSelectedIds.contains(entry.id) {
                removedIds.remove(entry.id)
            } else {
                addedIds.insert(entry.id)
            }
            onAdd(entry)
        }
    }

    private func performToggleOff(_ entry: ExerciseEntry) {
        if initialSelectedIds.contains(entry.id) {
            removedIds.insert(entry.id)
        } else {
            addedIds.remove(entry.id)
        }
        onRemove?(entry)
    }

    // Pushed page (Patch 28): no own NavigationStack — the live
    // workout pushes this onto its single NavigationStack. The
    // search field is the ONE shared pill field; rows use the
    // `.exrow` geometry (W-26), shared with the library view
    // via `ExercisePickerRowView`. Rows carry the `.lib-add`
    // toggle pill (`.lib-sel` link-soft fill when selected);
    // tapping a ROW (outside the pill) opens the exercise
    // detail — the pill is a real Button inside the row, so
    // the row tap is a gesture, not a nested Button.
    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 728 (visual decision 4, ex-683): live
            // Add exercise opens keyboard-DOWN like Add
            // Food and Add beverage — list first, tap
            // search to type.
            PlatonSearchField(placeholder: "Search exercises", text: $query)
            // `#lib-mode-note` (W-24, JS L38797): `.sheet-note`,
            // margin-top 26 — composed as the 12pt stack spacing
            // + the note's 14pt top padding.
            Text("Adding to \(workoutName) — tap Add to put an exercise in the workout; tap Added ✓ again to take it back out. Tap a row to view the exercise.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, PlatonLayout.space11)
            // Patch 97: the ScrollView is ALWAYS rendered, with
            // the results or the no-match note inside it — so the
            // page always fills the full height and the field
            // background paints the whole screen. (Patch 96's
            // stretch-the-note frame did not take effect on the
            // phone.) The 96pt bottom clearance lives INSIDE the
            // scroll content as bottom padding, not as padding
            // under the ScrollView: padding under it shortened
            // the visible list window by that much while the
            // keyboard was up, slicing rows mid-card well above
            // the keyboard.
            // Patch 98: the list runs to the bottom edge of the
            // screen — the container safe area (home-indicator
            // strip) is ignored, so no bare band sits below the
            // last row. The keyboard inset is still respected,
            // so with the keyboard up the list ends at the
            // keyboard as before.
            ScrollView {
                VStack(spacing: 0) {
                    if results.isEmpty {
                        // Patch 535: proper empty state — icon,
                        // the unmatched search named, and a
                        // Clear search pill that clears the
                        // query only (results recompute from
                        // the same `query`, so empty and
                        // results still never co-show). Patch
                        // 661: the create-custom row below the
                        // empty state is the add-your-own path.
                        PlatonEmptyState(
                            icon: "magnifyingglass",
                            title: trimmedQuery.isEmpty ? "No exercises yet" : "No exercises match \"\(trimmedQuery)\"",
                            message: "Check the spelling, or try fewer words.",
                            actionTitle: trimmedQuery.isEmpty ? nil : "Clear search",
                            action: { query = "" }
                        )
                    } else {
                        LazyVStack(spacing: PlatonLayout.gapRow) {
                            ForEach(results, id: \.id) { entry in
                                ExercisePickerRowView(
                                    entry: entry,
                                    isSelected: isSelected(entry),
                                    libAddIsAdded: isSelected(entry),
                                    onLibAdd: { toggle(entry) }
                                )
                                .contentShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
                                .platonPressHighlight(cornerRadius: PlatonLayout.radiusRow) // Patch 567 (#1)
                                .onTapGesture { detailEntry = entry }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityLabel("\(entry.name). Open form guide.")
                            }
                        }
                    }
                    // Patch 661: create-custom is the last
                    // row — under the typed results, under
                    // the no-results empty state, and at the
                    // foot of the empty-query alphabetical
                    // list. Never pinned at the top.
                    CreateCustomExerciseRow { showCreateCustom = true }
                        .padding(.top, PlatonLayout.gapRow)
                        // Patch 733: margin only — this
                        // sheet sits over the tab pill;
                        // the shell clearance resets at
                        // the live cover boundary.
                        .padding(.bottom, PlatonLayout.margin)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // Patch 527: search swaps cut, never cross-fade —
            // the empty note and the results must never be on
            // screen together (Dec 25 video).
            .animation(nil, value: query)
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .padding([.top, .leading, .trailing], PlatonLayout.margin)
        .platonSheetTopChrome(title: "Add exercise")
        .overlay {
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($pendingRemoval),
                    title: "Remove this exercise?",
                    message: pendingRemoval.map {
                        "\($0.name) and its sets will be removed from this workout. Re-adding it during this workout restores them."
                    } ?? "",
                    confirmLabel: "Remove",
                    destructive: true,
                    onConfirm: {
                        if let entry = pendingRemoval {
                            performToggleOff(entry)
                        }
                    },
                    clear: { pendingRemoval = nil })
        }
        .navigationDestination(item: $detailEntry) { entry in
            // Patch 402: back to the exercise list, one level.
            ExerciseDetailView(entry: entry, onBack: { detailEntry = nil })
        }
        // Patch 283 (QA W13): the search text prefills the
        // name; a created exercise goes straight into this
        // workout and the search narrows to it, showing its
        // Added state — no hunting for the new row.
        // Patch 570 (#15): pushed in the live stack.
        .navigationDestination(isPresented: $showCreateCustom) {
            CreateCustomExerciseView(
                initialName: query.trimmingCharacters(in: .whitespacesAndNewlines),
                pushedPaintsField: true,
                onExit: { showCreateCustom = false }
            ) { entry in
                toggle(entry)
                query = entry.name
            }
        }
        // Patch 602: no Done pill — swipe the keyboard
        // down or tap a row (Apple way).
    }
}

struct SwapExerciseSheet: View {
    /// The exercise being swapped out, as id + name only —
    /// the sheet never reads anything else about it. The
    /// `current:` init keeps the live view's call site
    /// compiling; the preview menu uses the id/name init
    /// (Patch 99.6).
    var currentExerciseId: String
    var currentExerciseName: String
    /// Patch 206 (F178): exercises already in the workout,
    /// excluded from swap candidates. Defaulted empty so
    /// existing call sites (preview menus) keep compiling.
    var excludedExerciseIds: Set<String> = []
    var onSwap: (ExerciseEntry) -> Void

    /// Patch 260: recorded history feeding the 8-week swap
    /// ranking. Read here so browse/pick surfaces never pay
    /// for the query.
    @Query(sort: \WorkoutSession.date) private var sessions: [WorkoutSession]
    /// Patch 657: the header X closes the sheet. Every
    /// call site presents this as a sheet root (live,
    /// preview plan/session, day editor), so `dismiss()`
    /// is the sheet's own exit; picking a row still
    /// dismisses through the call site as before.
    @Environment(\.dismiss) private var dismiss

    init(current: LoggedExercise, excludedExerciseIds: Set<String> = [], onSwap: @escaping (ExerciseEntry) -> Void) {
        self.currentExerciseId = current.exerciseId
        self.currentExerciseName = current.exerciseName
        self.excludedExerciseIds = excludedExerciseIds
        self.onSwap = onSwap
    }

    init(exerciseId: String, exerciseName: String, excludedExerciseIds: Set<String> = [], onSwap: @escaping (ExerciseEntry) -> Void) {
        self.currentExerciseId = exerciseId
        self.currentExerciseName = exerciseName
        self.excludedExerciseIds = excludedExerciseIds
        self.onSwap = onSwap
    }

    // The tiered candidates, the tier scoring, and the
    // normalized-parent matching live in the shared browser
    // (Patch 99.11) — the tiers are unchanged; only their
    // presentation changed (sections, search, drill-down).
    // `normalizedParentMuscle` is a file-scope helper now,
    // shared by the tiers and the bucket mapping.

    // Sheet content (Patch 99.11): the shared browser in swap
    // mode — the reference "Select exercise" sheet. Presented
    // as a partial sheet by every call site (preview menus,
    // live menu); the sheet chrome lives at the call site, so
    // this view carries no pushed-page chrome. Tapping a row
    // swaps it in and the call site dismisses.
    var body: some View {
        // Patch 570 (#15): the sheet owns a stack now, so
        // create-custom (and the detail) push inside it
        // instead of sheeting over it. The browser root
        // hides the system bar, as before; pushed pages
        // carry the shared chrome. Sheet look at rest is
        // unchanged (sheetBg presentation background).
        PlatonInstantNavigationStack {
            ExerciseBrowserView(
                mode: .swap(currentExerciseId: currentExerciseId, currentExerciseName: currentExerciseName),
                onSelect: { entry in onSwap(entry) },
                bottomPadding: 24,
                searchPlaceholder: "Search exercises (e.g. squats)",
                excludedExerciseIds: excludedExerciseIds,
                swapHistory: sessions.map { (date: $0.date, exercises: $0.exercises) },
                onClose: { dismiss() }
            )
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
        }
        // Patch 527: the sheet keeps its frame when the search
        // keyboard rises/falls — keyboard avoidance shrank
        // the list and slid the sheet up, then dropped it
        // back with a jump on Done (Dec 25 video). The Done
        // pill still floats above the keyboard; the list
        // simply runs behind it until Done/scroll-dismiss.
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

/// Full notes history for one exercise, as a pushed page
/// (Patch 28): no own NavigationStack — the live workout pushes
/// this onto its single NavigationStack. Notes are editable and
/// deletable here (Sweep 3 N-13 was open: the history was
/// read-only). Editing writes the note back onto the recorded
/// session's exercise and saves it, exactly as a Review re-save
/// writes its exercises; deleting clears the note but keeps the
/// session and its sets. The newest note is first; indices are
/// identity because two sessions can share a day.
private struct NotesHistoryView: View {
    var exercise: LoggedExercise
    var sessions: [WorkoutSession]
    /// Called when a note is added from the `.notes-add` row.
    /// The live-workout destination passes a closure writing
    /// the note onto the live exercise; when nil, the fallback
    /// below writes to the newest recorded session instead.
    /// Nil means "no live destination": the fallback applies.
    /// Patch 402: explicit one-level back (see
    /// `ExerciseDetailView.onBack`); nil = `dismiss()`.
    /// Declared before `onAddNote` so the live-workout
    /// call site's trailing closure still binds `onAddNote`.
    var onBack: (() -> Void)? = nil
    var onAddNote: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var editingIndex: Int?
    @State private var draftText = ""
    @State private var pendingDeleteIndex: Int?
    @State private var showDeleteAlert = false
    @State private var newNoteText = ""
    @State private var noteSaveMessage: String?
    /// Notes added during this sheet visit, newest first.
    /// There is no standalone notes store: a note added here
    /// lives in the live exercise (via `onAddNote`) or in the
    /// newest recorded session (fallback) and is ALSO shown
    /// here from this local list, because neither destination
    /// re-renders this sheet's recorded list on its own. An
    /// entry is hidden once the same text appears in the
    /// recorded list (the fallback write landing), so it is
    /// never shown twice.
    @State private var localAddedNotes: [(date: Date, note: String)] = []

    /// Locally added notes not yet visible in the recorded
    /// list (text-equality dedupe against recorded notes).
    private var visibleLocalNotes: [(date: Date, note: String)] {
        localAddedNotes.filter { local in
            !notes.contains { $0.note == local.note }
        }
    }

    /// Each note with the session and exercise position it came
    /// from, so an edit/delete can write back to that exact
    /// recorded exercise (same-day duplicate sessions stay
    /// distinct by session object + exercise index).
    private var notes: [(session: WorkoutSession, exerciseIndex: Int, date: Date, note: String)] {
        var collected: [(WorkoutSession, Int, Date, String)] = []
        for session in sessions {
            for (index, logged) in session.exercises.enumerated() {
                if logged.exerciseId == exercise.exerciseId,
                   let note = logged.note, !note.isEmpty {
                    collected.append((session, index, session.date, note))
                }
            }
        }
        return collected.sorted { $0.2 > $1.2 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Notes for \(exercise.exerciseName)")
                    .platonFont(PlatonType.title3, weight: .bold)
                // `.notes-add` (W-44): input + link-bg button
                // row at the top, after the title. The input is
                // surface with a line border, r12, 16, 12/14
                // padding; the button is the link-bg gradient +
                // link-ink, 700/16, 12/18 padding, 48pt
                // min-height, r12, label "Add". Its margin-top
                // 12 is the parent stack's spacing.
                HStack(spacing: PlatonLayout.gapRow) {
                    TextField("Add a note...", text: $newNoteText, axis: .vertical)
                        .accessibilityLabel("New note for \(exercise.exerciseName)")
                        .platonFont(PlatonType.body)
                        .padding(.vertical, PlatonLayout.gap)
                        .padding(.horizontal, PlatonLayout.pillPadH)
                        .background(PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                    Button("Add") { addNote() }
                        .platonFont(PlatonType.body, weight: .bold)
                        .padding(.vertical, PlatonLayout.gap)
                        .padding(.horizontal, PlatonLayout.cardPadH)
                        .frame(minHeight: 44)
                        .background(PlatonGradient.primaryButton)
                        .foregroundStyle(PlatonColor.buttonInk)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                        .buttonStyle(PlatonPressOpacityStyle())
                        .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityHint(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Write a note first, then add it." : "")
                }
                if let noteSaveMessage {
                    Text(noteSaveMessage)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
                if notes.isEmpty, visibleLocalNotes.isEmpty {
                    // Patch 100 Delta 3 (beauty #11): avatar
                    // form; the note composer above is the
                    // existing action.
                    PlatonEmptyState(icon: "philosopher", title: "No notes yet", message: "No notes recorded for this exercise yet.")
                } else {
                    VStack(spacing: PlatonLayout.gapRow) {
                        ForEach(visibleLocalNotes.indices, id: \.self) { localIndex in
                            localNoteRow(note: visibleLocalNotes[localIndex])
                        }
                        ForEach(notes.indices, id: \.self) { index in
                            noteRow(index: index)
                        }
                    }
                }
            }
            .padding(PlatonLayout.margin)
        }
        // Patch 734: this page pushes inside the live
        // workout cover, whose Patch 715 dismissal sits on
        // the live scroll view — a pushed destination is
        // not its descendant, so it never reached the note
        // composer here. State it on this scroll view.
        .scrollDismissesKeyboard(.interactively)
        .platonSheetTopChrome(title: "Notes history", onBack: onBack) { EmptyView() } // Patch 402
        .overlay {
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showDeleteAlert,
                    title: "Delete this note?",
                    message: "The note will be removed. The recorded session and its sets are kept.",
                    confirmLabel: "Delete",
                    destructive: true,
                    onConfirm: {
                        if let index = pendingDeleteIndex { deleteNote(at: index) }
                    },
                    clear: {
                        pendingDeleteIndex = nil
                        showDeleteAlert = false
                    })
        }
    }

    /// Adds the typed note: the live destination writes it
    /// onto the live exercise, otherwise the fallback writes
    /// it to the newest recorded session holding this
    /// exercise (set when empty, prepended when a note
    /// already exists — the model holds one note per
    /// exercise). Either way the note also joins the local
    /// list so it is visible in this sheet visit.
    private func addNote() {
        let trimmed = newNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        noteSaveMessage = nil
        if let onAddNote {
            onAddNote(trimmed)
        } else {
            var saved = false
            // Newest recorded session holding this exercise,
            // whether or not it already has a note (the
            // recorded-notes list alone would miss a
            // noteless newest session).
            for session in sessions.sorted(by: { $0.date > $1.date }) {
                guard let exIndex = session.exercises.firstIndex(where: { $0.exerciseId == exercise.exerciseId }) else { continue }
                var exercises = session.exercises
                let existing = exercises[exIndex].note
                exercises[exIndex].note = existing.map { "\(trimmed)\n\($0)" } ?? trimmed
                session.exercises = exercises
                saved = modelContext.platonSaveChecked()
                break
            }
            // Patch 279 (QA W15): no recorded session (or a
            // failed save) means the note has no home — say
            // so and keep the text, never fake a saved card.
            guard saved else {
                noteSaveMessage = "This note couldn't be saved yet — notes attach to a recorded session for this exercise. Finish a workout with it first, then add the note."
                return
            }
        }
        localAddedNotes.insert((Date(), trimmed), at: 0)
        newNoteText = ""
    }

    /// A just-added note card: same `.note-card` geometry as
    /// recorded notes, date only (no session, hence no `.nw`
    /// workout name and no edit/delete — the note's home is
    /// the live exercise or the newest session).
    private func localNoteRow(note: (date: Date, note: String)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(note.date, style: .date)
                .platonFont(PlatonType.footnote, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
            Text(note.note)
                .platonFont(PlatonType.body)
                .lineSpacing(3)
                .padding(.top, PlatonLayout.space6)
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    private func noteRow(index: Int) -> some View {
        let item = notes[index]
        // Header + content stack with explicit top margins
        // (spacing 0): `.nh` row — date left, `.nw`
        // workout name right (muted 14/500) when the session
        // has one; `.nt` margin-top 6; edit input
        // margin-top 8; action rows margin-top 8.
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(item.date, style: .date)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
                Spacer()
                if !item.session.workoutName.isEmpty {
                    Text(item.session.workoutName)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                // Patch 685: Edit/Delete in press-and-hold
                // + kebab (non-editing only, so the text
                // field's own long-press is untouched).
                if editingIndex != index {
                    Menu { noteMenuItems(index: index, note: item.note) } label: {
                        PlatonKebabGlyph()
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .accessibilityLabel("Note options")
                }
            }
            if editingIndex == index {
                // `.note-edit-in` (W-44): surface-2, line
                // border, r12, 11/12 padding.
                TextField("Note", text: $draftText, axis: .vertical)
                    .accessibilityLabel("Edit note")
                    .platonFont(PlatonType.body)
                    .padding(.vertical, PlatonLayout.space11)
                    .padding(.horizontal, PlatonLayout.margin)
                    .background(PlatonColor.surfaceSecondary)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                    .padding(.top, PlatonLayout.space8)
                // `.note-acts` (W-44): flex 1, surface-2, line
                // border, r12, 600/14, 12/10 padding, 52pt
                // min-height. Save is a plain surface-2
                // `.note-acts` button (was the link gradient);
                // Cancel stays plain. No shared button
                // composition, so no 52pt/700 stacking.
                HStack(spacing: PlatonLayout.gapRow) {
                    Button("Save") { saveEdit(at: index) }
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .padding(.vertical, PlatonLayout.gap)
                        .padding(.horizontal, PlatonLayout.compactPadH)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(PlatonColor.surfaceSecondary)
                        .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                        .buttonStyle(PlatonPressOpacityStyle())
                        .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityHint(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Write the note first, then save it." : "")
                    Button("Cancel") {
                        editingIndex = nil
                        draftText = ""
                    }
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .padding(.vertical, PlatonLayout.gap)
                    .padding(.horizontal, PlatonLayout.compactPadH)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PlatonColor.surfaceSecondary)
                    .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
                }
                .padding(.top, PlatonLayout.space8)
            } else {
                // `.nt` (W-44): 16 with 1.45 line-height
                // (lineSpacing 3 is the approximation).
                Text(item.note)
                    .platonFont(PlatonType.body)
                    .lineSpacing(3)
                    .padding(.top, PlatonLayout.space6)
            }
        }
        // `.note-card` (W-44): surface fill, transparent border
        // (no stroke), r18, 14/16 padding. Local geometry — the
        // shared `PlatonCard` (r28, 14/16, glass) is not used.
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        // Patch 685: anchored press-and-hold, non-editing
        // only. Tap behaviour unchanged (none).
        .platonContextMenu(isEnabled: editingIndex != index) {
            noteMenuItems(index: index, note: item.note)
        }
        .accessibilityActions {
            if editingIndex != index {
                Button("Edit note") {
                    editingIndex = index
                    draftText = item.note
                }
                Button("Delete note", role: .destructive) {
                    pendingDeleteIndex = index
                    showDeleteAlert = true
                }
            }
        }
    }

    /// Patch 685: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func noteMenuItems(index: Int, note: String) -> some View {
        Button {
            editingIndex = index
            draftText = note
        } label: { Label("Edit", systemImage: "pencil") }
        Button(role: .destructive) {
            pendingDeleteIndex = index
            showDeleteAlert = true
        } label: { Label("Delete", systemImage: "trash") }
        .tint(PlatonColor.danger)
    }

    private func saveEdit(at index: Int) {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, index < notes.count else { return }
        let item = notes[index]
        var exercises = item.session.exercises
        guard item.exerciseIndex < exercises.count else { return }
        exercises[item.exerciseIndex].note = trimmed
        item.session.exercises = exercises
        // Patch 295: keep the draft open on failure.
        guard modelContext.platonSaveChecked() else { return }
        editingIndex = nil
        draftText = ""
    }

    private func deleteNote(at index: Int) {
        guard index < notes.count else { return }
        let item = notes[index]
        var exercises = item.session.exercises
        guard item.exerciseIndex < exercises.count else { return }
        exercises[item.exerciseIndex].note = nil
        item.session.exercises = exercises
        modelContext.platonSaveChecked()
        editingIndex = nil
        draftText = ""
    }
}

// MARK: - Target muscles: paired FRONT / BACK figures

/// A muscle region: where its highlight sits, on which figure.
/// Internal (not private) so tests can assert the figure side for
/// every mapped muscle string.
struct MuscleRegion {
    var figure: FigureSide
    var x: CGFloat // 0...1
    var y: CGFloat // 0...1
    var width: CGFloat
    var height: CGFloat

    enum FigureSide { case front, back }
}

/// Region lookup, checked against all 150 distinct muscle
/// strings in exercises.json (Patch 143 measurement, Dec 12,
/// 2026: 359 entries, 150 strings, zero case variants). Order
/// matters: specific checks (posterior delt, serratus, neck
/// flexor vs extensor, hip flexor/tensor fasciae,
/// hamstrings/glutes/biceps femoris/hip abductors,
/// calves/ankle, lateral delt/triceps, forearm, traps, and the
/// Patch 143 guards — "hip stabilisers", adductor "longus"/
/// "brevis", "quadratus lumborum") run before the generic
/// shoulder/back/chest/"lat"/"ab"/"bicep" checks that would
/// otherwise swallow them — several real strings contain those
/// substrings inside other words ("latae", "stabilisers",
/// "abductors", "femoris"). Strings that are not muscles at all
/// (recovery/mobility markers, circulation, coordination,
/// flexibility, and generic "arms"/"legs" labels) intentionally
/// return nil: they get a share row but no figure highlight,
/// rather than a faked highlight. Internal (not private) so
/// tests can assert the mapping for every muscle string.
func region(for muscle: String) -> MuscleRegion? {
    let name = muscle.lowercased()
    // Non-muscle markers first: "circulation" would otherwise
    // match the "lat" substring and highlight the lats.
    if name.contains("circulation") || name.contains("coordination") || name.contains("flexibility") || name.contains("recovery/mobility") {
        return nil
    }
    if name.contains("serratus") {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.28, width: 0.14, height: 0.10)
    }
    if name.contains("posterior delt") || name.contains("posterior deltoid") || name.contains("rear delt") || name.contains("rear deltoid") {
        return MuscleRegion(figure: .back, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("neck extensor") || name.contains("cervical") || name.contains("splenius") || name.contains("semispinalis") {
        return MuscleRegion(figure: .back, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    if name.contains("neck flexor") || name.contains("sternocleidomastoid") || name.contains("scalenes") {
        return MuscleRegion(figure: .front, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    if name.contains("levator") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.16, width: 0.32, height: 0.08)
    }
    if name.contains("neck") {
        return MuscleRegion(figure: .front, x: 0.38, y: 0.08, width: 0.24, height: 0.08)
    }
    // Specific checks BEFORE the generic "lat"/"ab"/"bicep"
    // checks below: "tensor fasciae latae" contains "lat",
    // "biceps femoris" contains "bicep", "hip abductors" and
    // "ankle stabilisers" contain "ab" — the generic checks
    // would put all four on the wrong figure.
    if name.contains("hip flexor") || name.contains("tensor fasciae") {
        return MuscleRegion(figure: .front, x: 0.36, y: 0.48, width: 0.28, height: 0.08)
    }
    if name.contains("hamstring") || name.contains("glute")
        || name.contains("semimembranosus") || name.contains("semitendinosus")
        || name.contains("biceps femoris") || name.contains("hip abductor") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.48, width: 0.32, height: 0.14)
    }
    if name.contains("calf") || name.contains("calves") || name.contains("gastrocnemius")
        || name.contains("soleus") || name.contains("peroneal") || name.contains("ankle") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.76, width: 0.32, height: 0.16)
    }
    if name.contains("chest") || name.contains("pector") || name.contains("pecs") || name.contains("pec major") || name.contains("clavicular") || name.contains("sternal") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.20, width: 0.32, height: 0.12)
    }
    // Patch 143 (F80) guards — specific strings BEFORE the
    // generic branches below, in both this function and
    // `muscleTileAssetName`, in the same order:
    // - "hip stabilisers" (single-leg hip thrust) contains "ab"
    //   in "stabilisers" and would land on the abs; it is hip
    //   stabiliser work, so it takes the glute/hip-abductor
    //   region, not the abs.
    // - "longus"/"brevis" in adductor context (the hip-adduction
    //   machine's "longus/brevis": adductor longus/brevis) would
    //   hit the forearm branch's "longus" check; it takes the
    //   adductor region. A bare "longus" with no adductor/brevis
    //   context still falls through to the forearm branch.
    // - "quadratus lumborum" (side bend) would hit the lat/back
    //   branch's "quadratus" check; it is a deep lumbar muscle,
    //   so it takes its own low-back rect, not the lats rect.
    if name.contains("hip stabilisers") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.48, width: 0.32, height: 0.14)
    }
    if name.contains("longus") && (name.contains("brevis") || name.contains("adductor")) {
        return MuscleRegion(figure: .front, x: 0.40, y: 0.62, width: 0.20, height: 0.12)
    }
    if name.contains("quadratus lumborum") {
        return MuscleRegion(figure: .back, x: 0.36, y: 0.34, width: 0.28, height: 0.12)
    }
    // "Lateral" must not fall into the generic "lat" back check
    // below: lateral deltoids are front (shoulder) and lateral
    // triceps heads are back (arm) — neither is the torso.
    if name.contains("lateral") && (name.contains("delt") || name.contains("deltoid") || name.contains("shoulder")) {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("lateral") && name.contains("tricep") {
        return MuscleRegion(figure: .back, x: 0.72, y: 0.24, width: 0.12, height: 0.14)
    }
    // Patch 143: the traps check precedes the lat/back branch
    // below, mirroring `muscleTileAssetName` (Patch 123.1 put it
    // there only; `region(for:)` still folded traps into the
    // torso rect). Traps get their own upper-back band instead.
    if name.contains("trap") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.14, width: 0.32, height: 0.10)
    }
    if name.contains("lat") || name.contains("back") || name.contains("trap") || name.contains("rhomb")
        || name.contains("erector") || name.contains("teres") || name.contains("infraspinatus")
        || name.contains("supraspinatus") || name.contains("rotator") || name.contains("quadratus") {
        return MuscleRegion(figure: .back, x: 0.34, y: 0.20, width: 0.32, height: 0.22)
    }
    if name.contains("shoulder") || name.contains("delt") {
        return MuscleRegion(figure: .front, x: 0.28, y: 0.16, width: 0.44, height: 0.08)
    }
    if name.contains("bicep") || name.contains("brachialis") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.24, width: 0.12, height: 0.14)
    }
    if name.contains("tricep") || name.contains("anconeus") {
        return MuscleRegion(figure: .back, x: 0.72, y: 0.24, width: 0.12, height: 0.14)
    }
    // Forearm before the generic "ab" check: "brachioradialis
    // (stabiliser)" contains "ab" in "stabiliser" and belongs on
    // the forearm, not the abs.
    if name.contains("forearm") || name.contains("brachioradialis") || name.contains("grip")
        || name.contains("finger") || name.contains("wrist") || name.contains("hand intrinsic")
        || name.contains("longus") {
        return MuscleRegion(figure: .front, x: 0.16, y: 0.40, width: 0.12, height: 0.10)
    }
    if name.contains("ab") || name.contains("core") || name.contains("obliq") {
        return MuscleRegion(figure: .front, x: 0.36, y: 0.36, width: 0.28, height: 0.16)
    }
    if name.contains("hip adductor") || name.contains("adductor") || name.contains("pectineus") || name.contains("gracilis") {
        return MuscleRegion(figure: .front, x: 0.40, y: 0.62, width: 0.20, height: 0.12)
    }
    if name.contains("quad") {
        return MuscleRegion(figure: .front, x: 0.34, y: 0.56, width: 0.32, height: 0.20)
    }
    return nil
}

/// Muscle-card artwork for a muscle name (Patch 421):
/// the `.imageset` name in `Assets.xcassets`, or nil when no
/// tile art exists for the muscle — the caller falls back to
/// the code-drawn zoomed figure. The predicate ORDER mirrors
/// `region(for:)` deliberately, branch for branch, so the tile
/// and the fallback figure never disagree about which body part
/// a name means (the "biceps femoris", "tensor fasciae latae",
/// "hip abductor", "ankle stabiliser", and "brachioradialis"
/// traps all resolve the same way in both; Patch 143 added the
/// same three guards to both — "hip stabilisers" to the glutes
/// tile/region, adductor "longus"/"brevis" to the hips
/// tile/region, and "quadratus lumborum" to neither tile, since
/// no quadratus tile exists and the lats tile would be wrong —
/// and the traps-first branch to `region(for:)` to match this
/// function's Patch 123.1 branch). The tile set now covers 15
/// tiles (abs, biceps, calves, chest, forearms, glutes,
/// hamstrings, hips, lats, neck, quads, serratus, shoulders,
/// traps, triceps). Names with no tile — non-muscle markers,
/// "quadratus lumborum", generic "arms"/"legs" labels, and
/// "tibialis posterior" — return nil; no placeholder art, the
/// drawn figure shows.
func muscleTileAssetName(for muscle: String) -> String? {
    // Patch 421: Michael's redrawn muscle cards (29 granular
    // `muscle-card-*` imagesets) replace the 15 blueprint tiles.
    // Predicate order keeps the old traps (biceps femoris,
    // brachioradialis "ab", quadratus lumborum, traps before
    // lat/back). Neck has no card yet: nil, drawn figure shows.
    let name = muscle.lowercased()
    if name.contains("circulation") || name.contains("coordination") || name.contains("flexibility") || name.contains("recovery/mobility") {
        return nil
    }
    if name.contains("serratus") {
        return "muscle-card-serratus-anterior"
    }
    if name.contains("posterior delt") || name.contains("posterior deltoid") || name.contains("rear delt") || name.contains("rear deltoid") {
        return "muscle-card-posterior-deltoid"
    }
    if name.contains("anterior delt") || name.contains("front delt") {
        return "muscle-card-anterior-deltoid"
    }
    if name.contains("neck") || name.contains("cervical") || name.contains("splenius") || name.contains("semispinalis")
        || name.contains("sternocleidomastoid") || name.contains("scalenes") || name.contains("levator") {
        return nil
    }
    if name.contains("hip flexor") || name.contains("tensor fasciae") || name.contains("psoas") || name.contains("iliacus") {
        return "muscle-card-hip-flexors"
    }
    if name.contains("hamstring") || name.contains("semimembranosus") || name.contains("semitendinosus")
        || name.contains("biceps femoris") {
        return "muscle-card-hamstrings"
    }
    if name.contains("gluteus medius") || name.contains("gluteus minimus") || name.contains("hip stabilisers") {
        return "muscle-card-gluteus-medius"
    }
    if name.contains("hip abductor") || name.contains("abductor") {
        return "muscle-card-abductors"
    }
    if name.contains("glute") {
        return "muscle-card-gluteus-maximus"
    }
    if name.contains("tibialis anterior") {
        return "muscle-card-tibialis-anterior"
    }
    if name.contains("soleus") || name.contains("peroneal") || name.contains("ankle") {
        return "muscle-card-soleus"
    }
    if name.contains("calf") || name.contains("calves") || name.contains("gastrocnemius") {
        return "muscle-card-gastrocnemius"
    }
    if name.contains("chest") || name.contains("pector") || name.contains("pecs") || name.contains("pec major") || name.contains("clavicular") || name.contains("sternal") {
        return "muscle-card-pectoralis-major"
    }
    if name.contains("longus") && (name.contains("brevis") || name.contains("adductor")) {
        return "muscle-card-adductors"
    }
    if name.contains("quadratus lumborum") {
        return nil
    }
    if name.contains("lateral") && (name.contains("delt") || name.contains("deltoid") || name.contains("shoulder")) {
        return "muscle-card-lateral-deltoid"
    }
    if name.contains("lateral") && name.contains("tricep") {
        return "muscle-card-triceps-brachii"
    }
    if name.contains("trap") {
        return "muscle-card-trapezius"
    }
    if name.contains("rhomb") {
        return "muscle-card-rhomboids"
    }
    if name.contains("erector") {
        return "muscle-card-erector-spinae"
    }
    if name.contains("infraspinatus") || name.contains("supraspinatus") || name.contains("rotator") || name.contains("teres") {
        return "muscle-card-infraspinatus-teres-minor"
    }
    if name.contains("lat") || name.contains("back") || name.contains("quadratus") {
        return "muscle-card-latissimus-dorsi"
    }
    if name.contains("shoulder") || name.contains("delt") {
        return "muscle-card-lateral-deltoid"
    }
    if name.contains("brachialis") {
        return "muscle-card-brachialis"
    }
    if name.contains("bicep") {
        return "muscle-card-biceps-brachii"
    }
    if name.contains("tricep") || name.contains("anconeus") {
        return "muscle-card-triceps-brachii"
    }
    if name.contains("brachioradialis") {
        return "muscle-card-brachioradialis"
    }
    if name.contains("forearm extensor") || name.contains("wrist extensor") {
        return "muscle-card-forearm-extensors"
    }
    if name.contains("forearm") || name.contains("grip")
        || name.contains("finger") || name.contains("wrist") || name.contains("hand intrinsic")
        || name.contains("longus") {
        return "muscle-card-forearm-flexors"
    }
    if name.contains("obliq") {
        return "muscle-card-obliques"
    }
    if name.contains("transverse") || name.contains("transversus") {
        return "muscle-card-transverse-abdominis"
    }
    if name.contains("ab") || name.contains("core") {
        return "muscle-card-rectus-abdominis"
    }
    if name.contains("hip adductor") || name.contains("adductor") || name.contains("pectineus") || name.contains("gracilis") {
        return "muscle-card-adductors"
    }
    if name.contains("quad") {
        return "muscle-card-quadriceps"
    }
    return nil
}

/// Canonical muscle names for share computation (Patch 143,
/// F77). Raw muscle strings in `exercises.json` fragment one
/// muscle across many spellings — 150 distinct strings across
/// 359 entries as measured Dec 12, 2026, with zero case
/// variants (the Dec 11 casing sub-claim was disproven) but
/// dozens of parenthetical qualifiers and slash composites.
/// Both `dayTargetMuscleShares` and `TargetMusclesView.shares`
/// run every raw string through this first, so variants
/// combine into one bucket with combined weight instead of
/// showing as near-duplicate chips with diluted percentages.
///
/// Patch 261: canonicalization tables built ONCE (were
/// re-allocated — 55-entry dictionary + sets — on every
/// canonicalMuscleNames call, i.e. per muscle string per
/// render of coverage/target-muscle surfaces).
private enum MuscleCanonicalization {
    static let synonyms: [String: String] = [
        "anterior delt": "anterior deltoid",
        "anterior deltoid": "anterior deltoid",
        "anterior deltoids": "anterior deltoid",
        "anterior delts": "anterior deltoid",
        "posterior delt": "posterior deltoid",
        "posterior deltoid": "posterior deltoid",
        "posterior deltoids": "posterior deltoid",
        "posterior delts": "posterior deltoid",
        "rear delt": "posterior deltoid",
        "rear deltoids": "posterior deltoid",
        "rear delts": "posterior deltoid",
        "lateral deltoid": "lateral deltoid",
        "lateral deltoids": "lateral deltoid",
        "lateral delt": "lateral deltoid",
        "lateral delts": "lateral deltoid",
        "delt": "shoulders",
        "biceps": "biceps",
        "biceps brachii": "biceps",
        "triceps": "triceps",
        "triceps long head": "triceps",
        "gluteus maximus": "glutes",
        "glutes": "glutes",
        "upper gluteus maximus": "glutes",
        "gluteus medius": "gluteus medius",
        "gluteus minimus": "gluteus minimus",
        "quads": "quadriceps",
        "quadriceps": "quadriceps",
        "pec major": "pec major",
        "pectoralis major": "pec major",
        "pecs": "pec major",
        "sternal pecs": "pec major",
        "chest": "pec major",
        "upper chest": "pec major",
        "lower pecs": "pec major",
        "clavicular head": "pec major",
        "traps": "traps",
        "upper traps": "traps",
        "mid traps": "traps",
        "lower traps": "traps",
        "upper trapezius": "traps",
        "lower trapezius": "traps",
        "middle trapezius": "traps",
        "trapezius": "traps",
        "erectors": "spinal erectors",
        "spinal erectors": "spinal erectors",
        "erector spinae": "spinal erectors",
        "adductors": "adductors",
        "adductor magnus": "adductors",
        "hip adductors": "adductors",
        "mid back": "upper back",
        "upper back": "upper back",
        "core stabilisers": "core",
    ]
    static let wholeString: [String: [String]] = [
        "lateral/medial heads": ["triceps"],
        "longus/brevis": ["adductors"],
        "mid/lower traps": ["traps"],
        "middle/lower trapezius": ["traps"],
        "mid/upper back": ["upper back"],
        "upper/mid back": ["upper back"],
        "lower/sternal fibres": ["pec major"],
        "sternal/lower fibres": ["pec major"],
    ]
    static let droppedQualifiers: Set<String> = ["mid", "middle", "upper", "lower", "posture", "moving handles"]
    static let knownSingleWords: Set<String> = [
        "glutes", "hamstrings", "core", "obliques", "traps", "lats",
        "shoulders", "serratus", "rhomboids", "forearms", "grip",
        "arms", "legs", "back", "calves", "biceps", "triceps",
        "peroneals", "brachialis", "brachioradialis", "soleus",
        "gastrocnemius", "anconeus", "gracilis", "pectineus",
        "infraspinatus", "supraspinatus", "circulation",
        "coordination", "flexibility",
    ]
}

/// Rules, in order — all measured from the bundled library,
/// nothing here is guessed from anatomy alone:
/// 1. The recovery/mobility marker returns verbatim: stripping
///    its parenthetical would erase the marker the region
///    lookup keys on.
/// 2. Lowercase, then drop every parenthetical qualifier
///    ("triceps (all heads)" -> "triceps"; "neck flexors
///    (sternocleidomastoid, ...)" -> "neck flexors").
/// 3. Whole-string overrides for composites whose sides are
///    meaningless alone ("lateral/medial heads" -> triceps;
///    "longus/brevis" -> adductors; "mid/upper back" ->
///    "upper back").
/// 4. Otherwise split on "/" and canonicalize each side through
///    the synonym table (delt/deltoid/delts, biceps/biceps
///    brachii, gluteus maximus/glutes, quads/quadriceps, the
///    pec-major family, trap subdivisions, erector spellings,
///    adductor spellings). A bare side word inherits its
///    sibling's noun ("gluteus maximus/medius" -> glutes +
///    gluteus medius; "wrist/finger flexors" -> wrist flexors
///    + finger flexors). Sides that are bare qualifiers
///    ("mid", "posture") are dropped.
/// 5. Anything unrecognized passes through unchanged
///    (lowercased, qualifier-stripped), so no string is
///    silently lost: it keeps its own bucket. "biceps femoris"
///    is deliberately NOT folded into "biceps" (it is a
///    hamstring), and "gluteus medius"/"gluteus minimus" are
///    NOT folded into "glutes".
/// Display names stay lowercase, as the raw strings are: chips
/// render the canonical name verbatim (W-27). Internal (not
/// private) so tests can assert the mapping for every muscle
/// string, like `region(for:)`.
func canonicalMuscleNames(for muscle: String) -> [String] {
    let recoveryMarker = "— (recovery/mobility, not a strength exercise)"
    if muscle == recoveryMarker {
        return [muscle]
    }
    // Synonym table: stripped lowercase component -> canonical
    // display name. Exact matches only — substring matching
    // would fold "biceps femoris" into "biceps" and "gluteus
    // medius" into "glutes".
    // Whole-string overrides, keyed on the stripped string.
    // Lowercase, then drop every parenthetical group (depth
    // counting, so a qualifier containing "(" still strips).
    var stripped = ""
    var depth = 0
    for character in muscle.lowercased() {
        if character == "(" {
            depth += 1
        } else if character == ")" {
            depth = max(0, depth - 1)
        } else if depth == 0 {
            stripped.append(character)
        }
    }
    let collapsed = stripped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard !collapsed.isEmpty else { return [] }
    if let overridden = MuscleCanonicalization.wholeString[collapsed] {
        return overridden
    }
    // Split on "/" and drop bare qualifiers.
    let rawParts = collapsed.split(separator: "/").map {
        $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }.filter { !$0.isEmpty }
    let parts = rawParts.filter { !MuscleCanonicalization.droppedQualifiers.contains($0) }
    guard !parts.isEmpty else { return [collapsed] }
    // Noun inheritance: a bare single-word side that is not
    // itself a known muscle takes its sibling's noun — the
    // sibling's last word when the bare side comes first
    // ("anterior/lateral deltoids"), the sibling's leading
    // words when it comes second ("gluteus maximus/medius",
    // "wrist flexors/extensors"). Read from the unmutated
    // parts so two bare sides cannot inherit from each other.
    var inherited = parts
    for index in parts.indices {
        let part = parts[index]
        guard !part.contains(" "), MuscleCanonicalization.synonyms[part] == nil, !MuscleCanonicalization.knownSingleWords.contains(part) else { continue }
        guard let siblingIndex = parts.indices.first(where: { $0 != index && parts[$0].contains(" ") }) else { continue }
        let siblingWords = parts[siblingIndex].split(separator: " ").map(String.init)
        if index < siblingIndex {
            inherited[index] = part + " " + (siblingWords.last ?? "")
        } else {
            inherited[index] = siblingWords.dropLast().joined(separator: " ") + " " + part
        }
    }
    var canonical: [String] = []
    for part in inherited {
        let name = MuscleCanonicalization.synonyms[part] ?? part
        if !canonical.contains(name) {
            canonical.append(name)
        }
    }
    return canonical
}

/// Patch 552: one plain display name per muscle, everywhere a
/// muscle name is shown. The library vocabulary mixes plain
/// names (biceps, glutes, quadriceps) with anatomical ones
/// (anterior deltoid, pec major, rectus abdominis), so card
/// sublines read in two registers on the same screen
/// (Michael, Dec 26 screenshot). Display only: the canonical
/// internal name is untouched, so bucket matching, coverage
/// maths, search, and muscle-tile artwork lookups keep keying
/// on it exactly as before. Unknown/custom names pass through
/// sentence-cased; the recovery marker reads "Recovery".
func muscleDisplayName(_ muscle: String) -> String {
    switch muscle.lowercased() {
    case "anterior deltoid", "anterior deltoids", "anterior delt", "anterior delts":
        return "Front delts"
    case "lateral deltoid", "lateral deltoids", "lateral delt", "lateral delts":
        return "Side delts"
    case "posterior deltoid", "posterior deltoids", "posterior delt", "posterior delts", "rear deltoids", "rear delts":
        return "Rear delts"
    case "pec major", "pectoralis major", "pecs", "chest":
        return "Chest"
    case "rectus abdominis":
        return "Abs"
    case "transverse abdominis":
        return "Deep core"
    case "gluteus medius", "gluteus minimus":
        return "Side glutes"
    case "gluteus maximus", "upper gluteus maximus":
        return "Glutes"
    case "spinal erectors", "erector spinae", "erectors":
        return "Lower back"
    case "biceps brachii":
        return "Biceps"
    case "triceps brachii", "triceps long head":
        return "Triceps"
    case "quads":
        return "Quadriceps"
    case "trapezius", "upper trapezius", "middle trapezius", "lower trapezius":
        return "Traps"
    case "serratus anterior":
        return "Serratus"
    // Patch 597: the remaining label vocabularies — the
    // thumbnail map's Title-Case chip strings and the raw
    // group codes used as fallbacks.
    case "recovery / mobility", "recovery/mobility":
        return "Recovery"
    case "forearm flexors", "wrist flexors", "wrist extensors":
        return "Forearms"
    case "abs / core":
        return "Abs / Core"
    case "— (recovery/mobility, not a strength exercise)":
        return "Recovery"
    default:
        // Patch 597: raw group codes arrive all-caps
        // ("SHOULDERS", "BICEPS") — sentence-case those
        // whole, never "SHOULDERS" with a capital S.
        if muscle == muscle.uppercased(), muscle != muscle.lowercased() {
            return muscle.capitalized
        }
        return muscle.prefix(1).uppercased() + muscle.dropFirst()
    }
}

/// Patch 597: the one muscle label for an exercise row —
/// first primary through the plain display map, group as
/// fallback only. Edit day, the +New builder, accessory
/// rows and the Edit sets & reps sheets still showed the
/// raw group ("Shoulders", "Abs / Core") while every other
/// row showed the primary ("Front delts", "Abs"); one
/// helper so the registers cannot drift apart again.
func exerciseMuscleLabel(_ entry: ExerciseEntry) -> String {
    if let muscle = entry.primaryMuscles.first, !muscle.isEmpty {
        return muscleDisplayName(muscle)
    }
    return muscleDisplayName(entry.group)
}


/// Patch 665 ordering helpers kept (logic); +N/info presentation reverted in Patch 695.
let targetMuscleAnatomicalOrder: [String] = [
    "neck flexors", "neck extensors",
    "traps",
    "shoulders", "anterior deltoid", "lateral deltoid",
    "posterior deltoid", "rotator cuff", "infraspinatus",
    "supraspinatus",
    "pec major", "serratus",
    "lats", "upper back", "back", "rhomboids",
    "spinal erectors",
    "arms", "biceps", "brachialis", "triceps", "anconeus",
    "brachioradialis", "forearms", "forearm flexors",
    "forearm extensors", "grip",
    "rectus abdominis", "obliques", "transverse abdominis",
    "core", "hip flexors",
    "glutes", "gluteus medius", "gluteus minimus",
    "legs", "quadriceps", "hamstrings", "adductors",
    "pectineus", "gracilis",
    "calves", "gastrocnemius", "soleus", "peroneals",
    "circulation", "coordination", "flexibility",
    "— (recovery/mobility, not a strength exercise)",
]

/// Patch 665: strict "comes first" for two canonical
/// muscle names — anatomical rank, then alphabetical for
/// unlisted names (and as the total-order backstop, so the
/// comparator can never report two distinct names equal).
func targetMuscleComesFirst(_ a: String, _ b: String) -> Bool {
    let rankA = targetMuscleAnatomicalOrder.firstIndex(of: a)
        ?? targetMuscleAnatomicalOrder.count
    let rankB = targetMuscleAnatomicalOrder.firstIndex(of: b)
        ?? targetMuscleAnatomicalOrder.count
    if rankA != rankB { return rankA < rankB }
    return a < b
}


/// Patch 665 ranking helper kept (logic): percent-descending
/// shares with anatomical tiebreak; all muscles returned.
/// The +N/info presentation was reverted in Patch 695.
func rankedDayTargetMuscleShares(
    weights: [String: Double],
    firstExercise: [String: String]
) -> [(name: String, percent: Int, exerciseId: String)] {
    let listed = weights.keys.sorted(by: targetMuscleComesFirst)
    let total = listed.reduce(0) { $0 + weights[$1, default: 0] }
    guard total > 0 else { return [] }
    let percents = largestRemainderPercents(
        exactPercents: listed.map { weights[$0, default: 0] / total * 100 })
    return zip(listed, percents)
        .sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return targetMuscleComesFirst(a.0, b.0)
        }
        .map { (name: $0.0, percent: $0.1,
                exerciseId: firstExercise[$0.0] ?? "") }
}

/// Day-level target-muscle shares (N-09, delegated counting
/// rule): each exercise contributes 1.0 per primary muscle
/// and 0.5 per secondary; share = muscle weight ÷ total day
/// weight × 100. Largest-remainder rounding (sums to 100%
/// before slicing), percent-descending with first-seen
/// tiebreak, top 4. Each entry carries the first exercise
/// (in day order) that trains the muscle, whose thumbnail
/// substitutes for the reference muscle art. PROPORTIONAL
/// EQUIVALENCE (verified): 1.0/0.5 here equals the 2/1
/// weights in `TargetMusclesView.shares` — both reduce to
/// the same fractions. Patch 143 (F77): raw muscle strings
/// are normalized through `canonicalMuscleNames(for:)` before
/// accumulating, so spelling variants combine into one chip
/// with combined weight; a slash composite splits its weight
/// evenly across its muscles. A muscle listed as both primary
/// and secondary by one exercise contributes both weights
/// (literal application of the rule).
func dayTargetMuscleShares(exerciseIds: [String]) -> [(name: String, percent: Int, exerciseId: String)] {
    var weights: [String: Double] = [:]
    var firstSeen: [String: Int] = [:]
    var firstExercise: [String: String] = [:]
    var order = 0
    for id in exerciseIds {
        // Patch 512: entry(forId:) — a removed/merged
        // exercise in the day still counts toward the
        // target-muscle shares instead of vanishing and
        // inflating every remaining percentage.
        guard let entry = ExerciseLibrary.entry(forId: id) else { continue }
        for (muscles, weight) in [(entry.primaryMuscles, 1.0), (entry.secondaryMuscles, 0.5)] {
            for muscle in muscles {
                // Patch 143: normalize before accumulating, so
                // spelling variants combine; a slash composite
                // splits its weight evenly across its muscles.
                let names = canonicalMuscleNames(for: muscle)
                guard !names.isEmpty else { continue }
                let each = weight / Double(names.count)
                for name in names {
                    if firstSeen[name] == nil {
                        firstSeen[name] = order
                        order += 1
                        firstExercise[name] = id
                    }
                    weights[name, default: 0] += each
                }
            }
        }
    }
    return rankedDayTargetMuscleShares(
        weights: weights, firstExercise: firstExercise)
}

/// `.tm-row` (N-09): the "Target muscles" heading (`.wo-sec`)
/// + `.tm-chip` cards (Patch 132, F64: reference-measured
/// size; was 250px). Rendered on the workout preview
/// (`WorkoutPreviewView`, Patch 68) as a horizontal
/// snap-scroll rail, and in the Edit day / +New builder
/// windows (Patch 504) fitted on screen — never on schedule
/// cards, never during the live workout (user decision,
/// Nov 30, 2026).
///
/// Patch 695 reverted Patch 665's top-4 / "+N more" /
/// info-circle form: every muscle shows, no chip.
/// Patch 730 restores ONLY the info circle (Michael,
/// Jan 1: keep all muscles showing) and fits the preview
/// form on screen like Edit day. Patch 712:
/// that revert kept `rankedDayTargetMuscleShares` returning
/// EVERY muscle while the fits-on-screen form laid them all
/// in ONE HStack — each compact card has a minimum width
/// (tile + percent + padding), so a 9-muscle day forced the
/// whole Edit day column ~2x the screen width and SwiftUI
/// centred the overflow, cropping the name field and every
/// exercise card on both sides (Michael's Dec 31 video).
/// The fits-on-screen form now wraps every card into rows
/// of 4 at the same equal width (Patch 665's row geometry,
/// without its truncation/chip), so the column can
/// never exceed the screen.
struct DayTargetMusclesRow: View {
    var targets: [(name: String, percent: Int, exerciseId: String)]
    /// Patch 504 (Edit day mockup A, Michael's pick): the
    /// editing windows render every target card on screen at
    /// equal width — full name wrapping under the tile, no
    /// sideways scroll cutting the last card off.
    /// Patch 730: the workout preview now uses the same
    /// fit-on-screen rows (ex-682) instead of the sideways
    /// rail, so `fitsOnScreen` selects only the heading
    /// style. ALL muscles show in both forms, wrapped in
    /// rows of 4 — no top-4, no "+N more" (Michael,
    /// Jan 1, 2027); the ex-665 info circle beside the
    /// heading explains the percentages.
    var fitsOnScreen: Bool = false

    /// Patch 712: every target, in rows of 4 (see above).
    private var targetRows: [[(name: String, percent: Int, exerciseId: String)]] {
        stride(from: 0, to: targets.count, by: 4).map { start in
            Array(targets[start..<min(start + 4, targets.count)])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headingRow
            // Patch 730: both forms fit on screen — the
            // preview rail cut the last card off at the
            // right edge with no sign more existed beyond
            // the fade. Every muscle, rows of 4.
            VStack(alignment: .leading, spacing: PlatonLayout.space8) {
                ForEach(Array(targetRows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: PlatonLayout.space8) {
                        ForEach(row, id: \.name) { target in
                            DayTargetMuscleChip(name: target.name, percent: target.percent, compact: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // Patch 712: clear placeholders hold
                        // the last row's columns, so its
                        // cards keep the first row's width
                        // instead of stretching.
                        if row.count < 4 {
                            ForEach(0..<(4 - row.count), id: \.self) { _ in
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .padding(.top, PlatonLayout.space8)
        }
    }

    /// Heading + info circle (Patch 730, ex-665 copy via
    /// the shared `PlatonInfoButton`). The row's fixed
    /// height means the button's 44pt target overflows
    /// into the heading's existing top padding and the
    /// gap above the cards instead of adding dead height.
    private var headingRow: some View {
        HStack(alignment: .center, spacing: PlatonLayout.space6) {
            if fitsOnScreen {
                Text("TARGET MUSCLES")
                    .platonEyebrow()
            } else {
                Text("Target muscles")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingSection)
            }
            PlatonInfoButton(
                title: "Target muscles",
                message: "Each percentage is that muscle's share of this day's muscle work, and they add up to 100%.\n\nEvery exercise counts 1 point for each primary muscle — the muscle it mainly works — and 0.5 points for each secondary muscle it helps with. A muscle's percentage is its points divided by all the points for the day.\n\nThe number of sets doesn't change it: each exercise counts once, whether it has 2 sets or 5.",
                accessibilityLabel: "About target muscle percentages")
            Spacer(minLength: 0)
        }
        .frame(height: fitsOnScreen ? 18 : 22)
        .padding(.top, PlatonLayout.space13)
    }
}

/// One `.tm-chip` tile (Patch 100.10.5): the generated blueprint
/// artwork for the muscle when one exists
/// (`muscleTileAssetName(for:)`), filled to the tile like
/// the reference's anatomical tile (Patch 132, F64: was 72x72).
/// Patch 171: the tile edge is a `size` parameter (default 44,
/// the day-card size); the exercise-detail row passes 66 (+50%).
/// Every internal below derives from `size`, so the artwork
/// itself scales — not just the frame. When no artwork exists yet
/// for the muscle — or the asset is missing from the bundle, in
/// which case `UIImage(named:)` returns nil and the tile degrades
/// gracefully instead of going blank — the Patch 100.10.4
/// code-drawn tile shows: a close-up of the muscle's own region,
/// the relevant figure scaled so the region's longer side spans
/// 60pt and centred in the tile, with the accent ellipse at the
/// exact region. No highlight when `region(for:)` returns nil
/// for the name: the full front figure shows instead, fitted to
/// the tile. No FRONT/SIDE/REAR badge (Patch 490: Michael
/// asked why a front figure says FRONT — the muscle name
/// beside/under the tile already says which head it is).
private struct MuscleArtTile: View {
    var muscleName: String
    /// Tile edge (Patch 171): 44 on the day cards, 66 on the
    /// exercise-detail row. Every internal below derives from
    /// `size`, so the artwork itself scales — not just the frame.
    var size: CGFloat = 44

    /// Tile edge; the region's longer side spans `zoomSpan`.
    private var tile: CGFloat { size }
    private var zoomSpan: CGFloat { size * 37 / 44 }
    /// Corner radius scales with the tile (8pt at 44).
    private var cornerRadius: CGFloat { size * 8 / 44 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(PlatonColor.surface2)
            if let assetName = muscleTileAssetName(for: muscleName),
               let uiImage = UIImage(named: assetName) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: tile, height: tile)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else if let region = region(for: muscleName) {
                zoomedFigure(region: region)
            } else {
                // Patch 430: the character figure, shirtless
                // with shorts kept, replaces the drawn
                // silhouette as the no-region fallback.
                Image("character-figure-front")
                    .resizable()
                    .scaledToFit()
                    .frame(width: tile / 2, height: tile)
            }
        }
        .frame(width: tile, height: tile)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// The region's figure at zoom: base space 100x200 (the
    /// figure's 1:2 aspect), region rect in fractions of it.
    /// Scale so the longer region side spans `zoomSpan`, then
    /// shift the figure so the region's centre lands on the
    /// tile's centre. The ellipse uses the same fraction math
    /// the old two-figure tile used, scaled by the zoom.
    private func zoomedFigure(region: MuscleRegion) -> some View {
        let baseWidth: CGFloat = 100
        let baseHeight: CGFloat = 200
        let regionWidth = region.width * baseWidth
        let regionHeight = region.height * baseHeight
        let scale = zoomSpan / max(regionWidth, regionHeight)
        let figureWidth = baseWidth * scale
        let figureHeight = baseHeight * scale
        let regionCenterX = (region.x + region.width / 2) * figureWidth
        let regionCenterY = (region.y + region.height / 2) * figureHeight
        return ZStack {
            // Patch 430: zoom on the character artwork (the
            // canvas aspect matches the 100x200 base space
            // closely enough that region math is unchanged);
            // the accent ellipse sits translucent over the
            // muscle instead of hiding it.
            Image(region.figure == .back
                  ? "character-figure-back"
                  : "character-figure-front")
                .resizable()
                .frame(width: figureWidth, height: figureHeight)
            Ellipse()
                .fill(PlatonColor.accent.opacity(0.5))
                .frame(width: regionWidth * scale, height: regionHeight * scale)
                .offset(
                    x: (region.x + region.width / 2 - 0.5) * figureWidth,
                    y: (region.y + region.height / 2 - 0.5) * figureHeight
                )
        }
        .frame(width: figureWidth, height: figureHeight)
        .offset(x: tile / 2 - regionCenterX, y: tile / 2 - regionCenterY)
    }
}

struct DayTargetMuscleChip: View {
    var name: String
    var percent: Int
    /// Patch 504 (Edit day mockup A): equal-width card that
    /// fits on screen — tile + blue percent on top, the full
    /// muscle name wrapping underneath ("Posterior / deltoid"),
    /// never cut off at the screen edge.
    var compact: Bool = false

    /// Patch 552: the shared plain display name ("lats" →
    /// "Lats", "posterior deltoid" → "Rear delts") on both
    /// card forms; the tile still keys on the canonical name.
    private var compactName: String {
        muscleDisplayName(name)
    }

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                HStack(spacing: PlatonLayout.space8) {
                    MuscleArtTile(muscleName: name, size: 36)
                    Text("\(percent)%")
                        .platonFont(PlatonType.body, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.accent)
                }
                Text(compactName)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PlatonCardBackground())
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                    .stroke(PlatonColor.glassLine, lineWidth: 1)
            )
            .platonShadow(.card)
        } else {
        HStack(spacing: PlatonLayout.space9) {
            MuscleArtTile(muscleName: name)
            VStack(alignment: .leading, spacing: 0) {
                // Patch 552: chip names render the shared plain
                // display name, superseding W-27 raw rendering.
                // Patch 100.10.4: name at body size + bare percent,
                // like the reference tile (no "of the work").
                // Patch 132 (F64): reference-measured type sizes
                // (name 13pt semibold, percent 10pt medium); the
                // scale factor is a safety valve so long names
                // (e.g. Rhomboids) fit the 120pt card instead of
                // clipping.
                // Patch 479 (Michael's Dec 23 video): the fixed
                // 120pt card left ~50pt for the name, so
                // "pectoralis major" read "pec ma…" and
                // "anterior deltoid" read "anterio…". The name
                // now takes its full width and the card grows
                // to fit it (the row scrolls sideways) — no
                // truncation, no shrink-to-fit.
                Text(compactName)
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text("\(percent)%")
                    .platonFont(PlatonType.micro, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space2)
            }
        }
        // Patch 132 (F64): reference-measured card geometry —
        // 9/9/9/8 padding, 10pt corner radius (measured ~9pt
        // arc; radiusS 18 was far rounder). Patch 479: 120pt
        // is the MINIMUM width now, not fixed — a long muscle
        // name widens its own card instead of truncating.
        .padding(EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 8))
        .frame(minWidth: 120, alignment: .leading)
        // Patch 352: opaque card background only, no material.
        .background(PlatonCardBackground())
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .platonShadow(.card)
        }
    }
}

struct TargetMusclesView: View {
    var entry: ExerciseEntry
    /// Whether the "Target muscles" heading renders. The detail
    /// Form tab renders its own `h3.wo-sec` "Muscle groups"
    /// heading above the tiles (W-42) and passes false so the
    /// heading does not duplicate.
    var showsHeading: Bool = true

    /// Weighted share: primary muscles count double, so the
    /// "% of the work" split reflects primary vs secondary.
    /// Largest-remainder rounding: every exact share is floored,
    /// then the leftover points go one each to the largest
    /// fractional remainders (primaries first on ties, then
    /// listed order), so the displayed shares always sum to
    /// exactly 100. (Independent rounding could sum to 99 or 101.)
    /// Patch 143 (F77): names are normalized through
    /// `canonicalMuscleNames(for:)` and combined — one row per
    /// canonical muscle with summed weight, instead of one row
    /// per raw spelling. A muscle listed as both primary and
    /// secondary shows once, labelled PRIMARY; a slash
    /// composite splits its weight evenly across its muscles.
    /// The total is the sum of the combined weights, so an
    /// empty/whitespace-only raw string (which canonicalizes
    /// to nothing) cannot dilute the shares.
    private var shares: [(name: String, isPrimary: Bool, percent: Int)] {
        var exact: [(name: String, isPrimary: Bool, exact: Double)] = []
        var indexByName: [String: Int] = [:]
        // Primaries are added first, so on tied remainders the
        // stable sort in largestRemainderPercents favours them.
        for (muscles, weight, isPrimary) in [(entry.primaryMuscles, 2.0, true), (entry.secondaryMuscles, 1.0, false)] {
            for muscle in muscles {
                let names = canonicalMuscleNames(for: muscle)
                guard !names.isEmpty else { continue }
                let each = weight / Double(names.count)
                for name in names {
                    if let index = indexByName[name] {
                        exact[index].exact += each
                        exact[index].isPrimary = exact[index].isPrimary || isPrimary
                    } else {
                        indexByName[name] = exact.count
                        exact.append((name: name, isPrimary: isPrimary, exact: each))
                    }
                }
            }
        }
        let totalWeight = exact.reduce(0) { $0 + $1.exact }
        guard totalWeight > 0 else { return [] }
        let percents = largestRemainderPercents(exactPercents: exact.map { $0.exact / totalWeight * 100 })
        return zip(exact, percents).map { (name: $0.0.name, isPrimary: $0.0.isPrimary, percent: $0.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            if showsHeading {
                Text("Target muscles")
                    .platonFont(PlatonType.sub, weight: .semibold)
            }
            // Patch 170: one blueprint tile per muscle (the shared
            // `MuscleArtTile` the workout-day cards use), in `shares`
            // order — primaries first, then secondaries. The
            // code-drawn FRONT/BACK figure pair is gone; the tile
            // artwork already shows each muscle's own view, so no
            // FRONT/BACK labels are needed.
            // Patch 171: tiles render at 66pt here (+50% over the
            // 44pt day cards); 4 fit across.
            // Patch 730: tiles wrap to a second row instead
            // of scrolling sideways cut off at the right
            // edge (was the Patch 571 rail).
            // `\.offset` ids: Patch 143 combines `shares` to one
            // row per canonical muscle, so names are unique; the
            // list below keeps its existing offset ids.
            if !shares.isEmpty {
                BadgeFlow(spacing: PlatonLayout.space10) {
                    ForEach(Array(shares.enumerated()), id: \.offset) { _, row in
                        MuscleArtTile(muscleName: row.name, size: 66)
                            .accessibilityLabel("\(muscleDisplayName(row.name)), \(row.percent)% of the work")
                    }
                }
            }
            ForEach(shares, id: \.name) { row in
                HStack {
                    // Patch 171: the chips get a FIXED width, not a
                    // minimum. A minimum let the wider SECONDARY chip
                    // render wider than PRIMARY, so the muscle names
                    // started at different x positions. 96pt fits
                    // SECONDARY (~87pt: 11pt bold caps + 18pt chip
                    // padding) with headroom; the chip font is a
                    // fixed-size system font, so Dynamic Type cannot
                    // grow it past the frame. Do not revert to
                    // minWidth — the misalignment comes back.
                    PlatonChip(text: row.isPrimary ? "PRIMARY" : "SECONDARY", color: row.isPrimary ? PlatonColor.accent : PlatonColor.muted)
                        .frame(width: 96, alignment: .leading)
                    Text(muscleDisplayName(row.name))
                        .platonFont(PlatonType.sub, weight: .medium)
                    Spacer()
                    Text("\(row.percent)% of the work")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

}

// MARK: - Exercise library + detail

/// One program-day target for the Library "Add to workout" flow
/// (Patch 99): the weekday plus the chooser row labels,
/// snapshotted from `weekPlans` when the Library is pushed.
/// The add itself re-resolves the day by weekday at tap time,
/// so a stale snapshot can only mislabel, never misfile.
struct LibraryDayOption: Hashable {
    var weekday: Int
    var title: String
    var subtitle: String
    var exerciseCount: Int
    /// Patch 291: rest days are listed but not selectable in
    /// the Add-to-workout chooser — picking Sunday silently
    /// converted it into a training day (Dec 17 video).
    var isRest: Bool = false
}

/// Day chooser for the Library "Add to workout" flow (Patch
/// 99.4): one row per program day of the current week —
/// weekday, workout name (or "Rest day"), exercise count.
/// Rows multi-select with the Settings check circle; the
/// bottom pill adds the exercise to every picked day at
/// once. The parent pops this page and confirms in place
/// on the detail.
private struct LibraryDayChooserView: View {
    var days: [LibraryDayOption]
    /// Patch 402: explicit one-level back (see
    /// `ExerciseDetailView.onBack`); nil = `dismiss()`.
    var onBack: (() -> Void)? = nil
    var onAdd: ([Int]) -> Void

    @State private var selectedWeekdays: Set<Int> = []

    /// Picked days, in week order (the order `days` lists
    /// them), for the add and the confirmation.
    private var pickedWeekdays: [Int] {
        // Patch 291: rest days can never be picked, even if a
        // stale selection somehow contains one.
        days.filter { !$0.isRest }.map(\.weekday).filter { selectedWeekdays.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: PlatonLayout.gapRow) {
                ForEach(days, id: \.weekday) { day in
                    let isSelected = selectedWeekdays.contains(day.weekday)
                    Button {
                        guard !day.isRest else { return }
                        if isSelected {
                            selectedWeekdays.remove(day.weekday)
                        } else {
                            selectedWeekdays.insert(day.weekday)
                        }
                    } label: {
                        HStack(spacing: PlatonLayout.gap) {
                            // Settings `.theme-check` (25x25):
                            // surface-3 ring unselected, volt
                            // fill + volt-ink check selected.
                            // Patch 291: a rest day shows a moon
                            // instead of the check circle — it
                            // cannot be picked.
                            if day.isRest {
                                Image(systemName: "moon.zzz.fill")
                                    .platonFont(PlatonType.footnote, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                                    .frame(width: 25, height: 25)
                            } else if isSelected {
                                ZStack {
                                    Circle()
                                        .fill(PlatonColor.volt)
                                        .frame(width: 25, height: 25)
                                        .overlay(Circle().stroke(PlatonColor.volt, lineWidth: 2))
                                    Image(systemName: "checkmark")
                                        .platonFont(PlatonType.footnote, weight: .bold)
                                        .foregroundStyle(PlatonColor.voltInk)
                                }
                            } else {
                                Circle()
                                    .stroke(PlatonColor.surface3, lineWidth: 2)
                                    .frame(width: 25, height: 25)
                            }
                            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                                Text(day.title)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.text)
                                Text(day.subtitle)
                                    .platonFont(PlatonType.sub, weight: .medium)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                            Spacer()
                            Text("\(day.exerciseCount)")
                                .platonFont(PlatonType.body, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .padding(PlatonLayout.margin)
                        .background(isSelected ? PlatonColor.surface2 : PlatonColor.surface)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                        // Patch 291: rest row reads as
                        // unavailable, not tappable.
                        .opacity(day.isRest ? 0.55 : 1)
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .disabled(day.isRest)
                    .accessibilityLabel(day.isRest ? "\(day.title), rest day, not selectable" : "\(day.title), \(day.subtitle)")
                }
                // Food-queue pill pattern ("Log items (N)"):
                // in-flow, only once a day is picked.
                if !pickedWeekdays.isEmpty {
                    Button {
                        onAdd(pickedWeekdays)
                    } label: {
                        Text(pickedWeekdays.count == 1 ? "Add to workout" : "Add to workouts (\(pickedWeekdays.count))")
                            .frame(maxWidth: .infinity)
                    }
                    .platonPrimary()
                    .padding(.top, PlatonLayout.space4)
                }
            }
            .padding(PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: "Add to workout", onBack: onBack) { EmptyView() } // Patch 402
    }
}

// MARK: - Exercise browser (Patch 99.11)

/// The three surfaces that browse the exercise library share
/// one component (the reference "Select exercise" sheet): the
/// standalone Exercise Library (browse), the add-exercise
/// picker (pick), and the Swap sheet (swap). One search field,
/// one All / Muscle / Health segment control, one set of
/// drill-down buckets — the modes differ only in which rows
/// are offered and what tapping one does.
enum ExerciseBrowserMode: Equatable {
    case browse
    case pick
    case swap(currentExerciseId: String, currentExerciseName: String)
}

private enum ExerciseBrowserSegment: String, CaseIterable {
    case all = "All"
    case muscle = "Muscle"
    case health = "Health"
}

/// One drill-down bucket: a muscle label, or a Health label
/// (Cardio / Mobility / Rehab).
private enum ExerciseBucket: Hashable {
    case muscle(String)
    case health(String)
}

/// The drill-down muscle order — the reference sheet's order
/// (Chest … Adductors), with Neck appended: the data supports
/// a Neck bucket (3 entries) and nowhere else sensible to put
/// them. No Abductors row: the one abductor entry lands in
/// Glutes via its gluteus primaries.
private let exerciseMuscleBucketOrder = [
    "Chest", "Shoulders", "Biceps", "Triceps", "Forearms", "Back",
    "Glutes", "Quadriceps", "Hamstrings", "Calves", "Core", "Abs",
    "Traps", "Adductors", "Neck",
]

/// Normalized parent muscle (hoisted from SwapExerciseSheet,
/// Patch 99.11 — same behavior): the string lowercased,
/// parenthetical qualifiers stripped ("pectoralis major
/// (sternal/mid)" -> "pectoralis major"), and the "pec major"
/// spelling folded into "pectoralis major". The library mixes
/// spellings for the same muscle; without this, matching
/// strands exercises with no suggestions. It does NOT fold
/// the other spelling pairs (glutes / gluteus maximus, quads /
/// quadriceps, rear / posterior deltoids) — the bucket table
/// below enumerates those explicitly, and the swap tiers keep
/// their verified behavior.
private func normalizedParentMuscle(_ muscle: String) -> String {
    var base = muscle.lowercased()
    if let open = base.firstIndex(of: "(") { base = String(base[..<open]) }
    base = base.trimmingCharacters(in: .whitespaces)
    if base == "pec major" { return "pectoralis major" }
    return base
}

/// Muscle-bucket labels for one entry (Patch 99.11): every
/// label whose normalized primary strings the entry lists —
/// an entry with two primaries appears under both buckets (83
/// of 359 sit in 2–3). CARDIO and RECOVERY entries never enter
/// Muscle buckets (their primaries would scatter them); they
/// are reachable under Health. A group fallback keeps an entry
/// with no mappable primary in its group bucket, so nothing is
/// stranded. Labels return in bucket order. The table is the
/// verified inventory of the 359-entry library's primary
/// strings (see the fix-log companion); a future entry with a
/// new spelling falls back to its group, or to All only.
private func muscleBucketLabels(for entry: ExerciseEntry) -> [String] {
    guard entry.group != "CARDIO", entry.group != "RECOVERY" else { return [] }
    var found: [String] = []
    func add(_ label: String) {
        if !found.contains(label) { found.append(label) }
    }
    for raw in entry.primaryMuscles {
        let muscle = normalizedParentMuscle(raw)
        // Slash-strings that span two buckets, by design:
        if muscle == "rhomboids/mid traps" || muscle == "mid traps/rhomboids" || muscle == "upper back/traps" {
            add("Back")
            add("Traps")
            continue
        }
        switch muscle {
        case "pec major", "serratus", "pectoralis major", "clavicular head", "chest", "clavicular", "lower pecs", "lower/sternal fibres", "sternal/lower fibres":
            add("Chest")
        case "lateral deltoid", "posterior deltoid", "rotator cuff", "lateral deltoids", "posterior deltoids", "anterior deltoid", "anterior/lateral deltoids", "anterior deltoids", "rear deltoids", "shoulders":
            add("Shoulders")
        case "biceps brachii", "brachioradialis", "brachialis", "biceps":
            add("Biceps")
        case "triceps", "triceps long head":
            add("Triceps")
        case "forearms", "grip", "wrist/finger flexors", "wrist/finger extensors", "forearm flexors/grip", "finger flexors", "finger/thumb flexors", "forearm flexors", "wrist flexors/extensors":
            add("Forearms")
        case "lats", "rhomboids", "spinal erectors", "upper back", "mid/upper back", "teres major", "upper/mid back", "back":
            add("Back")
        case "glutes", "gluteus medius", "gluteus maximus", "gluteus maximus/medius", "gluteus medius/minimus", "upper gluteus maximus":
            add("Glutes")
        case "quadriceps", "quads":
            add("Quadriceps")
        case "hamstrings", "biceps femoris", "semitendinosus", "semimembranosus":
            add("Hamstrings")
        case "calves", "gastrocnemius", "soleus":
            add("Calves")
        case "obliques", "transverse abdominis", "core", "hip flexors":
            add("Core")
        case "rectus abdominis":
            add("Abs")
        case "traps", "mid traps", "mid/lower traps", "upper traps", "upper trapezius", "middle/lower trapezius":
            add("Traps")
        case "adductors", "hip adductors", "adductor magnus", "pectineus":
            add("Adductors")
        case "neck flexors", "neck extensors", "lateral neck flexors":
            add("Neck")
        default:
            break
        }
    }
    if found.isEmpty {
        switch entry.group {
        case "CHEST": add("Chest")
        case "SHOULDERS": add("Shoulders")
        case "BICEPS": add("Biceps")
        case "TRICEPS": add("Triceps")
        case "FOREARMS": add("Forearms")
        case "BACK": add("Back")
        case "GLUTES": add("Glutes")
        case "QUADRICEPS": add("Quadriceps")
        case "HAMSTRINGS": add("Hamstrings")
        case "CALVES": add("Calves")
        case "ABS / CORE": add("Abs")
        case "NECK": add("Neck")
        default: break
        }
    }
    return exerciseMuscleBucketOrder.filter { found.contains($0) }
}

/// Health-bucket entries (Patch 99.11): Cardio = the CARDIO
/// group; Mobility and Rehab = the RECOVERY group — the data
/// cannot split mobility from rehab (all three entries share
/// one sentinel primary), so the same three entries show
/// under both rows until the data says otherwise.
private func healthBucketEntries(label: String, all: [ExerciseEntry]) -> [ExerciseEntry] {
    switch label {
    case "Cardio": return all.filter { $0.group == "CARDIO" }
    // Patch 295: one honest bucket — the data cannot split
    // mobility from rehab, so two identical lists are gone.
    case "Mobility & rehab", "Mobility", "Rehab": return all.filter { $0.group == "RECOVERY" }
    default: return []
    }
}

/// The shared exercise browser (Patch 99.11) — see
/// `ExerciseBrowserMode`. Search wins over browsing: while a
/// query is typed, the content is the flat ranked search list
/// (segments stay visible; clearing the query restores the
/// browse). Drill-down is in-place, never a pushed page:
/// tapping a bucket swaps the list, with a back row on top —
/// the same behavior in a pushed page, a sheet, or an inline
/// embed, and the detail destination stays in one hierarchy.
/// Rows are the one `ExRowView` card in every mode: browse
/// rows open the detail, pick rows show "Added" once listed,
/// swap rows show the name only (the section carries the
/// meaning — the 99.9 reason lines are retired).
struct ExerciseBrowserView: View {
    var mode: ExerciseBrowserMode
    var onSelect: ((ExerciseEntry) -> Void)?
    var addedIds: Set<String>
    var excludeCardio: Bool
    var dayOptions: [LibraryDayOption]
    var onAddToDays: (([Int], ExerciseEntry) -> [Int])?
    var horizontalPadding: CGFloat
    var bottomPadding: CGFloat
    var showHeader: Bool
    var searchPlaceholder: String
    /// Patch 206 (F178): exercises already in the workout,
    /// excluded from every list this browser offers.
    var excludedExerciseIds: Set<String>
    /// Patch 260: recorded history for swap ranking (swap
    /// mode only; empty elsewhere).
    var swapHistory: [(date: Date, exercises: [LoggedExercise])]
    /// Patch 570 (#15): whether pages pushed from this
    /// browser (detail, create-custom) paint the field.
    /// True in a tab/live stack (Library browse, accessory
    /// editor inline); false inside a picker/swap sheet,
    /// where sheetBg governs. Default false: sheet hosts
    /// are the majority; field hosts opt in.
    var pushedPaintsField: Bool
    /// Patch 657: sheet-root close. When set (picker /
    /// swap / preview-picker sheets), the header — and
    /// the drill-down back row — carry the shared exit
    /// circle (X, "Close") at the trailing edge. Nil in
    /// browse (Library, pushed-page chrome is the exit)
    /// and inline (accessory editor), so those surfaces
    /// are unchanged.
    var onClose: (() -> Void)?
    // Patch 375: swap ranking no longer reads the stored
    // equipment/injury profile (Settings page removed), so
    // the browser carries no profile plumbing.

    @State private var query = ""
    /// Patch 536: first-use tip for the Patch 531
    /// long-press preview, anchored on the first row
    /// of whichever exercise list is showing.
    @State private var exercisePreviewTip = ExercisePreviewTip()
    /// Patch 527: search results computed ONCE per query
    /// change (in `searchBinding`'s setter, same update as
    /// the query) and read from state in body. The computed
    /// property it replaces re-ran the full 749-entry ranked
    /// search on EVERY body pass — including every keyboard
    /// animation step reported by the keyboard overlap
    /// reader — dropping frames while typing/scrolling, so
    /// the empty note lingered over late results and rows
    /// smeared/doubled in motion (Dec 25 video). Empty state
    /// and results now read this one array, so they can
    /// never show together.
    @State private var displayedSearchResults: [ExerciseEntry] = []
    @State private var segment: ExerciseBrowserSegment = .all
    @State private var drillBucket: ExerciseBucket? = nil
    @State private var recommendedExpanded = true
    @State private var otherExpanded = true
    @State private var selectedEntry: ExerciseEntry? = nil
    /// Patch 260: swap ranking computed once on appear (the
    /// Patch 259 lesson — never recompute history per render).
    @State private var swapResult: SwapSuggestionResult? = nil
    /// Patch 283 (QA W13): create-custom-exercise page
    /// (Patch 570: pushed, not sheeted), and the entry it
    /// made, held until the page has popped so the
    /// follow-on (detail push / pick / swap) never races
    /// the pop.
    @State private var showCreateCustom = false
    @State private var pendingCreatedEntry: ExerciseEntry? = nil
    /// Patch 690: press-and-hold Edit/Delete for custom
    /// exercises, same editor/confirm as the detail page.
    @State private var editingCustomEntry: ExerciseEntry? = nil
    @State private var deleteCustomEntry: ExerciseEntry? = nil
    /// Patch 541: A-Z scrubber state (browse/pick All;
    /// pick joined in Patch 661/729) —
    /// the letter under the finger while rail-dragging,
    /// driving the big bubble; nil at rest.
    @State private var scrubLetter: String? = nil
    /// Patch 571 (#21): the letter whose section sits at
    /// the top of the list right now — the rail highlights
    /// it at rest, Contacts-style, not only under the
    /// scrubbing finger. Derived from the letter headers'
    /// frames in the scroll coordinate space.
    @State private var currentLetter: String? = nil
    /// Patch 571 (#21): rail letters cached off the scroll
    /// path — the header-frame handler runs per scroll
    /// frame and must not re-derive the 749-entry list.
    @State private var railLetters: [String] = []
    /// Patch 571 (#21): the lazy-landing correction (see
    /// the rail's onScrub) — one at a time, latest wins.
    @State private var railLandingTask: Task<Void, Never>? = nil
    /// Patch 664: the pushed-page bottom reserve (Patch
    /// 600 environment; 118pt under the floating tab
    /// pill, 175.5 with the return-to-workout pill up,
    /// 0 while the keyboard is up). Read only for the
    /// browse rail's bottom clearance — see
    /// `railBottomPadding`. Pick/swap sheets and the
    /// inline list never read it (no tab pill there).
    @Environment(\.platonPushedBottomReserve) private var pushedReserve

    /// Declaration order is the call-site label order (see the
    /// init-order skill): mode, onSelect, addedIds,
    /// excludeCardio, dayOptions, onAddToDays,
    /// horizontalPadding, bottomPadding, showHeader,
    /// searchPlaceholder.
    init(
        mode: ExerciseBrowserMode,
        onSelect: ((ExerciseEntry) -> Void)? = nil,
        addedIds: Set<String> = [],
        excludeCardio: Bool = false,
        dayOptions: [LibraryDayOption] = [],
        onAddToDays: (([Int], ExerciseEntry) -> [Int])? = nil,
        horizontalPadding: CGFloat = PlatonLayout.margin,
        bottomPadding: CGFloat = PlatonLayout.bottomClearance,
        showHeader: Bool = true,
        searchPlaceholder: String = "Search exercises",
        excludedExerciseIds: Set<String> = [],
        swapHistory: [(date: Date, exercises: [LoggedExercise])] = [],
        pushedPaintsField: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.mode = mode
        self.onSelect = onSelect
        self.addedIds = addedIds
        self.excludeCardio = excludeCardio
        self.dayOptions = dayOptions
        self.onAddToDays = onAddToDays
        self.horizontalPadding = horizontalPadding
        self.bottomPadding = bottomPadding
        self.showHeader = showHeader
        self.searchPlaceholder = searchPlaceholder
        self.excludedExerciseIds = excludedExerciseIds
        self.swapHistory = swapHistory
        self.pushedPaintsField = pushedPaintsField
        self.onClose = onClose
    }

    // MARK: - Data

    private var allEntries: [ExerciseEntry] { ExerciseLibrary.loadAll() }

    /// Entries this mode may offer: the picker excludes the
    /// Cardio group (reference L43174); the swap additionally
    /// excludes the exercise being swapped out (it cannot
    /// swap to itself).
    private var modeEntries: [ExerciseEntry] {
        var entries = allEntries
        if !excludedExerciseIds.isEmpty { entries = entries.filter { !excludedExerciseIds.contains($0.id) } }
        if excludeCardio { entries = entries.filter { $0.group != "CARDIO" } }
        if case .swap(let currentId, _) = mode { entries = entries.filter { $0.id != currentId } }
        return entries
    }

    /// Patch 377: id set for the browse-All filter (was an
    /// O(381^2) `modeEntries.contains(entry)` per body pass).
    private var modeEntryIds: Set<String> { Set(modeEntries.map(\.id)) }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Patch 535: the no-results empty state names the
    /// search it could not match.
    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Patch 660: token-ranked search on the
    /// exercise-specific ranker (`rankedExerciseEntries`),
    /// one rule for pick, browse, and swap — and, through
    /// `ExerciseLibrary.search`, the live-workout Add list.
    /// Every mode searches the same haystack (name, group,
    /// equipment, muscles, aliases; pick used to miss
    /// equipment and aliases) and no mode caps the results
    /// (pick's 40-cap silently cut real matches). Best rank
    /// first, customs leading their rank, then alphabetical.
    /// Patch 527: the search field writes through this
    /// binding so the query and its results change in the
    /// SAME update — no frame ever pairs a new query with
    /// the previous query's results (or its empty note).
    private var searchBinding: Binding<String> {
        Binding(
            get: { query },
            set: { setQuery($0) }
        )
    }

    private func setQuery(_ newQuery: String) {
        query = newQuery
        displayedSearchResults = computeSearchResults(for: newQuery)
    }

    private func computeSearchResults(for rawQuery: String) -> [ExerciseEntry] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        // Patch 660: mode no longer changes the matching
        // rules — `modeEntries` already carries each mode's
        // exclusions (Cardio, the swapped-out exercise,
        // already-listed ids), and the ranking, haystack,
        // and no-cap rule are the shared ones.
        return rankedExerciseEntries(
            modeEntries.map {
                (entry: $0, haystack: exerciseSearchHaystack(for: $0))
            },
            query: trimmed)
    }

    /// Swap candidates (W-23, tiered in Patch 99.9): the
    /// reference's same-primary rule alone finds NOTHING for
    /// most exercises, because the library's primary-muscle
    /// strings are inconsistent. Tiers, best first: (0) the
    /// exact primary string; (1) a shared NORMALIZED parent
    /// muscle; (2) the same muscle group. Within a tier,
    /// scored by shared secondaries, ties by name A–Z. No
    /// current entry or no primary means no candidates —
    /// never the whole library. RDLs are allowed generally;
    /// no bans. The tiers are UNCHANGED by this patch; only
    /// their presentation changes (sections, below).
    private var swapCandidates: [(entry: ExerciseEntry, tier: Int)] {
        guard case .swap(let currentId, _) = mode else { return [] }
        let all = allEntries
        // Patch 512: the exercise being swapped OUT may be
        // removed/merged — resolve it by id (candidates
        // stay listed-only), or swapping it offered nothing.
        guard let currentEntry = ExerciseLibrary.entry(forId: currentId),
              let primary = currentEntry.primaryMuscles.first else { return [] }
        let currentSecondaries = currentEntry.secondaryMuscles
        let parentMuscles = Set(currentEntry.primaryMuscles.map(normalizedParentMuscle))
        return all
            .filter { $0.id != currentId && !excludedExerciseIds.contains($0.id) }
            .compactMap { entry -> (entry: ExerciseEntry, tier: Int)? in
                // Patch 315: tier 0 only when the candidate's
                // FIRST primary matches — Chin-Up [lats, biceps]
                // is not a biceps swap for a curl.
                if entry.primaryMuscles.first == primary { return (entry, 0) }
                if entry.primaryMuscles.contains(primary) || !Set(entry.primaryMuscles.map(normalizedParentMuscle)).isDisjoint(with: parentMuscles) { return (entry, 1) }
                if entry.group == currentEntry.group { return (entry, 2) }
                return nil
            }
            // Patch 512: score each candidate once, not
            // twice per sort comparison.
            .map { candidate in
                (entry: candidate.entry, tier: candidate.tier,
                 score: swapScore(for: candidate.entry, currentPrimary: primary,
                                  currentSecondaries: currentSecondaries))
            }
            .sorted { a, b in
                if a.tier != b.tier { return a.tier < b.tier }
                if a.score != b.score { return a.score > b.score }
                return a.entry.name.localizedCaseInsensitiveCompare(b.entry.name) == .orderedAscending
            }
            .map { (entry: $0.entry, tier: $0.tier) }
    }

    private func swapScore(for candidate: ExerciseEntry, currentPrimary: String, currentSecondaries: [String]) -> Int {
        var score = 0
        for secondary in candidate.secondaryMuscles {
            if secondary == currentPrimary || currentSecondaries.contains(secondary) {
                score += 1
            }
        }
        if let candidatePrimary = candidate.primaryMuscles.first,
           currentSecondaries.contains(candidatePrimary) {
            score += 2
        }
        return score
    }

    /// The current entry's muscle-group display name
    /// ("Chest"), for the empty copy.
    private var swapGroupName: String {
        guard case .swap(let currentId, _) = mode else { return "" }
        return ExerciseLibrary.entry(forId: currentId).map { muscleDisplayName($0.group) } ?? ""
    }

    /// Patch 260: ranked suggestions (muscle tier +
    /// equipment + last 8 weeks). Falls back to the raw
    /// tiers until the on-appear computation lands.
    private var rankedSuggestions: [SwapSuggestion] {
        swapResult?.suggestions ?? swapCandidates.map {
            SwapSuggestion(entry: $0.entry, score: 0, reasons: [])
        }
    }

    /// Patch 512: reasons by exercise id, built once from
    /// one ranked-suggestions pass. Each row used to call
    /// `rankedSuggestions` itself — before the on-appear
    /// computation landed that recomputed (and re-sorted)
    /// the full candidate list per row on first render.
    private func swapReasonsById(
        from ranked: [SwapSuggestion]
    ) -> [String: [String]] {
        Dictionary(ranked.map { ($0.entry.id, $0.reasons) },
                   uniquingKeysWith: { first, _ in first })
    }

    private func computeSwapSuggestions() {
        guard case .swap(let currentId, _) = mode,
              let current = ExerciseLibrary.entry(forId: currentId)
        else { return }
        let primary = current.primaryMuscles.first ?? ""
        swapResult = swapSuggestions(
            current: current,
            candidates: swapCandidates.map {
                (entry: $0.entry, tier: $0.tier,
                 secondaryScore: swapScore(for: $0.entry, currentPrimary: primary,
                                           currentSecondaries: current.secondaryMuscles))
            },
            history: swapHistory
        )
    }

    /// Muscle buckets with entries, in bucket order, for this
    /// mode — alphabetical within a bucket.
    private var muscleBuckets: [(label: String, entries: [ExerciseEntry])] {
        var byLabel: [String: [ExerciseEntry]] = [:]
        for entry in modeEntries {
            for label in muscleBucketLabels(for: entry) {
                byLabel[label, default: []].append(entry)
            }
        }
        return exerciseMuscleBucketOrder.compactMap { label in
            guard let entries = byLabel[label], !entries.isEmpty else { return nil }
            return (label, entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        }
    }

    /// Health buckets, in reference order. The picker hides
    /// the Cardio row (Cardio exclusion); Mobility and Rehab
    /// share the RECOVERY entries.
    private var healthBuckets: [(label: String, entries: [ExerciseEntry])] {
        ["Cardio", "Mobility & rehab"].compactMap { label in
            if excludeCardio && label == "Cardio" { return nil }
            let entries = healthBucketEntries(label: label, all: modeEntries)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return (label, entries)
        }
    }

    private func bucketEntries(_ bucket: ExerciseBucket) -> [ExerciseEntry] {
        switch bucket {
        case .muscle(let label):
            return muscleBuckets.first { $0.label == label }?.entries ?? []
        case .health(let label):
            return healthBuckets.first { $0.label == label }?.entries ?? []
        }
    }

    // MARK: - Patch 541 A-Z rail (browse/pick All)

    /// The alphabetical All list for this mode: the whole
    /// library this mode may offer, A–Z, uncapped (browse
    /// since Patch 541; pick since Patch 661 — it used to
    /// show 40 rows in file order). `modeEntries` already
    /// carries each mode's exclusions (Cardio in pick, the
    /// swapped-out exercise, already-listed ids).
    private var alphabeticalAllEntries: [ExerciseEntry] {
        ExerciseLibrary.search("").filter { entry in
            modeEntryIds.contains(entry.id)
        }
    }

    /// Patch 661: pick-All composition. Customs sit once,
    /// under their own "Your exercises" header at the top
    /// (they used to lead the 40-cap unexplained — Dec 29
    /// video), alphabetical among themselves; the A–Z list
    /// below them is the bundled remainder, so no exercise
    /// is listed twice and the letter anchors/rail describe
    /// exactly the list they jump through.
    private var pickCustomEntries: [ExerciseEntry] {
        alphabeticalAllEntries.filter(\.isCustomExercise)
    }

    private var pickAlphabeticalEntries: [ExerciseEntry] {
        alphabeticalAllEntries.filter { !$0.isCustomExercise }
    }

    /// The list the rail's letters/anchors describe: browse
    /// jumps through the whole alphabetical list (customs
    /// integrated A–Z there, unchanged); pick jumps through
    /// the bundled A–Z list under "Your exercises".
    private var railEntries: [ExerciseEntry] {
        mode == .pick ? pickAlphabeticalEntries : alphabeticalAllEntries
    }

    /// Rail shows only on an alphabetical list: browse or
    /// pick, All segment, no search, no drill-down. Never
    /// swap (ranked sections would lie) and never while
    /// searching (ranked results would lie).
    private var showsLetterRail: Bool {
        (mode == .browse || mode == .pick) && segment == .all
            && !isSearching && drillBucket == nil
    }

    /// Patch 664 (mockup panel 664): trailing space the
    /// cards give up while the rail shows, so the letters
    /// sit in a reserved margin instead of on the cards'
    /// right edge (over the pick rows' "Added" label).
    /// The rail's strip stays 44pt wide with the letters
    /// centred 22pt from the browser's trailing edge;
    /// narrowing the cards 32pt puts the card edge 10pt
    /// left of the letter centres, so a caption letter
    /// (~8pt wide) clears the card by ~6pt. The strip's
    /// invisible drag area still overlaps the card edge
    /// by 12pt — Contacts' index does the same, and the
    /// card's tap/long-press keep the rest of the row.
    /// Zero whenever the rail is hidden, so search,
    /// Muscle/Health, drill-downs, and swap keep their
    /// full-width cards byte-for-byte.
    private var railTrailingReserve: CGFloat {
        showsLetterRail ? 32 : 0
    }

    /// Patch 664: the browse rail's bottom clearance
    /// over the floating tab pill. Verified from code:
    /// the Library host (`ExerciseLibraryView`) lifts
    /// this browser's bottom edge 112pt above the screen
    /// bottom (its `bottomClearance` 106 clear strip +
    /// the stack's `space6`), and the pill's top edge
    /// sits 108.5pt above the screen bottom (Patch
    /// 615), so the rail — full height of the scroll
    /// area — ended just 3.5pt above the pill, and with
    /// the return-to-workout pill up (its top at
    /// 166pt) the bottom letters sat behind it, fixed
    /// overlay that cannot scroll clear. Browse now
    /// pads the rail's bottom by at least one `gap`
    /// (bottom edge 121.5pt up, 13pt clear of the pill)
    /// and by however much more the pushed reserve
    /// asks for (175.5 with the return pill, one `gap`
    /// above it), following Patch 628.1's floor-plus-
    /// reserve shape. The reserve reads 0 while the
    /// keyboard is up; the `gap` floor then just lifts
    /// the last letter a little above the keys. Pick
    /// sheets have no tab pill (the rail ends at the
    /// sheet's safe-area bottom) and the inline list's
    /// rail ends above its Save/Cancel rows, so both
    /// keep a flush bottom.
    private var railBottomPadding: CGFloat {
        guard mode == .browse else { return 0 }
        let hostLift = PlatonLayout.bottomClearance
            + PlatonLayout.space6
        return max(PlatonLayout.gap, pushedReserve - hostLift)
    }

    /// Letters present in the rail's list, in order.
    private var railEntryLetters: [String] {
        ExerciseLetterRail.letters(in: railEntries.map(\.name))
    }

    /// First entry id per letter (the scroll anchor row),
    /// computed once per list — never per row.
    private func firstEntryIDByLetter(in entries: [ExerciseEntry]) -> [String: String] {
        var map: [String: String] = [:]
        for entry in entries {
            guard let letter = ExerciseLetterRail.firstLetter(of: entry.name)
            else { continue }
            if map[letter] == nil { map[letter] = entry.id }
        }
        return map
    }

    /// Patch 571 (#21): which letter's section is at the
    /// top, from the realized headers' frames. The last
    /// header at or above the top edge owns the position;
    /// before the first header reaches it (pick's "Your
    /// exercises" section still showing), the first letter
    /// does. Only writes
    /// state on an actual change, so scrolling inside one
    /// section never re-renders the list.
    private func updateCurrentLetter(frames: [String: CGFloat]) {
        guard showsLetterRail else { return }
        let letters = railLetters.isEmpty ? railEntryLetters : railLetters
        guard !letters.isEmpty else { return }
        let passed = letters.filter { (frames[$0] ?? .infinity) <= 12 }
        let candidate: String
        if let last = passed.last {
            candidate = last
        } else if let firstVisible = letters.first(where: { frames[$0] != nil }),
                  let index = letters.firstIndex(of: firstVisible),
                  index > 0 {
            candidate = letters[index - 1]
        } else {
            candidate = letters[0]
        }
        if candidate != currentLetter {
            currentLetter = candidate
        }
    }

    // MARK: - Body

    /// Patch 658: the pick/swap tap, one place —
    /// resign the search (Patch 683: focused only
    /// if the user tapped it) BEFORE
    /// `onSelect` dismisses the sheet (or collapses
    /// the accessory editor's inline list), so the
    /// keyboard leaves with the picker instead of
    /// UIKit restoring it onto the name field
    /// behind. Every pick/swap path routes here:
    /// row tap, long-press Add/Swap-in, and the
    /// create-custom follow-on. Browse taps and
    /// Form-guide pushes deliberately do NOT route
    /// here — a push keeps the search state, and
    /// resigning on push/disappear would kill the
    /// keyboard the user is still using.
    private func select(_ entry: ExerciseEntry) {
        PlatonKeyboard.resign()
        onSelect?(entry)
    }

    // Visual revert (Patch 694): sheet-root X removed with 657;
    // closePicker/onClose gone, select resign chain kept.

    /// Patch 206 (F147): typed destination binding.
    private var selectedEntryBinding: Binding<Bool> {
        Binding(
            get: { selectedEntry != nil },
            set: { if !$0 { selectedEntry = nil } }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Patch 627: the pinned header as one unit, so
            // it covers the full width in every mode —
            // browse, pick/swap, and drill-down (search
            // only, no pill). Patch 640: the fade band
            // that hides scrolling slices under it now
            // lives on the ScrollView below, not here.
            VStack(spacing: 0) {
            if drillBucket == nil, showHeader, mode != .browse {
                headerView
            }
            if drillBucket != nil {
                backRow
            }
            // Patch 728: pick/swap open keyboard-DOWN too
            // — the list/segments first, tap search to
            // type. Browse already did; no exercise
            // search raises the keyboard on open now.
            PlatonSearchField(placeholder: searchPlaceholder, text: searchBinding)
                .padding(.horizontal, horizontalPadding)
            if drillBucket == nil {
                // Patch 206 (F168): the shared segment control.
                PlatonSegmentControl(
                    options: ExerciseBrowserSegment.allCases,
                    selection: $segment,
                    icon: { segment in
                        switch segment {
                        case .all: return "person.fill"
                        case .muscle: return "dumbbell.fill"
                        case .health: return "heart.fill"
                        }
                    }
                ) { $0.rawValue }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, horizontalPadding)
                    // Patch 312 (Dec 18 video): the pill sat
                    // flush against the list, so scrolling
                    // rows clipped hard against its bottom
                    // edge; a permanent gap below fixed that.
                    // Patch 552 (Dec 26 screenshot): the gap
                    // itself became the fault — a sliced card
                    // floated as a detached sliver under the
                    // pills. The spacing now lives inside the
                    // scroll content (the list's own top
                    // padding; Patch 661 moved the create row
                    // that used to carry it to the bottom),
                    // so at rest the gap is identical, and
                    // scrolling cards clip flush at the pill
                    // row's bottom edge instead of stranding a
                    // sliver in the space below it.
                    .padding(.top, PlatonLayout.space6)
                    .padding(.bottom, 0)
            }
            }
            ScrollViewReader { scrollProxy in
            ZStack(alignment: .trailing) {
            ScrollView {
                VStack(spacing: 0) {
                    // Patch 567 (#13): scroll-reset anchor.
                    Color.clear.frame(height: 0)
                        .id("platonLibraryTop")
                    // Patch 661: no create-custom row at
                    // the top. The content's own space12 top
                    // padding carries the at-rest gap under
                    // the pills (Patch 552's clip-edge rule:
                    // the scroll clip sits flush under the
                    // pill row, the 12 lives inside the
                    // scroll content). Drill-down keeps 12.
                    contentView
                    // Patch 661: create-custom is the last
                    // row of every list — under typed-search
                    // results, under the no-results empty
                    // state, and at the foot of the
                    // empty-query lists (browse All, pick
                    // All, Muscle/Health buckets and their
                    // drill-downs, swap sections). The food
                    // sheet's bottom-of-search precedent
                    // (Patch 120.1), kept in empty-query
                    // here so creating never requires typing
                    // first. Gap is the row gap, so it reads
                    // as the list's next card.
                    CreateCustomExerciseRow { showCreateCustom = true }
                        .padding(.horizontal, horizontalPadding)
                        // Patch 664: the foot row is a card
                        // in the same list, so it narrows
                        // with the rest while the rail
                        // shows and keeps full width in
                        // search/swap.
                        .padding(.trailing, railTrailingReserve)
                        .padding(.top, PlatonLayout.gapRow)
                }
                .padding(.bottom, bottomPadding)
            }
            // Patch 733: this browser manages its own
            // bottom room per host (`bottomPadding`:
            // Library strip + clearance, pick sheets
            // 24/margin, inline list 0) and its letter
            // rail clears the pill separately
            // (`railBottomPadding`) — the shell margin
            // stands down here so it never doubles.
            .platonFooterOwnedBottomClearance()
            // Patch 640 (Dec 29, 2026, sliver mockup
            // panel 3): fade band pinned to the
            // ScrollView's own top edge — opaque over
            // the 12pt rest gap, fading to clear over
            // the next 8pt. Replaces 627's opaque band
            // hung below the header, whose invisible
            // bottom edge stranded a hard full-width
            // card slice under the narrower pill.
            // Overlay on the ScrollView frame does not
            // scroll with content and sits above it by
            // construction; inside this ZStack the A–Z
            // rail still draws above the band. At rest
            // the band covers only the empty gap above
            // the first card, so the look is unchanged.
            .overlay(alignment: .top) {
                PlatonHeaderBand()
                    .frame(
                        height: PlatonLayout.space12
                            + PlatonLayout.space8)
            }
            .scrollDismissesKeyboard(.interactively)
            // Patch 571 (#21): letter headers report their
            // position in this space so the rail can
            // highlight the section at the top.
            .coordinateSpace(name: "platonLibraryScroll")
            .onPreferenceChange(LetterHeaderFrameKey.self) { frames in
                updateCurrentLetter(frames: frames)
            }
            // Patch 527: list content swaps are instant cuts
            // (Patch 479 precedent) — an animated swap
            // cross-fades the empty note over incoming
            // results and morphs rows over each other on a
            // segment/drill change (Dec 25 video). The
            // segment pill itself is outside this ScrollView
            // and keeps its Patch 519 slide.
            .animation(nil, value: query)
            .animation(nil, value: segment)
            .animation(nil, value: drillBucket)
            // Patch 567 (#13): a segment or drill change
            // starts at the top of the new list, like
            // Apple's lists — never mid-list at the old
            // offset, never clamped-jumping.
            .onChange(of: segment) { _, _ in
                scrollProxy.scrollTo("platonLibraryTop", anchor: .top)
                if showsLetterRail { railLetters = railEntryLetters }
            }
            .onChange(of: drillBucket) { _, _ in
                scrollProxy.scrollTo("platonLibraryTop", anchor: .top)
                if showsLetterRail { railLetters = railEntryLetters }
            }
            // Patch 541: Contacts-style A-Z rail on the
            // alphabetical All lists (browse since 541,
            // pick since Patch 661). Never swap (ranked
            // sections would lie) and never while searching
            // or drilled into a bucket. Patch 664: the
            // cards narrow 32pt while it shows
            // (`railTrailingReserve`), so the letters sit
            // in the reserved trailing margin, not on the
            // cards; the drag strip stays 44pt wide. In
            // browse the rail's bottom also clears the
            // floating tab pill (`railBottomPadding`).
            if showsLetterRail {
                ExerciseLetterRail(
                    letters: railLetters.isEmpty
                        ? railEntryLetters : railLetters,
                    scrubLetter: $scrubLetter,
                    currentLetter: currentLetter
                ) { letter in
                    // Patch 566 (Apple-feel #12): ONE jump
                    // per letter, unanimated, like Contacts.
                    // Patch 571 (#21): a lazy list can miss
                    // that landing — the target header is
                    // not realized yet and row heights are
                    // estimates, so the first jump lands
                    // near the letter, not on it. One
                    // correction 90ms later, only if this
                    // letter is still the scrub target (the
                    // guard Patch 566's removed 0.3s
                    // re-jump lacked — it fired under a
                    // finger that had already moved on and
                    // read as a double-step).
                    scrollProxy.scrollTo(
                        ExerciseLetterRail.anchorID(for: letter),
                        anchor: .top)
                    railLandingTask?.cancel()
                    railLandingTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled else { return }
                        scrollProxy.scrollTo(
                            ExerciseLetterRail.anchorID(for: letter),
                            anchor: .top)
                    }
                }
                .padding(.trailing, 0)
                .padding(.bottom, railBottomPadding) // Patch 664
            }
            if let scrubLetter, showsLetterRail {
                Text(scrubLetter)
                    .platonFont(PlatonType.hero, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                    .frame(width: 64, height: 64)
                    .background(PlatonColor.surfaceSolid)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
                    .padding(.trailing, 56)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    // Patch 571 (#21): the bubble springs
                    // in and out on the shared spring
                    // instead of popping; the letter inside
                    // still swaps instantly per tick.
                    // Reduce Motion cuts via PlatonMotion.
                    .transition(.scale(scale: 0.8)
                        .combined(with: .opacity))
            }
            }
            .animation(PlatonMotion.spring, value: scrubLetter == nil)
            }
        }
        .navigationDestination(isPresented: selectedEntryBinding) {
            if let entry = selectedEntry {
                // Patch 402: back to the library list, one level.
                ExerciseDetailView(entry: entry, onBack: { selectedEntry = nil },
                                   dayOptions: dayOptions, onAddToDays: onAddToDays,
                                   paintsField: pushedPaintsField)
            }
        }
        // Patch 283 (QA W13): the search text prefills the
        // name. Created in browse, the detail opens (with its
        // Add to workout flow); created in pick/swap, it is
        // selected on the spot, exactly like tapping its row.
        // Patch 570 (#15): pushed inside the host stack
        // (tab stack in browse, the picker/swap sheet's own
        // stack in pick/swap) instead of a sheet over it.
        // The follow-on runs when the page has popped —
        // the old sheet's onDismiss, as an onChange.
        .navigationDestination(isPresented: $showCreateCustom) {
            CreateCustomExerciseView(
                initialName: query.trimmingCharacters(in: .whitespacesAndNewlines),
                pushedPaintsField: pushedPaintsField,
                onExit: { showCreateCustom = false }
            ) { entry in
                pendingCreatedEntry = entry
            }
        }
        // Patch 690: edit/delete destinations for the
        // press-and-hold menu — same editor and same
        // destructive confirm wording as the detail page.
        .navigationDestination(item: $editingCustomEntry) { entry in
            CreateCustomExerciseView(
                editingEntry: entry,
                pushedPaintsField: pushedPaintsField,
                onExit: { editingCustomEntry = nil }
            ) { _ in
                displayedSearchResults = computeSearchResults(for: query)
            }
        }
        .overlay {
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: Binding(
                        get: { deleteCustomEntry != nil },
                        set: { if !$0 { deleteCustomEntry = nil } }),
                    title: "Delete this custom exercise?",
                    message: "\(deleteCustomEntry?.name ?? "This exercise") will be removed from your library. Workouts you already recorded keep it by name; programs or days still listing it will show it as unavailable until you remove or swap it there. This cannot be undone.",
                    confirmLabel: "Delete exercise",
                    destructive: true,
                    onConfirm: {
                        if let entry = deleteCustomEntry,
                           ExerciseLibrary.deleteCustomExercise(id: entry.id) {
                            displayedSearchResults = computeSearchResults(for: query)
                        }
                        deleteCustomEntry = nil
                    },
                    clear: { deleteCustomEntry = nil })
        }
        .onChange(of: showCreateCustom) { _, isShowing in
            guard !isShowing else { return }
            // Patch 527: a just-created custom can match the
            // standing query; refresh the one results array.
            displayedSearchResults = computeSearchResults(for: query)
            guard let entry = pendingCreatedEntry else { return }
            pendingCreatedEntry = nil
            switch mode {
            case .browse:
                // Patch 658: a push — no resign (the
                // detail opens over the search state).
                selectedEntry = entry
            case .pick, .swap:
                // Patch 658: resign-then-select, like
                // a row tap — the follow-on dismisses
                // the sheet / collapses the inline
                // list, and the keyboard must not be
                // restored onto the page behind.
                select(entry)
            }
        }
        .onAppear {
            computeSwapSuggestions()
            // Patch 571 (#21): refresh the cached rail
            // letters (a just-created custom exercise can
            // add a letter) off the scroll path.
            if showsLetterRail { railLetters = railEntryLetters }
        }
        // Patch 602: no Done pill — swipe the keyboard
        // down or tap a row (Apple way).
    }

    /// The reference sheet header: "Select exercise" + "Choose
    /// the exercise you'd like to add." Pick and swap surfaces
    /// only — the Library has the pushed-page chrome title.
    private var headerView: some View {
        // Patch 657 (729): title/subtitle keep their exact
        // look; a sheet root adds the shared exit circle
        // at the trailing edge, centred on the title block.
        HStack(alignment: .center, spacing: PlatonLayout.gap) {
            VStack(alignment: .leading, spacing: PlatonLayout.space3) {
                Text("Select exercise")
                    .platonFont(PlatonType.title, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                Text(swapHeaderSubtitle)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .lineSpacing(3)
            }
            Spacer(minLength: 0)
            if let onClose {
                PlatonExitCircleButton(exit: .close("Close"), action: onClose)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, horizontalPadding)
        // Patch 538: was 8 — the title crowded the sheet's
        // rounded corner (user screenshot, Dec 26, 2026).
        .padding(.top, PlatonLayout.sheetHeaderTop)
        .padding(.bottom, PlatonLayout.space6)
    }

    /// Drill-down back row: returns to the bucket list, with a
    /// fresh query. Label names the list it returns to.
    @ViewBuilder
    private var backRow: some View {
        if let onClose {
            // Patch 657 (729): sheet root — back button and
            // X as siblings (no nested buttons), 44 tall
            // between the same paddings.
            HStack(spacing: PlatonLayout.gap) {
                Button {
                    drillBucket = nil
                    setQuery("")
                } label: {
                    HStack(spacing: PlatonLayout.space6) {
                        Image(systemName: "chevron.left")
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        Text(backLabel)
                    }
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .contentShape(Rectangle())
                    .frame(minHeight: 44)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                Spacer(minLength: 0)
                PlatonExitCircleButton(exit: .close("Close"), action: onClose)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, PlatonLayout.sheetHeaderTop)
            .padding(.bottom, PlatonLayout.space4)
        } else {
            // Browse / inline: pre-657 row exact — pushed
            // chrome (or editor page) is the exit, no X.
            Button {
                drillBucket = nil
                setQuery("")
            } label: {
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "chevron.left")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    Text(backLabel)
                    Spacer()
                }
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, mode == .browse ? 8 : PlatonLayout.sheetHeaderTop)
                .padding(.bottom, PlatonLayout.space4)
                .contentShape(Rectangle())
                .frame(minHeight: 44)
            }
            .buttonStyle(PlatonPressOpacityStyle())
        }
    }

    /// Patch 260: swap header explains the ranking honestly —
    /// stalled framing, 8-week basis, or the plain default
    /// when there is no history to rank from.
    private var swapHeaderSubtitle: String {
        guard case .swap(_, let currentName) = mode else {
            return "Choose the exercise you'd like to add."
        }
        var base: String
        if swapResult?.currentStalled == true {
            base = "Progress on \(currentName) has stalled — a fresh variation can help."
        } else if swapResult?.usedHistory == true {
            base = "Based on your past 8 weeks of training."
        } else {
            base = "Choose the exercise you'd like to swap in."
        }
        return base
    }

    /// Patch 100 (M4): the drill-down back row always reads
    /// "Back" — never the bucket name ("Muscle"/"Health").
    private var backLabel: String {
        "Back"
    }

    @ViewBuilder
    private var contentView: some View {
        // Patch 281 (QA W12): search works inside a
        // Muscle/Health drill-down too — results are the
        // bucket's entries matching the query, not the
        // whole bucket ignoring what was typed.
        if isSearching, let bucket = drillBucket {
            let bucketIds = Set(bucketEntries(bucket).map(\.id))
            cardList(displayedSearchResults.filter { bucketIds.contains($0.id) },
                     emptyText: "No exercises in this group match that search.")
        } else if let bucket = drillBucket {
            cardList(bucketEntries(bucket), emptyText: "No exercises in this group yet.")
        } else if isSearching {
            cardList(displayedSearchResults, emptyText: "No exercises match that search.")
        } else {
            switch segment {
            case .all:
                allContent
            case .muscle:
                bucketRows(muscleBuckets, makeBucket: ExerciseBucket.muscle)
            case .health:
                bucketRows(healthBuckets, makeBucket: ExerciseBucket.health)
            }
        }
    }

    @ViewBuilder
    private var allContent: some View {
        switch mode {
        case .browse:
            // The library search with an empty query: the whole
            // library, alphabetical, no cap. Patch 541: rows
            // carry first-of-letter anchors for the A-Z rail.
            cardList(alphabeticalAllEntries, letterAnchors: true)
        case .pick:
            // Patch 661: the picker All list is the library
            // list — full, alphabetical, uncapped, letter
            // headers + A–Z rail — with customs lifted into
            // a "Your exercises" section at the top instead
            // of leading a 40-row file-order cap unexplained.
            // Added rows keep their state in both sections
            // (same `entryRow`).
            cardList(pickAlphabeticalEntries, letterAnchors: true,
                     leadingCustoms: pickCustomEntries)
        case .swap:
            swapSections
        }
    }

    /// The swap All view: "Recommended alternatives" (tiers
    /// 0–1) and "Other alternatives" (tier 2) as collapsible
    /// sections, both expanded by default — the reference
    /// sheet's composition. An empty section is omitted
    /// entirely; both empty is the honest empty note.
    private var swapSections: some View {
        // Patch 512: one ranked pass feeds both sections
        // and every row's reason chips.
        let ranked = rankedSuggestions
        let recommended = Array(ranked.prefix(8)).map(\.entry)
        let other = Array(ranked.dropFirst(8)).map(\.entry)
        let reasonsById = swapReasonsById(from: ranked)
        return Group {
            if recommended.isEmpty && other.isEmpty {
                PlatonEmptyState(
                    icon: "arrow.left.arrow.right",
                    title: "No alternatives to recommend",
                    message: "No other exercise in the library works the \(swapGroupName) group — nothing honest to recommend here.",
                    compact: true
                )
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, PlatonLayout.space12)
            } else {
                VStack(spacing: PlatonLayout.gap) {
                    if !recommended.isEmpty {
                        sectionBlock(title: "Recommended alternatives", expanded: $recommendedExpanded, entries: recommended, swapReasonsById: reasonsById)
                    }
                    if !other.isEmpty {
                        sectionBlock(title: "Other alternatives", expanded: $otherExpanded, entries: other, swapReasonsById: reasonsById)
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, PlatonLayout.space12)
            }
        }
    }

    private func sectionBlock(title: String, expanded: Binding<Bool>, entries: [ExerciseEntry], swapReasonsById: [String: [String]] = [:]) -> some View {
        VStack(spacing: PlatonLayout.gapRow) {
            // Patch 569 (#12): shared disclosure — the swap
            // sections cut and never ticked.
            Button { PlatonDisclosure.toggle { expanded.wrappedValue.toggle() } } label: {
                HStack {
                    Text(title)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .platonDisclosureChevron(expanded: expanded.wrappedValue)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.muted)
                }
                .contentShape(Rectangle())
                .padding(.vertical, PlatonLayout.space4)
            }
            .buttonStyle(PlatonPressOpacityStyle())
            if expanded.wrappedValue {
                ForEach(entries, id: \.id) { entry in
                    entryRow(entry, swapReasonsById: swapReasonsById)
                }
            }
        }
    }

    private func bucketRows(_ buckets: [(label: String, entries: [ExerciseEntry])], makeBucket: @escaping (String) -> ExerciseBucket) -> some View {
        VStack(spacing: PlatonLayout.gapRow) {
            ForEach(buckets, id: \.label) { bucket in
                Button {
                    setQuery("")
                    drillBucket = makeBucket(bucket.label)
                } label: {
                    bucketRow(label: bucket.label)
                }
                .buttonStyle(PlatonRowHighlightStyle(cornerRadius: PlatonLayout.radiusRow)) // Patch 567 (#1)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.top, PlatonLayout.space12)
    }

    /// A drill-down row: the bucket name, in the
    /// card geometry — no artwork. The reference rows carry
    /// anatomy thumbnails; Platón's tokens carry none for
    /// muscle groups, and none is invented here.
    private func bucketRow(label: String) -> some View {
        HStack(spacing: PlatonLayout.space11) {
            Text(label)
                .platonFont(PlatonType.body, weight: .semibold)
                .tracking(PlatonType.trackingRow)
                .foregroundStyle(PlatonColor.text)
            Spacer()
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
    }

    private func cardList(_ entries: [ExerciseEntry], emptyText: String = "No exercises yet.", letterAnchors: Bool = false, leadingCustoms: [ExerciseEntry] = []) -> some View {
        // Patch 512: one ranked pass per list, not per row.
        let reasonsById: [String: [String]] = {
            if case .swap = mode { return swapReasonsById(from: rankedSuggestions) }
            return [:]
        }()
        return Group {
            if entries.isEmpty && leadingCustoms.isEmpty {
                // Patch 535: proper empty state. Searching
                // names the unmatched search and offers
                // Clear search, which goes through
                // `setQuery` so the query and its results
                // still change in the same update (Patch
                // 527 — empty and results never co-show,
                // search still runs once per change). Not
                // searching, `emptyText` is the title and
                // the create-custom row below (Patch 661)
                // is the way forward, so no action pill.
                PlatonEmptyState(
                    icon: isSearching ? "magnifyingglass" : "dumbbell",
                    title: isSearching ? "No exercises match \"\(trimmedQuery)\"" : emptyText,
                    message: isSearching
                        ? (emptyText == "No exercises match that search."
                            ? "Check the spelling, or try fewer words."
                            : emptyText)
                        : "Create a custom exercise below, or try another group.",
                    compact: true,
                    actionTitle: isSearching ? "Clear search" : nil,
                    action: { setQuery("") }
                )
                .padding(.horizontal, horizontalPadding)
                // Patch 664: same reserved margin as the
                // cards (the rail can show over an empty
                // All list); zero in search/drill/swap.
                .padding(.trailing, railTrailingReserve)
                .padding(.top, PlatonLayout.space12)
            } else {
                let anchorMap = letterAnchors
                    ? firstEntryIDByLetter(in: entries) : [:]
                LazyVStack(spacing: PlatonLayout.gapRow) {
                    // Patch 661: pick-All's "Your exercises"
                    // section — the shared section header
                    // (same furniture as the letter headers
                    // below it) over the custom rows, which
                    // keep their Added state and "· Custom"
                    // subline. Empty on every other list.
                    if !leadingCustoms.isEmpty {
                        PlatonSectionHeader(title: "Your exercises")
                            .accessibilityAddTraits(.isHeader)
                        ForEach(leadingCustoms, id: \.id) { entry in
                            entryRow(entry, swapReasonsById: reasonsById,
                                     isTipAnchor: entry.id == leadingCustoms.first?.id)
                        }
                    }
                    ForEach(entries, id: \.id) { entry in
                        // Patch 571 (#21): Contacts
                        // furniture — a letter header opens
                        // each section (browse/pick All only;
                        // other lists pass letterAnchors:
                        // false and get plain rows exactly
                        // as before). The header carries the
                        // rail's scroll anchor and reports
                        // its frame for the rail's current-
                        // letter highlight.
                        if letterAnchors,
                           let letter = ExerciseLetterRail.firstLetter(of: entry.name),
                           entry.id == anchorMap[letter] {
                            PlatonSectionHeader(title: letter)
                                .accessibilityAddTraits(.isHeader)
                                .background {
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: LetterHeaderFrameKey.self,
                                            value: [letter: proxy.frame(
                                                in: .named("platonLibraryScroll")).minY])
                                    }
                                }
                                .id(ExerciseLetterRail.anchorID(for: letter))
                        }
                        entryRow(entry, swapReasonsById: reasonsById,
                                 isTipAnchor: leadingCustoms.isEmpty
                                     && entry.id == entries.first?.id)
                    }
                }
                .padding(.horizontal, horizontalPadding)
                // Patch 664 (729): cards + letter/"Your
                // exercises" headers narrow by the rail's
                // reserved margin while it shows; search,
                // drill-down and swap pass zero, full width.
                .padding(.trailing, railTrailingReserve)
                .padding(.top, PlatonLayout.space12)
            }
        }
    }

    /// One row, per mode — the one `ExRowView` card. Browse
    /// rows open the detail; pick rows select (disabled + 
    /// "Added" once listed); swap rows show the name only.
    @ViewBuilder
    private func entryRow(_ entry: ExerciseEntry, swapReasonsById: [String: [String]] = [:], isTipAnchor: Bool = false) -> some View {
        // Patch 531: long-press preview menu (Photos/Files
        // style) on picker/library/swap rows — the one
        // exercise surface whose long-press is free. The
        // live-workout header and the preview rows already
        // own long-press for drag-reorder (Patch 269), and
        // Schedule day cards own it too (Patch 529), so no
        // contextMenu goes on those. A scroll drag cancels
        // the press, tap still opens/selects, and the rows
        // keep the plain style (Patch 527 solid rows).
        // Patch 536: the first row also anchors the
        // long-press tip (below the row, arrow up);
        // every other row renders exactly as before.
        Group {
        switch mode {
        case .browse:
            Button { selectedEntry = entry } label: {
                ExRowView(entry: entry, isSelected: selectedEntry?.id == entry.id)
            }
            // Patch 527: scrolling rows lost the press-dim
            // (it smeared while scrolling, Dec 25 video).
            // Patch 567 (#1): the opaque wash replaces it —
            // touch-down highlight, cleared by the system
            // when the scroll takes the touch, no dim, no
            // spring back. Rest look identical.
            .buttonStyle(PlatonRowHighlightStyle(cornerRadius: PlatonLayout.radiusRow))
            .contextMenu {
                entryRowMenu(entry)
            } preview: {
                ExerciseLongPressPreview(entry: entry)
            }
        case .pick:
            let isAdded = addedIds.contains(entry.id)
            Button { select(entry) } label: { // Patch 658
                ExRowView(entry: entry, showAdded: isAdded)
            }
            .buttonStyle(PlatonRowHighlightStyle(cornerRadius: PlatonLayout.radiusRow)) // Patch 567 (#1)
            .disabled(isAdded)
            // Patch 531: contextMenu sits OUTSIDE .disabled
            // so an already-added row can still be held for
            // its preview and Form guide; the menu itself
            // omits Add for added rows.
            .contextMenu {
                entryRowMenu(entry)
            } preview: {
                ExerciseLongPressPreview(entry: entry)
            }
        case .swap:
            Button { select(entry) } label: { // Patch 658
                ExRowView(entry: entry, hideSubline: true,
                          reasonChips: swapReasonsById[entry.id] ?? [])
            }
            .buttonStyle(PlatonRowHighlightStyle(cornerRadius: PlatonLayout.radiusRow)) // Patch 567 (#1)
            .contextMenu {
                entryRowMenu(entry)
            } preview: {
                ExerciseLongPressPreview(entry: entry)
            }
        }
        }
        .platonTipAnchor(
            exercisePreviewTip,
            isActive: isTipAnchor,
            arrowEdge: .top
        ) {
            exercisePreviewTip.invalidate(reason: .actionPerformed)
        }
    }

    /// Patch 531: the long-press menu — existing actions
    /// only, per mode. Form guide opens the same detail
    /// page a browse tap opens (its History tab lives
    /// there; no separate History destination exists to
    /// wire). Pick adds, swap swaps in — the same
    /// `onSelect` the row tap fires. No Delete: these
    /// rows have no delete action (custom-exercise delete
    /// lives on the detail page), so none is invented.
    @ViewBuilder
    private func entryRowMenu(_ entry: ExerciseEntry) -> some View {
        if case .pick = mode, !addedIds.contains(entry.id) {
            Button {
                exercisePreviewTip.invalidate(reason: .actionPerformed)
                select(entry) // Patch 658
            } label: {
                Label("Add exercise", systemImage: "plus.circle")
            }
        }
        if case .swap = mode {
            Button {
                exercisePreviewTip.invalidate(reason: .actionPerformed)
                select(entry) // Patch 658
            } label: {
                Label("Swap in", systemImage: "arrow.left.arrow.right")
            }
        }
        Button {
            exercisePreviewTip.invalidate(reason: .actionPerformed)
            selectedEntry = entry
        } label: {
                Label("Form Guide / History", systemImage: "book")
        }
        // Patch 690: custom exercises carry Edit/Delete
        // in the same anchored press-and-hold menu (the
        // detail page keeps its buttons too). Bundled
        // rows unchanged. Tap still opens/selects.
        if entry.isCustomExercise {
            Button {
                exercisePreviewTip.invalidate(reason: .actionPerformed)
                editingCustomEntry = entry
            } label: {
                Label("Edit custom exercise", systemImage: "pencil")
            }
            Button(role: .destructive) {
                exercisePreviewTip.invalidate(reason: .actionPerformed)
                deleteCustomEntry = entry
            } label: {
                Label("Delete custom exercise", systemImage: "trash")
            }
            .tint(PlatonColor.danger)
        }
    }
}

/// Patch 571 (#21): letter-header top positions in the
/// library scroll space, for the rail's current-letter
/// highlight. Only realized (lazy) headers report.
private struct LetterHeaderFrameKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] { [:] }
    static func reduce(
        value: inout [String: CGFloat],
        nextValue: () -> [String: CGFloat]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 541: the Contacts-style A-Z scrubber rail.
/// Letters present in the list only (a letter with no
/// exercises would jump nowhere — the rail never lies).
/// Patch 664: the visible letters sit in the 32pt
/// trailing margin the cards reserve while the rail
/// shows; the invisible drag strip is 44pt wide.
/// Dragging reports each
/// new letter once (haptic tick in the rail), the caller
/// scrolls and shows the big bubble. Pure letter helpers
/// are static and unit-tested.
struct ExerciseLetterRail: View {
    var letters: [String]
    @Binding var scrubLetter: String?
    /// Patch 571 (#21): the section at the top of the
    /// list, highlighted at rest like Contacts.
    var currentLetter: String? = nil
    var onScrub: (String) -> Void

    /// First letter of a name, uppercased; "#" for names
    /// that do not start with a letter, nil for empty.
    static func firstLetter(of name: String) -> String? {
        guard let first = name.trimmingCharacters(in: .whitespaces).first
        else { return nil }
        return first.isLetter ? String(first).uppercased() : "#"
    }

    /// Ordered unique first-letters of an alphabetical list.
    static func letters(in names: [String]) -> [String] {
        var seen: [String] = []
        for name in names {
            guard let letter = firstLetter(of: name) else { continue }
            if !seen.contains(letter) { seen.append(letter) }
        }
        return seen
    }

    static func anchorID(for letter: String) -> String {
        "exercise-letter-\(letter)"
    }

    /// Which letter a drag y-position (0...height) selects.
    static func letter(atY y: CGFloat, height: CGFloat, letters: [String]) -> String? {
        guard height > 0, !letters.isEmpty else { return nil }
        let fraction = min(max(y / height, 0), 0.999)
        return letters[Int(fraction * CGFloat(letters.count))]
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .platonFont(PlatonType.caption, weight: .bold)
                        .foregroundStyle(
                            // Patch 571 (#21): the scrubbed
                            // letter wins while dragging;
                            // at rest the current section's
                            // letter stays lit.
                            (scrubLetter ?? currentLetter) == letter
                                ? PlatonColor.accent : PlatonColor.muted
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: PlatonLayout.hitTarget, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard let letter = Self.letter(
                            atY: value.location.y,
                            height: geo.size.height,
                            letters: letters
                        ) else { return }
                        if letter != scrubLetter {
                            scrubLetter = letter
                            PlatonHaptics.selection()
                            onScrub(letter)
                        }
                    }
                    .onEnded { _ in
                        scrubLetter = nil
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Exercise index")
            // Patch 571 (#21): VoiceOver can use the rail
            // — it is an adjustable control (Contacts'
            // index): swipe up/down steps letter to
            // letter, the list jumps, and the letter is
            // announced. Before, it was a drag-only
            // element with a hint VoiceOver cannot act on.
            .accessibilityValue(scrubLetter ?? currentLetter ?? letters.first ?? "")
            .accessibilityHint("Swipe up or down to jump to a letter")
            .accessibilityAdjustableAction { direction in
                let base = scrubLetter ?? currentLetter ?? letters.first
                guard let base,
                      let index = letters.firstIndex(of: base) else { return }
                let target: Int
                switch direction {
                case .increment:
                    target = min(index + 1, letters.count - 1)
                case .decrement:
                    target = max(index - 1, 0)
                @unknown default:
                    return
                }
                let letter = letters[target]
                PlatonHaptics.selection()
                onScrub(letter)
                PlatonFeedback.announce(letter)
            }
        }
        .frame(width: PlatonLayout.hitTarget)
    }
}

/// Patch 531: the long-press preview card — thumbnail,
/// name, muscle · equipment, and Previous/Target when the
/// exercise has been trained. Previous is the best
/// completed working/drop set of the most recent session
/// that trained it (merged ids count as one lift, Patches
/// 510/512/516); Target is that weight for one more rep.
/// Timed holds show the held time and no Target. No
/// history reads honestly as no sessions yet. Compact
/// fixed width so the preview never covers the screen.
private struct ExerciseLongPressPreview: View {
    var entry: ExerciseEntry

    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var profiles: [Profile]
    /// Patch 536: same tip as the browser's (TipKit
    /// identity is the type, so this instance retiring
    /// it retires the anchored one too).
    @State private var exercisePreviewTip = ExercisePreviewTip()

    private var weightUnit: String {
        profiles.first?.unitsWeight == .kilograms ? "kg" : "lbs"
    }

    private var subline: String {
        let muscle = entry.primaryMuscles.first ?? ""
        let label = muscle.contains("recovery/mobility")
            ? "Recovery"
            : (muscle.isEmpty ? muscleDisplayName(entry.group)
               : muscleDisplayName(muscle))
        let equipment = entry.equipment.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first ?? entry.equipment
        return "\(label) · \(equipment)"
    }

    /// Patch 678: Previous from the one history engine —
    /// most recent session on or before today (a future
    /// session is not "previous" yet), duplicate cards
    /// merged, top WORKING set (a drop set never headlines,
    /// Patch 676), and a 0-load set on a loaded exercise is
    /// not a performance (Patch 677). Timed holds keep the
    /// longest hold of that same most recent session.
    private var previousBest: LoggedSet? {
        let entries = exerciseHistoryEntries(
            sessions: sessions, exerciseId: entry.id,
            throughDay: exerciseHistoryCutoffDay(contextDay: Date()))
        guard let previous = exercisePreviousEntry(entries) else {
            return nil
        }
        let sets = previous.logged.sets
        if isTimedHold(entry: entry) {
            return sets
                .filter { $0.isComplete && ($0.seconds ?? 0) > 0 }
                .max(by: { ($0.seconds ?? 0) < ($1.seconds ?? 0) })
        }
        guard let top = mesocycleTopSet(sets.map {
            MesocycleSetPerformance(
                weight: $0.weight, reps: $0.reps,
                type: $0.type, isComplete: $0.isComplete)
        }, requiresLoad: exerciseRequiresLoad(entry)) else {
            return nil
        }
        return sets.first {
            $0.isComplete && $0.type == .working
                && $0.weight == top.weight && $0.reps == top.reps
        }
    }

    /// Patch 678: the ordinary-week target the live card
    /// shows — repeat the top working set, range-aware via
    /// `singleRepTarget` — not previous + 1 forever, which
    /// walked past the top of the range and disagreed with
    /// the live target. Nil with no rep range (timed hold,
    /// cardio, recovery): no Target line, as live.
    private var targetReps: Int? {
        guard let previous = previousBest, previous.reps > 0,
              let range = defaultRepRange(for: entry) else {
            return nil
        }
        return singleRepTarget(
            baselineBestReps: previous.reps, repRange: range,
            repsPct: 1)
    }

    private func weightText(_ weight: Double) -> String {
        weight > 0
            ? "\(displayWeight(weight, isMetric: weightUnit == "kg").cleanNumber) \(weightUnit)"
            : "Bodyweight"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            HStack(spacing: PlatonLayout.gap) {
                ExerciseThumbnailView(exerciseId: entry.id, size: 55)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(entry.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(2)
                    Text(subline)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let previous = previousBest {
                if previous.reps > 0 {
                    previewLine(label: "Previous",
                                value: "\(weightText(previous.weight)) × \(previous.reps)")
                    if let targetReps {
                        previewLine(label: "Target",
                                    value: "\(weightText(previous.weight)) × \(targetReps)")
                    }
                } else if let seconds = previous.seconds, seconds > 0 {
                    previewLine(label: "Previous", value: mmssShort(Int(seconds)))
                }
            } else {
                PlatonEmptyState(message: "No sessions logged yet", compact: true, showsIcon: false)
            }
        }
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 538: preview-card corner clearance (the
        // thumbnail/name sat 12pt from the rounded corner).
        .padding(.top, 16)
        .padding(.bottom, PlatonLayout.margin)
        .frame(width: 280, alignment: .leading)
        .background(PlatonColor.surface)
        // Patch 536: the preview appearing means the
        // long-press was used — retire its tip.
        .onAppear {
            exercisePreviewTip.invalidate(reason: .actionPerformed)
        }
    }

    private func previewLine(label: String, value: String) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            Text(label)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            Text(value)
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .monospacedDigit()
        }
    }
}

struct ExerciseLibraryView: View {
    /// Patch 99: program days the detail's "Add to workout"
    /// flow can target, and the add callback (weekdays +
    /// entry, returning the weekdays actually added). Both
    /// default to empty/nil, which hides the button — only
    /// the tab root supplies them.
    var dayOptions: [LibraryDayOption] = []
    var onAddToDays: (([Int], ExerciseEntry) -> [Int])? = nil

    // Pushed page (Patch 28): no own NavigationStack — the
    // Workout tab pushes this onto its single NavigationStack,
    // and the detail pushes on top of it (no nested sheet).
    // Patch 99.11: the search, the segments, the drill-down
    // lists, and the detail destination all live in the shared
    // `ExerciseBrowserView`; this view is the chrome + the
    // bottom-edge treatment (Patches 97/98: the list runs to
    // the bottom edge — the container safe area is ignored, so
    // no bare band sits below the last row; the keyboard inset
    // is still respected). The chip row is retired — the
    // segments + drill-down buckets replace it. FUNCTIONAL,
    // LEGS and RECOVERY entries reach the Muscle buckets
    // through their primaries (and RECOVERY through Health);
    // nothing is All-only any more. The "Add to day" flow
    // lives in the detail, unchanged. Back chevron is the exit
    // (UM-22: no Done on pushed pages).
    var body: some View {
        VStack(spacing: PlatonLayout.space6) {
            ExerciseBrowserView(
                mode: .browse,
                dayOptions: dayOptions,
                onAddToDays: onAddToDays,
                horizontalPadding: 0,
                showHeader: false,
                pushedPaintsField: true // Patch 570: tab stack
            )
            // Patch 288: no credit footer — the artwork is
            // Michael's own character set.
            Color.clear.frame(height: PlatonLayout.bottomClearance)
        }
        .padding([.top, .leading, .trailing], PlatonLayout.margin)
        .platonSheetTopChrome(title: "Exercise Library")
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// The reference equipment glyphs (`EX_ICONS`, 26px, 24-unit
/// viewBox, stroke-width 1.9, round caps/joins): dumbbell,
/// barbell, cable, machine, bodyweight. Drawn as one `Shape`
/// per glyph, scaled from the 24-unit path data.
private enum ThumbnailGlyph {
    case dumbbell, barbell, cable, bodyweight, machine
}

private struct EquipmentGlyphShape: Shape {
    var kind: ThumbnailGlyph

    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func seg(_ path: inout Path, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            path.move(to: pt(x1, y1))
            path.addLine(to: pt(x2, y2))
        }
        var path = Path()
        switch kind {
        case .dumbbell:
            seg(&path, 6.5, 6.5, 6.5, 17.5)
            seg(&path, 17.5, 6.5, 17.5, 17.5)
            seg(&path, 3.5, 9, 3.5, 15)
            seg(&path, 20.5, 9, 20.5, 15)
            seg(&path, 6.5, 12, 17.5, 12)
        case .barbell:
            seg(&path, 2, 12, 22, 12)
            seg(&path, 5.5, 6.5, 5.5, 17.5)
            seg(&path, 8.5, 8.5, 8.5, 15.5)
            seg(&path, 15.5, 8.5, 15.5, 15.5)
            seg(&path, 18.5, 6.5, 18.5, 17.5)
        case .cable:
            path.addEllipse(in: CGRect(x: 9.4 * s, y: 2.4 * s, width: 5.2 * s, height: 5.2 * s))
            seg(&path, 12, 7.6, 12, 15)
            seg(&path, 8, 20, 16, 20)
            seg(&path, 12, 15, 12, 20)
        case .machine:
            seg(&path, 5, 20, 19, 20)
            seg(&path, 7, 20, 7, 13.5)
            seg(&path, 17, 20, 17, 10)
            seg(&path, 7, 13.5, 17, 13.5)
            seg(&path, 12, 13.5, 12, 17)
            path.addEllipse(in: CGRect(x: 14.5 * s, y: 5 * s, width: 5 * s, height: 5 * s))
        case .bodyweight:
            path.addEllipse(in: CGRect(x: 9.9 * s, y: 2.7 * s, width: 4.2 * s, height: 4.2 * s))
            seg(&path, 12, 7.2, 12, 12.8)
            seg(&path, 6.8, 10, 17.2, 10)
            seg(&path, 12, 12.8, 8.6, 20)
            seg(&path, 12, 12.8, 15.4, 20)
        }
        return path
    }
}

private struct EquipmentGlyphView: View {
    var kind: ThumbnailGlyph

    var body: some View {
        // Patch 288.1: smaller, quieter glyph — the fallback
        // tile is a placeholder, not a feature. Stroke scales
        // with the 20pt render size.
        EquipmentGlyphShape(kind: kind)
            .stroke(PlatonColor.muted.opacity(0.75), style: StrokeStyle(lineWidth: 1.9 * 20 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: 20, height: 20)
    }
}

/// The reference `exIconFor` fallback classification, adapted
/// to the native free-text `equipment` strings (the JSON has
/// no canonical `eq` field). Order: cable first, then the
/// barbell family (barbell, EZ/Trap/hex bars, T-bar, landmine),
/// then dumbbell/kettlebell, then bodyweight (bodyweight,
/// a leading "None", pull-up/parallel bars, TRX/suspension,
/// towel), then resistance bands to the cable glyph, else the
/// machine fallback — the same default the reference uses for
/// every other equipment value. Patch 143 (F-23): EZ-curl/Trap
/// bar, bands, TRX, kettlebell, pull-up bar, and towel strings
/// previously all fell through to the machine glyph; bands
/// take the cable glyph (the closest resistance-line glyph in
/// the five-glyph set — no band glyph exists), TRX/towel/
/// pull-up bar take bodyweight. An approximation, flagged:
/// the strings name combinations ("barbell + pad, else
/// bodyweight") the reference's single canonical value never
/// had to resolve, and plate/ball/rope/sled/cardio-machine
/// strings still take the machine fallback — no glyph exists
/// for them in this set.
private func thumbnailGlyph(forEquipment equipment: String) -> ThumbnailGlyph {
    let eq = equipment.lowercased()
    if eq.contains("cable") { return .cable }
    if eq.contains("barbell") || eq.contains("ez-") || eq.contains("ez bar")
        || eq.contains("trap bar") || eq.contains("trap-bar")
        || eq.contains("hex bar") || eq.contains("hex-bar")
        || eq.contains("t-bar") || eq.contains("landmine") {
        return .barbell
    }
    if eq.contains("dumbbell") || eq.contains("kettlebell") { return .dumbbell }
    if eq.contains("bodyweight") || eq.hasPrefix("none") || eq.contains("pull-up bar")
        || eq.contains("parallel bars") || eq.contains("trx") || eq.contains("suspension")
        || eq.contains("towel") {
        return .bodyweight
    }
    if eq.contains("band") { return .cable }
    return .machine
}

/// Thumbnail from the bundled webp, loaded via a Bundle file URL.
/// Falls back to the equipment-specific 26px reference glyph
/// when there is no thumbnail.
/// Patch 236: exercise thumbnails are 1600x1600 webps shown at
/// 48-64pt. Decoding full-res synchronously on main per row
/// (and again on every re-scroll) was a scroll hitch. Shared
/// cache + ImageIO downsample off-main.
private enum ExerciseImageCache {
    /// Patch 261: ~32 MB decoded-image budget (was unbounded;
    /// NSCache still evicts under memory pressure).
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    /// Synchronous cache peek (Patch 261): lets the thumbnail
    /// assign a cached image directly instead of clearing to
    /// the fallback glyph first and flickering.
    static func cached(fileName: String, maxPixel: Int) -> UIImage? {
        cache.object(forKey: "\(fileName)|\(maxPixel)" as NSString)
    }
    /// Patch 377: in-flight decode coalescing — duplicate
    /// rows / re-scrolls before the cache fills used to launch
    /// duplicate decodes of the same frame.
    private static let inFlightLock = NSLock()
    private static var inFlight: [String: [(UIImage?) -> Void]] = [:]

    static func load(fileName: String, maxPixel: Int, subdirectory: String = "ExerciseThumbnails", completion: @escaping (UIImage?) -> Void) {
        let key = "\(fileName)|\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { completion(hit); return }
        inFlightLock.lock()
        if inFlight[key as String] != nil {
            inFlight[key as String]?.append(completion)
            inFlightLock.unlock()
            return
        }
        inFlight[key as String] = [completion]
        inFlightLock.unlock()
        func finish(_ image: UIImage?) {
            inFlightLock.lock()
            let waiters = inFlight.removeValue(forKey: key as String) ?? []
            inFlightLock.unlock()
            DispatchQueue.main.async { waiters.forEach { $0(image) } }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            guard let url = Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext, subdirectory: subdirectory)
                ?? Bundle.main.url(forResource: base, withExtension: ext.isEmpty ? nil : ext),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                      kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary) else {
                finish(nil)
                return
            }
            let image = UIImage(cgImage: cg)
            // Patch 261: cost = decoded bytes so the 32 MB
            // limit actually bounds the cache.
            cache.setObject(image, forKey: key, cost: cg.width * cg.height * 4)
            finish(image)
        }
    }
}

struct ExerciseThumbnailView: View {
    var exerciseId: String
    /// Rendered size (W-31/W-20): 60 for live cards, library
    /// and picker rows, 64 for the detail header; 48 elsewhere.
    var size: CGFloat = 48
    /// Whether the no-thumbnail fallback tile carries the 1px
    /// line border (`.exthumb` / `.live-thumb`). The `.tm-art`
    /// tile (V-88: 100×108, surface-2, NO border) must pass
    /// `false` — its own tile supplies the surface, and the
    /// fallback stroke would otherwise draw the only visible
    /// border. Defaults to `true`: every other consumer keeps
    /// the bordered fallback exactly as before.
    var showsFallbackBorder: Bool = true
    @State private var image: UIImage?
    @State private var imageIsEquipment = false

    var body: some View {
        Group {
            if let image {
                // Patch 288.2: whole figure, no crop. The
                // 288.1 scaledToFill + 1.12 zoom cut heads
                // and feet (user screenshot Dec 17). Frames
                // are square on a pale blue ground
                // (~#DCF0FA sampled from the bundled jpgs),
                // so scaledToFit over that exact tone shows
                // the full figure with no visible seam and
                // no white margin box.
                ZStack {
                    // Patch 408: equipment art is transparent
                    // and object-filling; give it the neutral
                    // tile and breathing room instead of the
                    // character frames' pale ground edge-to-edge.
                    if imageIsEquipment {
                        PlatonColor.surfaceSecondary
                    } else {
                        Color(red: 0.863, green: 0.941, blue: 0.980)
                    }
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(imageIsEquipment ? size * 0.14 : 0)
                }
            } else {
                // `.exthumb` / `.live-thumb` fallback (W-20/W-31):
                // surface-2 fill, line border (unless the caller
                // opts out for `.tm-art`), and the fixed 26px
                // equipment-specific reference glyph — never
                // the single generic dumbbell. The old amber
                // circle is gone.
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                        .fill(PlatonColor.surfaceSecondary)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                                .stroke(PlatonColor.line.opacity(0.5), lineWidth: showsFallbackBorder ? 1 : 0)
                        )
                    EquipmentGlyphView(kind: thumbnailGlyph(forEquipment: ExerciseLibrary.entry(forId: exerciseId)?.equipment ?? ""))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
        .onAppear { load() }
        // Patch 93.4: reload when the exercise changes. Swapping
        // an exercise mutates `exerciseId` in place at the same
        // card identity, so `onAppear` never re-fired and the
        // old photo stayed under the new name.
        .onChange(of: exerciseId) { _, _ in load() }
    }

    private func load() {
        let requestedId = exerciseId
        // Patch 661: a custom exercise always wears the one
        // uniform character-figure tile (the existing
        // `character-figure-front` asset, same padded
        // neutral-tile treatment as the muscle-card path
        // below) — never an equipment picture matched by
        // name or a per-muscle card, which made customs
        // read as mixed styles among the bundled rows
        // (Dec 29 video). The subline still names muscle ·
        // equipment · Custom. Bundled rows are untouched.
        if let entry = ExerciseLibrary.entry(forId: requestedId),
           entry.isCustomExercise,
           let figure = UIImage(named: "character-figure-front") {
            imageIsEquipment = true
            image = figure
            return
        }
        // Patch 288: supplied character frame wins. Patch 407:
        // no frame = RepDB equipment thumbnail where one fits
        // (Michael's call), else the plain equipment glyph.
        if let artwork = ThumbnailMap.artwork(forExerciseId: requestedId) {
            imageIsEquipment = false
            loadFrame(fileName: artwork.peak, requestedId: requestedId)
            return
        }
        if let entry = ExerciseLibrary.entry(forId: requestedId),
           let equipment = ThumbnailMap.equipmentImageName(name: entry.name, equipment: entry.equipment) {
            imageIsEquipment = true
            loadFrame(fileName: equipment, requestedId: requestedId, subdirectory: "EquipmentThumbnails")
            return
        }
        // Patch 498: no character frame and no distinctive
        // machine picture — show the exercise's primary-muscle
        // card instead of the plain glyph, so every library
        // row carries a designed card (Michael, Dec 23: clean
        // database, all cards). The muscle art reads as muscle
        // art, never as the exercise pose (Patch 409/411
        // lesson); character frames and equipment pictures
        // above still win. Neck/recovery have no muscle card
        // yet: the character figure shows. (Customs never
        // reach here since Patch 661 — uniform figure tile
        // above.)
        if let entry = ExerciseLibrary.entry(forId: requestedId),
           let primary = entry.primaryMuscles.first {
            let assetName = muscleTileAssetName(for: primary)
                ?? "character-figure-front"
            if let muscleImage = UIImage(named: assetName) {
                imageIsEquipment = true
                image = muscleImage
                return
            }
        }
        imageIsEquipment = false
        image = nil
    }

    private func loadFrame(fileName: String, requestedId: String, subdirectory: String = "ExerciseThumbnails") {
        // Patch 261: cache hit assigns directly — clearing to
        // nil first flashed the fallback glyph even when the
        // image was already decoded. A miss still clears, so
        // a swapped exercise never shows the previous image
        // while loading (Patch 93.4).
        if let hit = ExerciseImageCache.cached(fileName: fileName, maxPixel: 256) {
            image = hit
            return
        }
        image = nil
        ExerciseImageCache.load(fileName: fileName, maxPixel: 256, subdirectory: subdirectory) { loaded in
            guard requestedId == exerciseId else { return }
            image = loaded
        }
    }
}

/// `.exphoto` (W-42, L1356–1357): the exercise's own photo,
/// 4/3, r20, 1px line border. The image source is the SAME
/// per-exercise photo `ExerciseThumbnailView` loads
/// (`ThumbnailMap` → bundled jpg); when no photo exists for
/// the exercise the view renders nothing and the block is
/// omitted entirely, exactly as the reference omits
/// `.exphoto` when `ex.img` is absent. Whether the bundled
/// webp is pixel-identical to the reference `ex.img` photo
/// could NOT be verified — flagged in the report. No
/// fallback tile: a photo block with a glyph would invent a
/// photo that does not exist.
private struct ExercisePhotoView: View {
    var exerciseId: String
    /// Patch 288 (D+E): supplied start/peak pair — peak by
    /// default, primary-muscle chip overlaid. Single-frame
    /// holds render with no toggle; exercises with no frame
    /// render no photo block at all.
    /// Patch 290: artwork is read synchronously from the map,
    /// NOT loaded into @State from onAppear. The old body
    /// rendered an empty Group until the image arrived, so
    /// onAppear had no rendered content to fire on and the
    /// load never started — Arnold Press detail showed only
    /// the YouTube card (user screenshot Dec 17) even though
    /// its frames are bundled and its library thumbnail
    /// showed. Now the block renders (pale ground + chips)
    /// whenever artwork exists, and .task loads the frames.
    /// Patch 291: with both frames loaded the photo
    /// auto-animates — Start and Peak crossfade in a loop
    /// (~1.2s per position, user request Dec 17: "flips
    /// between the two so it kind of looks animated"). Tap
    /// pauses / resumes. Reduce Motion disables the loop and
    /// tap toggles the frame manually instead. The loop
    /// stops when the photo scrolls offscreen, the app
    /// leaves the foreground, or the page is left. Library
    /// thumbnails stay static peak (ExerciseThumbnailView
    /// untouched).
    private var artwork: ThumbnailMap.Artwork? {
        ThumbnailMap.artwork(forExerciseId: exerciseId)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var peakImage: UIImage?
    @State private var startImage: UIImage?
    @State private var showingStart = false
    @State private var isPaused = false
    @State private var isOnScreen = true
    /// Set when the bundled peak frame fails to decode, so a
    /// broken file omits the block instead of leaving an
    /// empty pale box.
    @State private var loadFailed = false

    /// Both frames decoded: the pair can animate / toggle.
    private var hasPair: Bool { peakImage != nil && startImage != nil }

    /// Loop identity: any change cancels the running loop
    /// task and starts a fresh one (or none, when a guard
    /// below refuses).
    private struct LoopKey: Hashable {
        var exerciseId: String
        var hasPair: Bool
        var isPaused: Bool
        var isOnScreen: Bool
        var reduceMotion: Bool
        var isActive: Bool
    }
    private var loopKey: LoopKey {
        LoopKey(
            exerciseId: exerciseId,
            hasPair: hasPair,
            isPaused: isPaused,
            isOnScreen: isOnScreen,
            reduceMotion: reduceMotion,
            isActive: scenePhase == .active
        )
    }

    var body: some View {
        Group {
            if let artwork, !loadFailed {
                ZStack(alignment: .bottomLeading) {
                    // Patch 288.2: square frame fitted whole
                    // into the 4/3 block over its own pale
                    // ground — .fill cropped head/feet.
                    // Patch 291: both frames stacked, opacity
                    // crossfades between them.
                    ZStack {
                        Color(red: 0.863, green: 0.941, blue: 0.980)
                        if let peakImage {
                            Image(uiImage: peakImage)
                                .resizable()
                                .scaledToFit()
                                .opacity(showingStart ? 0 : 1)
                        }
                        if let startImage {
                            Image(uiImage: startImage)
                                .resizable()
                                .scaledToFit()
                                .opacity(showingStart ? 1 : 0)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: showingStart)
                    .aspectRatio(4 / 3, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                .stroke(PlatonColor.line.opacity(0.5), lineWidth: 1)
                        )
                    HStack(spacing: PlatonLayout.space6) {
                        // E: primary-muscle chip (Platón UI
                        // over the art, character untouched).
                        Text(muscleDisplayName(artwork.muscle))
                            .platonFont(PlatonType.micro, weight: .semibold)
                            .foregroundStyle(PlatonColor.voltInk)
                            .padding(.horizontal, PlatonLayout.space8)
                            .padding(.vertical, PlatonLayout.space4)
                            .background(PlatonColor.volt, in: Capsule())
                        if artwork.start != nil {
                            // D: Start/Peak state pill; the
                            // whole photo is the tap target.
                            // Patch 291: dark scrim + white
                            // text — the old surfaceSecondary
                            // pill washed out on the pale
                            // photo ground (Dec 17 video).
                            // The pause/play glyph names the
                            // tap action while animating.
                            HStack(spacing: PlatonLayout.space4) {
                                if !reduceMotion {
                                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                        .platonFont(PlatonType.micro, weight: .bold)
                                }
                                Text(showingStart ? "Start" : "Peak")
                                    .platonFont(PlatonType.micro, weight: .semibold)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, PlatonLayout.space8)
                            .padding(.vertical, PlatonLayout.space4)
                            .background(Color.black.opacity(0.55), in: Capsule())
                        }
                    }
                    .padding(PlatonLayout.space10)
                }
                .contentShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                .onTapGesture {
                    guard hasPair else { return }
                    if reduceMotion {
                        // No loop to pause: tap flips the
                        // frame by hand, as before Patch 291.
                        showingStart.toggle()
                    } else {
                        isPaused.toggle()
                    }
                }
                .accessibilityLabel(accessibilityText)
                .modifier(PhotoVisibilityModifier(isOnScreen: $isOnScreen))
            }
        }
        .task(id: exerciseId) { load() }
        .task(id: loopKey) { await runLoop() }
    }

    private var accessibilityText: String {
        guard artwork?.start != nil else { return "Exercise photo" }
        let position = showingStart ? "start" : "peak"
        if reduceMotion {
            return "Exercise photo, \(position) position. Tap to toggle start and peak."
        }
        return isPaused
            ? "Exercise photo, \(position) position, paused. Tap to resume animation."
            : "Exercise photo, \(position) position, animating between start and peak. Tap to pause."
    }

    /// Patch 291: the Start<->Peak loop. Runs only with a
    /// decoded pair, unpaused, on screen, app active, and
    /// Reduce Motion off; every one of those is in the
    /// task id, so changing any of them cancels this task.
    /// ~1.2s per position, crossfade 0.45s.
    private func runLoop() async {
        guard hasPair, !isPaused, isOnScreen, !reduceMotion, scenePhase == .active else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 1_200_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            showingStart.toggle()
        }
    }

    /// Supplied frames (Patch 288); peak first, start second.
    /// No peak frame = no photo block (plain fallback, old
    /// art wiped). A start frame that fails to decode just
    /// leaves a static peak photo.
    private func load() {
        showingStart = false
        isPaused = false
        loadFailed = false
        peakImage = nil
        startImage = nil
        guard let artwork else { return }
        loadFrame(artwork.peak) { loaded in
            if let loaded {
                peakImage = loaded
            } else {
                loadFailed = true
            }
        }
        if let start = artwork.start {
            loadFrame(start) { loaded in
                startImage = loaded
            }
        }
    }

    private func loadFrame(_ fileName: String, done: @escaping (UIImage?) -> Void) {
        if let hit = ExerciseImageCache.cached(fileName: fileName, maxPixel: 1200) {
            done(hit)
            return
        }
        ExerciseImageCache.load(fileName: fileName, maxPixel: 1200) { loaded in
            done(loaded)
        }
    }
}

/// Patch 291: reports whether the exercise photo is inside
/// the scroll viewport, so its Start/Peak loop stops
/// offscreen. `onScrollVisibilityChange` is iOS 18+; on
/// iOS 17 the loop still stops on disappear / background /
/// pause, just not on scroll-away within the page.
private struct PhotoVisibilityModifier: ViewModifier {
    @Binding var isOnScreen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.1) { visible in
                isOnScreen = visible
            }
        } else {
            content
                .onAppear { isOnScreen = true }
                .onDisappear { isOnScreen = false }
        }
    }
}

struct ExerciseDetailView: View {
    var entry: ExerciseEntry
    /// Patch 402: explicit one-level back. This page is
    /// pushed by a boolean `navigationDestination` from a
    /// page that was itself pushed the same way (preview,
    /// library, live workout); `dismiss()` there cleared
    /// the OUTER destination too, landing on the tab root
    /// instead of the page underneath (Dec 21 video:
    /// preview -> Straight-Bar Pushdown -> back -> schedule).
    /// Callers pass a closure clearing only their own
    /// detail binding, so back pops exactly one level.
    /// Nil keeps the chrome's `dismiss()` default.
    var onBack: (() -> Void)? = nil
    /// Patch 99: "Add to workout" destinations, supplied only
    /// by the standalone Library; the callback adds to every
    /// picked weekday and returns the ones it landed on.
    /// Empty/nil everywhere else, so the preview/live/picker
    /// details show no button.
    var dayOptions: [LibraryDayOption] = []
    var onAddToDays: (([Int], ExerciseEntry) -> [Int])? = nil
    /// Patch 570 (#15): field in a tab/live stack (the
    /// default, every pre-570 host), sheetBg when pushed
    /// inside a picker/swap sheet's stack. The edit-custom
    /// page pushed from here inherits it.
    var paintsField: Bool = true

    @State private var showDayChooser = false
    /// Weekdays the exercise landed on (Patch 99.4; nil until
    /// the first add): the button confirms in place instead of
    /// popping twice. Empty means every picked day already
    /// listed the exercise.
    @State private var addedWeekdays: [Int]?
    /// Patch 295: custom-exercise edit/delete. `editedEntry`
    /// carries the saved edit so this page re-renders with
    /// the new values without leaving.
    @State private var editedEntry: ExerciseEntry?
    @State private var showEditCustom = false
    @State private var showDeleteCustomConfirm = false

    private var displayEntry: ExerciseEntry { editedEntry ?? entry }

    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var profiles: [Profile]

    /// History weight unit (W-45): the reference `wUnit()` —
    /// "kg"/"lbs" from the weight-unit setting. Values are
    /// stored as entered (no conversion, as the reference
    /// `fmtW` converts only for display from a stored unit;
    /// natively the stored value IS the entered value).
    private var historyWeightUnit: String {
        profiles.first?.unitsWeight == .kilograms ? "kg" : "lbs"
    }

    @State private var showHistory = false
    @State private var notesHistoryExercise: LoggedExercise?
    @Environment(\.dismiss) private var dismiss

    /// Patch 261: history + records computed ONCE per body
    /// pass (and only when the History tab is showing — the
    /// Form Guide no longer scans every session either).
    /// Before, historyItems/countingSets/best* were computed
    /// properties: the body read them ~8 times and histRows
    /// re-derived the best set (full history scan) for EVERY
    /// set row of every history card.
    private struct HistorySnapshot {
        var items: [(date: Date, workoutName: String, logged: LoggedExercise, sessionId: PersistentIdentifier, mesocycleWeekLabel: String?)] = []
        var countingEmpty = true
        var bestWeight: (weight: Double, reps: Int, date: Date)?
        var bestVolume: (volume: Double, weight: Double, reps: Int, date: Date)?
        var bestHold: (seconds: Double, date: Date)?
        var totalHoldSeconds: Double = 0
        /// Patch 521: session -> the set carrying that
        /// session's one PR trophy for this lift, from the
        /// one both-count engine. A PR beaten later keeps
        /// its trophy on its own day.
        var trophySetIdBySession: [PersistentIdentifier: UUID] = [:]
    }

    private var historySnapshot: HistorySnapshot {
        var snap = HistorySnapshot()
        // Patch 521: merged history is one lift here too
        // (Patches 510/512/516) — sessions logged under a
        // merged duplicate id show under the canonical
        // exercise and count toward its records.
        let canonicalId = ExerciseLibrary.canonicalExerciseId(displayEntry.id)
        // Patch 678: the one history engine — future
        // sessions are not history yet, duplicate cards in
        // a session are one entry (one card, one trophy),
        // newest first for display.
        snap.items = exerciseHistoryEntries(
            sessions: sessions, exerciseId: displayEntry.id,
            throughDay: exerciseHistoryCutoffDay(contextDay: Date())
        ).reversed().map {
            (date: $0.date, workoutName: $0.workoutName,
             logged: $0.logged, sessionId: $0.sessionId,
             // Patch 723: stamped label wins; unstamped
             // history derives within the bounded window
             // (current cycle + the one before it).
             mesocycleWeekLabel: $0.mesocycleWeekLabel
                ?? profiles.first?.mesocycleWeekLabel(
                    on: $0.date, allowPreviousCycle: true))
        }
        // Counting sets for records: completed working/drop
        // sets only. Warmup and light/deload sets stay in
        // history but never set records (W-24). Patch 521:
        // weight/reps records also require reps > 0 and
        // weight >= 0, so a completed 100x0 is never the
        // heaviest lift.
        let counting: [(date: Date, set: LoggedSet)] = snap.items.flatMap { item in
            item.logged.sets
                .filter { $0.isComplete && ($0.type == .working || $0.type == .drop) }
                .map { (date: item.date, set: $0) }
        }
        let eligible = counting.filter {
            prCountingSet(
                $0.set, requiresLoad: prRequiresLoad(canonicalId: canonicalId))
        }
        snap.bestHold = counting
            .compactMap { item in
                item.set.seconds.flatMap { $0 > 0 ? (seconds: $0, date: item.date) : nil }
            }
            .max(by: { $0.seconds < $1.seconds })
        snap.countingEmpty = eligible.isEmpty && snap.bestHold == nil
        // Heaviest completed counting set (weight, then reps).
        snap.bestWeight = eligible
            .map { (weight: $0.set.weight, reps: $0.set.reps, date: $0.date) }
            .max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) })
        // Highest-volume completed counting set.
        snap.bestVolume = eligible
            .map { (volume: $0.set.weight * Double($0.set.reps), weight: $0.set.weight, reps: $0.set.reps, date: $0.date) }
            .max(by: { ($0.volume, $0.weight, $0.reps) < ($1.volume, $1.weight, $1.reps) })
        snap.totalHoldSeconds = counting.compactMap(\.set.seconds).reduce(0, +)
        snap.trophySetIdBySession = prHistory(sessions: sessions)
            .trophySetIdBySession
            .compactMapValues { $0[canonicalId] }
        return snap
    }

    /// Patch 206 (F177): timed holds render duration, never
    /// "0 lb × 0".
    private var isHold: Bool { isTimedHold(entry: entry) }


    // Pushed page (Patch 28): no own NavigationStack — the
    // library pushes this onto the tab's single NavigationStack.
    // Back chevron is the exit (UM-22: no Done on pushed pages).
    // Form tab order (Patch 448, videos removed): photo,
    // "Muscle groups" + tiles, "Exercise Instructions" +
    // steps, facts list. The 64pt-thumbnail
    // header block and the invented "Suggested rep range" row
    // are removed. The segment control sits at the top of both
    // tabs (the reference sheet title carries the exercise
    // name, rendered here by the pushed-page chrome).
    var body: some View {
        // Patch 261: history snapshot once, History tab only.
        let history = showHistory ? historySnapshot : HistorySnapshot()
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 206 (F168): shared segment control.
                    // The 8pt top padding + the parent stack's
                    // gap = the 20pt margin-top.
                    PlatonSegmentControl(
                        options: [false, true],
                        selection: $showHistory,
                        icon: { $0 ? "clock.arrow.circlepath" : "book" }
                    ) { $0 ? "History" : "Form guide" }
                        .frame(maxWidth: .infinity)
                        .padding(.top, PlatonLayout.space8)

                    if showHistory {
                        if history.items.isEmpty {
                            // Empty History (W-43): ONLY the
                            // "Exercise history" heading + the
                            // `.hist-empty` copy — both headings
                            // appear only when sessions exist.
                            sectionHeading("Exercise history")
                            // Patch 535: proper empty state for
                            // the empty History tab.
                            PlatonEmptyState(
                                icon: "clock.arrow.circlepath",
                                title: "No sessions logged yet",
                                message: "Your history and personal records will appear here once you've trained this exercise."
                            )
                        } else {
                            // `.wo-sec` headings (W-43): "Personal
                            // Records" above the PR cards (or the
                            // no-counting-sets note), "Exercise
                            // History" above the session cards.
                            sectionHeading("Personal records")
                            if isHold {
                                // Patch 206 (F177): duration records.
                                if let best = history.bestHold {
                                    prCard(kind: "TIME", value: mmssShort(Int(best.seconds)), small: "", label: "Longest hold", date: best.date)
                                    prCard(kind: "TOTAL TIME", value: mmssShort(Int(history.totalHoldSeconds)), small: "", label: "Total hold time", date: best.date)
                                }
                            } else {
                                if let best = history.bestWeight {
                                    prCard(kind: "WEIGHT", value: "\(displayWeight(best.weight, isMetric: historyWeightUnit == "kg").cleanNumber) \(historyWeightUnit)", small: "× \(best.reps) reps", label: "Heaviest lift", date: best.date)
                                }
                                if let best = history.bestVolume {
                                    prCard(kind: "VOLUME", value: "\(displayWeight(best.volume, isMetric: historyWeightUnit == "kg").cleanNumber) \(historyWeightUnit)", small: "(\(displayWeight(best.weight, isMetric: historyWeightUnit == "kg").cleanNumber) \(historyWeightUnit) × \(best.reps) reps)", label: "Total lifted", date: best.date)
                                }
                            }
                            if history.countingEmpty {
                                // `.hist-empty` (W-24): the quoted
                                // copy for a history with no
                                // counting sets. The session cards
                                // below still render.
                                PlatonEmptyState(message: "No working sets logged yet — warmup and light / deload sets stay in your history below, but they don't set records.", compact: true, showsIcon: false)
                            }
                            sectionHeading("Exercise history")
                            ForEach(history.items.indices, id: \.self) { index in
                                histCard(item: history.items[index], trophySetId: history.trophySetIdBySession[history.items[index].sessionId], bestHold: history.bestHold)
                            }
                        }
                    } else {
                        // Patch 448: videos removed entirely
                        // (user Dec 22: "lets remove all videos
                        // actually. because they are all over
                        // the place"). Form guide is now the
                        // start/peak photo, Muscle groups,
                        // Instructions, facts — no video card,
                        // no "No verified video yet" card, no
                        // YouTube link on any exercise.
                        // `h3.wo-sec` "Muscle groups" + the native
                        // muscle tiles (decided override — the
                        // `.mg-tile` vs `TargetMusclesView` layout
                        // difference is NOT re-litigated). The
                        // tiles' own "Target muscles" heading is
                        // suppressed so the heading does not
                        // duplicate.
                        ExercisePhotoView(exerciseId: displayEntry.id)
                        sectionHeading("Muscle groups")
                        TargetMusclesView(entry: displayEntry, showsHeading: false)
                        // `h3.wo-sec` "Exercise instructions" +
                        // `.steps`.
                        sectionHeading("Exercise instructions")
                        if displayEntry.instructions.isEmpty {
                            PlatonEmptyState(message: "No written instructions listed for this exercise.", compact: true, showsIcon: false)
                        } else {
                            // `.steps` (W-25): gap 14, 13px vertical
                            // padding, dividers; link-coloured
                            // 16/700 tabular zero-padded numerals;
                            // step text 16 with 1.55 line-height
                            // (lineSpacing 3 is the approximation —
                            // flagged in the fix log).
                            VStack(spacing: 0) {
                                ForEach(Array(displayEntry.instructions.enumerated()), id: \.offset) { index, step in
                                    HStack(alignment: .top, spacing: PlatonLayout.space11) {
                                        Text(String(format: "%02d", index + 1))
                                            .platonFont(PlatonType.body, weight: .bold)
                                            .monospacedDigit()
                                            .foregroundStyle(PlatonColor.accent)
                                        Text(step)
                                            .platonFont(PlatonType.body)
                                            .lineSpacing(3)
                                    }
                                    .padding(.vertical, PlatonLayout.space11)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    if index < displayEntry.instructions.count - 1 {
                                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                                    }
                                }
                            }
                        }
                        // `.facts` (L924–929): rows flex
                        // space-between, padding 12/0, border-top
                        // hairline except the first row; key muted
                        // 500, value 600 tabular, right; margin-top
                        // 18 (the 12pt stack spacing + 6pt here).
                        // The "Muscle group" value renders the
                        // native raw group code — the display-name
                        // gap is the W-46 flag.
                        VStack(spacing: 0) {
                            factRow(label: "Equipment", value: displayEntry.equipment)
                            Rectangle().fill(PlatonColor.line).frame(height: 1)
                            factRow(label: "Muscle group", value: muscleDisplayName(displayEntry.group))
                            // Patch 406: Free Exercise DB facts,
                            // only where a confident match exists.
                            if let level = displayEntry.level {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                factRow(label: "Level", value: level.capitalized)
                            }
                            if let mechanic = displayEntry.mechanic {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                factRow(label: "Mechanic", value: mechanic.capitalized)
                            }
                            if let force = displayEntry.force {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                factRow(label: "Force", value: force.capitalized)
                            }
                            if let category = displayEntry.category {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                factRow(label: "Category", value: category.capitalized)
                            }
                            // Patch 283 (QA W13): a custom
                            // exercise names itself and its
                            // logging type in the facts.
                            if displayEntry.isCustomExercise {
                                Rectangle().fill(PlatonColor.line).frame(height: 1)
                                factRow(label: "Source", value: "Custom exercise")
                                if let customType = displayEntry.customType {
                                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                                    factRow(label: "Type", value: customType.label)
                                }
                                // Patch 312: the user's standard.
                                if let standard = displayEntry.standardRepRange {
                                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                                    factRow(label: "Standard", value: "\(standard.lowerBound)–\(standard.upperBound) reps")
                                }
                            }
                        }
                        .padding(.top, PlatonLayout.space6)
                    }
                    // Patch 295: custom exercises can be
                    // edited and deleted (create-only before —
                    // a typo was permanent).
                    if displayEntry.isCustomExercise {
                        Button("Edit custom exercise") { showEditCustom = true }
                            .platonSecondary()
                            .padding(.top, PlatonLayout.space6)
                        Button("Delete custom exercise", role: .destructive) {
                            showDeleteCustomConfirm = true
                        }
                        .platonDanger() // Patch 663.1: Button-only style before .tint (some View)
                        .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                    }
                    // Patch 99: add from the Library — only the
                    // standalone Library supplies destinations.
                    // Patch 100: adding here just shows the
                    // exercise as a plain row (see
                    // `addLibraryExercise`); no edit-sets card
                    // opens, and Back returns to the list.
                    // The button confirms in place with the day
                    // name or count; Back returns to the Library list.
                    if onAddToDays != nil, !dayOptions.isEmpty {
                        Button {
                            showDayChooser = true
                        } label: {
                            Text(addConfirmationText)
                                .frame(maxWidth: .infinity)
                        }
                        .platonPrimary()
                        .padding(.top, PlatonLayout.space6)
                    }
                }
                .padding(PlatonLayout.margin)
                // Patch 291: extra top clearance so the
                // segment control sits clear of the header
                // fade below at rest.
                .padding(.top, PlatonLayout.space11)
        }
        // Patch 291 (Dec 17 video): scrolled content hard-
        // clipped against the transparent title row — rows
        // half-cut under the back circle / title. A short
        // opaque-to-clear fade at the scroll viewport's top
        // lets content slide under the header and dissolve
        // instead. Detail-scoped; the shared chrome bar is
        // untouched (no grey box, Patch 100.6).
        .overlay(alignment: .top) {
            // Patch 443: fade from the window-anchored field
            // itself, not solid `bg` (the gradient's mid stop),
            // which banded against the field top (Patch 414
            // class). Mask dissolves the same slice content
            // scrolls under.
            PlatonField()
                .frame(height: 28)
                .mask(
                    LinearGradient(
                        colors: [.black, .black.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .allowsHitTesting(false)
        }
        .platonSheetTopChrome(title: displayEntry.name, onBack: onBack, paintsField: paintsField) { EmptyView() } // Patch 402
        .navigationDestination(isPresented: notesHistoryBinding) {
            if let exercise = notesHistoryExercise {
                // Patch 402: back returns here, not past it.
                NotesHistoryView(exercise: exercise, sessions: sessions,
                                 onBack: { notesHistoryExercise = nil })
            }
        }
        .navigationDestination(isPresented: $showDayChooser) {
            LibraryDayChooserView(days: dayOptions, onBack: { showDayChooser = false }) { weekdays in
                addedWeekdays = onAddToDays?(weekdays, displayEntry)
                showDayChooser = false
            }
        }
        // Patch 295: edit page + delete confirmation.
        // Patch 570 (#15): pushed in the host stack.
        .navigationDestination(isPresented: $showEditCustom) {
            CreateCustomExerciseView(
                editingEntry: displayEntry,
                pushedPaintsField: paintsField,
                onExit: { showEditCustom = false }
            ) { updated in
                editedEntry = updated
            }
        }
        .overlay {
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: $showDeleteCustomConfirm,
                    title: "Delete this custom exercise?",
                    message: "\(displayEntry.name) will be removed from your library. Workouts you already recorded keep it by name; programs or days still listing it will show it as unavailable until you remove or swap it there. This cannot be undone.",
                    confirmLabel: "Delete exercise",
                    destructive: true,
                    onConfirm: {
                        if ExerciseLibrary.deleteCustomExercise(id: displayEntry.id) {
                            // Patch 402: one level back, like
                            // the back circle (see `onBack`).
                            if let onBack { onBack() } else { dismiss() }
                        }
                    },
                    clear: { showDeleteCustomConfirm = false })
        }
    }

    /// Patch 206 (F147): typed destination binding.
    private var notesHistoryBinding: Binding<Bool> {
        Binding(
            get: { notesHistoryExercise != nil },
            set: { if !$0 { notesHistoryExercise = nil } }
        )
    }

    /// In-place add confirmation (Patch 99.4): the day name for
    /// a single-day add, a count for several, and the
    /// already-there wording when every picked day already
    /// listed the exercise.
    private var addConfirmationText: String {
        guard let addedWeekdays else { return "Add to workout" }
        if addedWeekdays.isEmpty { return "Already in those workouts" }
        if addedWeekdays.count == 1 {
            return "Added to \(Calendar.current.weekdaySymbols[addedWeekdays[0] - 1]) — add to more days"
        }
        return "Added to \(addedWeekdays.count) workout\(addedWeekdays.count == 1 ? "" : "s") — add to more days"
    }

    /// `h3.wo-sec` (L1081): 18/700, −0.015em, margin 26/0/14 —
    /// composed as the 12pt stack spacing + 14pt top padding,
    /// and 14pt bottom margin via 2pt bottom padding + the
    /// 12pt stack spacing.
    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .platonFont(PlatonType.title3, weight: .bold)
            .tracking(PlatonType.trackingSection)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, PlatonLayout.space11)
            .padding(.bottom, PlatonLayout.space2)
    }

    /// One `.facts` row (L924–929): key muted 500, value 600
    /// tabular, right-aligned; 12px vertical padding.
    private func factRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .platonFont(PlatonType.body)
                .foregroundStyle(PlatonColor.muted)
            Spacer()
            Text(value)
                .platonFont(PlatonType.body, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(PlatonColor.text)
        }
        .padding(.vertical, PlatonLayout.gap)
    }

    /// `.pr-card` (W-24): 1.5px amber-65% border, r24, padding
    /// 16, surface fill; `.pk` amber 12/800 0.09em, `.pv`
    /// 20/700 tabular, `.pl` 600/14 + `.pd` muted 14/500.
    /// The trophy size (26) is unquoted — flagged.
    private func prCard(kind: String, value: String, small: String, label: String, date: Date) -> some View {
        HStack(spacing: PlatonLayout.space11) {
            Image(systemName: "trophy.fill")
                .platonFont(PlatonType.title)
                .foregroundStyle(PlatonColor.amber)
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text(kind)
                    .platonFont(PlatonType.footnote, weight: .bold)
                    .tracking(PlatonType.trackingEyebrow)
                    .foregroundStyle(PlatonColor.amber)
                HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                    Text(value)
                        .platonFont(PlatonType.title2, weight: .bold)
                        .monospacedDigit()
                    Text(small)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: PlatonLayout.space2) {
                Text(label)
                    .platonFont(PlatonType.sub, weight: .semibold)
                Text(date, style: .date)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous).stroke(PlatonColor.amber.opacity(0.65), lineWidth: 1.5))
    }

    private func histRows(
        for logged: LoggedExercise,
        date: Date,
        trophySetId: UUID?,
        bestHold: (seconds: Double, date: Date)?
    ) -> [HistRowData] {
        var workingNumber = 0
        // Patch 394: one PR trophy per exercise per session
        // here too. Patch 521: it is the trophy set the
        // both-count engine picked for that session (the
        // heaviest PR set), so an old PR keeps its trophy
        // after a later session beats it, and a reps PR
        // (100x6 after 100x5) trophies like a weight PR.
        var prAwarded = false
        return logged.sets.filter(\.isComplete).map { set in
            let badge: String
            let typeLabel: String?
            let isMuted: Bool
            switch set.type {
            case .working:
                workingNumber += 1
                badge = "\(workingNumber)"
                typeLabel = nil
                isMuted = false
            case .warmup:
                badge = "W"; typeLabel = "WARMUP"; isMuted = true
            case .drop:
                badge = "D"; typeLabel = "DROP"; isMuted = false
            case .deload:
                badge = "L"; typeLabel = "LIGHT / DELOAD"; isMuted = true
            }
            // Patch 521: a drop set that earned the PR
            // carries the trophy beside its D badge, the
            // same set the live workout trophied — the old
            // working-only rule could leave a session with
            // a PR count but no trophy anywhere. Timed
            // holds keep the longest-hold trophy, working
            // rows only, as before.
            let isPR = !prAwarded
                && (isHold
                    ? (set.type == .working
                        && (bestHold.map { set.seconds == $0.seconds && Calendar.current.isDate($0.date, inSameDayAs: date) } ?? false))
                    : set.id == trophySetId)
            if isPR { prAwarded = true }
            return HistRowData(set: set, badge: badge, typeLabel: typeLabel, isMuted: isMuted, isPR: isPR)
        }
    }

    /// `.hist-card` (W-24): line border, r24, padding 16,
    /// surface fill; `.hd` faint 14/500, `.hw` 600/16,
    /// `.hist-note` button, `.hist-table` with dividers,
    /// tabular 16pt rows, 26×26 badges, effort dots. The
    /// peak-session 1RM line is skipped: sessions carry no
    /// peak marker in native data (flagged). A session with
    /// no completed sets keeps the honest empty line.
    private func histCard(
        item: (date: Date, workoutName: String, logged: LoggedExercise, sessionId: PersistentIdentifier, mesocycleWeekLabel: String?),
        trophySetId: UUID?,
        bestHold: (seconds: Double, date: Date)?
    ) -> some View {
        let rows = histRows(for: item.logged, date: item.date, trophySetId: trophySetId, bestHold: bestHold)
        let completed = item.logged.sets.filter(\.isComplete)
        return VStack(alignment: .leading, spacing: 0) {
            // Patch 723 (mockup B): plain muted mesocycle
            // week label, top right of the card.
            HStack(alignment: .firstTextBaseline) {
                Text(item.date, style: .date)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                Spacer()
                if let mesocycleWeekLabel = item.mesocycleWeekLabel {
                    Text(mesocycleWeekLabel)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            Text(item.workoutName)
                .platonFont(PlatonType.body, weight: .semibold)
                .padding(.top, PlatonLayout.space2)
            if let note = item.logged.note {
                Rectangle().fill(PlatonColor.line).frame(height: 1).padding(.top, PlatonLayout.space11)
                Button {
                    notesHistoryExercise = LoggedExercise(exerciseId: displayEntry.id, exerciseName: displayEntry.name, sets: [])
                } label: {
                    HStack(spacing: PlatonLayout.gapRow) {
                        Image(systemName: "pencil")
                            .platonFont(PlatonType.body)
                        Text(note)
                            .italic()
                            .lineLimit(2)
                        Spacer()
                        Text("HISTORY")
                            .platonFont(PlatonType.footnote, weight: .bold)
                            .tracking(PlatonType.trackingEyebrow)
                            .foregroundStyle(PlatonColor.accent)
                    }
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space11)
                }
                .buttonStyle(PlatonPressOpacityStyle())
            }
            if completed.isEmpty {
                PlatonEmptyState(message: "No completed sets recorded.", compact: true, showsIcon: false)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Text("SET").frame(maxWidth: .infinity, alignment: .leading)
                        Text(isHold ? "TIME" : "WEIGHT & REPS").frame(maxWidth: .infinity, alignment: .center)
                        Text(isHold ? "" : "EFFORT").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .platonFont(PlatonType.footnote, weight: .bold)
                    .tracking(PlatonType.trackingEyebrow)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.vertical, PlatonLayout.space6)
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        let row = rows[rowIndex]
                        // `td` border-top on EVERY row: the
                        // divider sits above the first data row
                        // too.
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                        HStack {
                            // `.setn` (600, gap 9): working rows
                            // are a BARE number (+ the amber PR
                            // trophy inside the same row); only
                            // warm/drop/deload get the 26×26
                            // `.setn-badge` box, with the
                            // `.setn-type` label BELOW it
                            // (block, margin-top 3).
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: PlatonLayout.space9) {
                                    if row.set.type == .working {
                                        Text(row.badge)
                                            .platonFont(PlatonType.body, weight: .semibold)
                                            .monospacedDigit()
                                            .foregroundStyle(PlatonColor.text)
                                    } else {
                                        Text(row.badge)
                                            .platonFont(PlatonType.footnote, weight: .bold)
                                            .foregroundStyle(row.badgeColor)
                                            .frame(width: 26, height: 26)
                                            .background(row.badgeColor.opacity(0.18))
                                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                                    }
                                    if row.isPR {
                                        Image(systemName: "trophy.fill")
                                            .platonFont(PlatonLayout.glyphChevron, maxScale: 1.3)
                                            .foregroundStyle(PlatonColor.amber)
                                    }
                                }
                                if let typeLabel = row.typeLabel {
                                    Text(typeLabel)
                                        .platonFont(PlatonType.micro, weight: .bold)
                                        .tracking(PlatonType.trackingCaption)
                                        .foregroundStyle(PlatonColor.muted)
                                        .padding(.top, PlatonLayout.space3)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(isHold ? (row.set.seconds.map { mmssShort(Int($0)) } ?? "—") : "\(displayWeight(row.set.weight, isMetric: historyWeightUnit == "kg").cleanNumber) \(historyWeightUnit) × \(row.set.reps)")
                                .platonFont(PlatonType.body, weight: .medium)
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .center)
                            HStack {
                                Spacer()
                                // Patch 736: dot, or the effort
                                // initial under Differentiate
                                // Without Color.
                                if isHold {
                                    Circle()
                                        .fill(Color.clear)
                                        .frame(width: 11, height: 11)
                                } else {
                                    EffortHistoryMark(
                                        effort: row.set.effort)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .padding(.vertical, PlatonLayout.space11)
                        .opacity(row.isMuted ? 0.62 : 1)
                    }
                }
                .padding(.top, PlatonLayout.space12)
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous).stroke(PlatonColor.line, lineWidth: 1))
    }
}

// MARK: - Workout-local parity styles (Patch 59, W-01..W-17)
//
// DISTINCT local styles for Workout surfaces with their own
// reference values (`.wk-card`, `.wk-action-btn`, `.wk-opt`,
// `.meso-strip`, `.meso-suggest`). They do NOT compose
// `PlatonButtonStyle` / `PlatonCard`, so the Phase 1 shared
// fixes can never double-apply onto them. Shared components
// are consumed only where the reference pattern is shared
// (search field, pop dialog) — see the fix log.

/// One expanded-day action button (W-08): 26pt SOLID link
/// circle icon (`.wk-action-ic`, `var(--link)` — not the
/// link-bg gradient), left-aligned label, 15pt trailing
/// chevron at 0.75 opacity. Icon glyphs are the SF
/// equivalents of the reference SVGs (plus / play / check,
/// device-only shapes).
private struct WkActionButton: View {
    var label: String
    var systemImage: String
    var imageSize: CGFloat = 13
    /// Patch 206 (F166/F235): primary for Add/Open/Preview
    /// workout, secondary for Add activity.
    var isPrimary: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PlatonLayout.space10) {
                Image(systemName: systemImage)
                    .platonFont(imageSize, weight: .bold)
                Text(label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .opacity(0.75)
            }
        }
        .buttonStyle(PlatonButtonStyle(isPrimary: isPrimary))
    }
}

/// One `.wk-opt` menu row (W-07): full width, surface bg,
/// transparent border (invisible by definition — no stroke
/// drawn), radius 18, padding 14/16, min-height 56, title
/// 16/700 + description 14/500 muted, muted icon, danger
/// title on the destructive row. Icon sizes follow the
/// reference 21px `.ric` (SF equivalents, device-only).
private struct WkOptRow: View {
    var title: String
    var description: String
    /// Trailing icon. Nil = no icon: the reference reorder/swap
    /// panel rows carry no `.ric` icon (W-08/W-09), while the
    /// menu rows do.
    var icon: String? = nil
    var isDanger: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(title)
                        .platonFont(PlatonType.body, weight: .bold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(isDanger ? PlatonColor.danger : PlatonColor.text)
                    Text(description)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineSpacing(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let icon {
                    Image(systemName: icon)
                        .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            .padding(.vertical, PlatonLayout.cardPadV)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }
}

/// `.meso-strip` container (W-13/W-40): link-soft fill, line
/// border, radius 21, padding 17/17. Content owns the
/// column gap (2) and the 18/700 title + 16/500 guidance
/// type, per the reference rule. Patch 178.2 (H3): radius
/// 16 → 21 and padding 13/15 → 17/17, screenshot estimates
/// (vetoed); `MesoStrip` has exactly one call site (the live
/// mesocycle guidance), so no other surface moves.
/// Radius/padding are screenshot estimates (veto-flagged).
private struct MesoStrip<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.vertical, PlatonLayout.cardPadV)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PlatonColor.linkSoft)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
    }
}

// MARK: - Live-workout local styles (Patch 59, W-31–W-38)

/// Effort colour for a rating, defaulting to Max when unrated
/// (the reference default for effort dots and circles).
private func effortColor(_ effort: Effort?) -> Color {
    switch effort {
    case .easy: return PlatonColor.effortEasy
    case .ideal: return PlatonColor.effortIdeal
    case .max, nil: return PlatonColor.effortMax
    }
}

/// Patch 736 (HIG P1, color-only second cue): the effort
/// level's initial — E / I / M, unrated reading Max like
/// `effortColor`. Shown only when Differentiate Without
/// Color is on, where hue alone cannot carry the level;
/// the palette and the default look are unchanged.
/// (Macros already carry P/C/F letters, set types W/D/L
/// badges, the effort picker full labels — verified, no
/// churn there.)
private func effortCueLetter(_ effort: Effort?) -> String {
    switch effort {
    case .easy: return "E"
    case .ideal: return "I"
    case .max, nil: return "M"
    }
}

/// Patch 736: the done-set tick's mark. Check normally
/// (done); under Differentiate Without Color the effort
/// initial replaces it, so Easy/Ideal/Max read without
/// hue. Named child view reading the environment
/// itself — no call-site plumbing.
private struct EffortTickMark: View {
    let effort: Effort?
    @Environment(\.accessibilityDifferentiateWithoutColor)
    private var differentiateWithoutColor

    var body: some View {
        if differentiateWithoutColor {
            Text(effortCueLetter(effort))
                .platonFont(PlatonType.body, weight: .bold)
                .foregroundStyle(PlatonColor.effortInk)
        } else {
            Image(systemName: "checkmark")
                .platonFont(PlatonType.body, weight: .bold)
                .foregroundStyle(PlatonColor.effortInk)
                .platonScaleTransition() // Patch 565: fade only under Reduce Motion
        }
    }
}

/// Patch 736: the history row's effort dot. Dot normally;
/// under Differentiate Without Color an initial in the
/// effort ink on its soft fill, same trailing slot.
private struct EffortHistoryMark: View {
    let effort: Effort?
    @Environment(\.accessibilityDifferentiateWithoutColor)
    private var differentiateWithoutColor

    var body: some View {
        if differentiateWithoutColor {
            Text(effortCueLetter(effort))
                .platonFont(PlatonType.footnote, weight: .bold)
                .foregroundStyle(effortColor(effort))
                .frame(width: 18, height: 18)
                .background(effortColor(effort).opacity(0.18))
                .clipShape(Circle())
        } else {
            Circle()
                .fill(effortColor(effort))
                .frame(width: 11, height: 11)
        }
    }
}

private enum SugArrowDirection { case up, down }
private enum SetFieldKind { case weight, reps }

private struct LiveBadgeSpec: Identifiable {
    let id = UUID()
    var text: String
    var style: LiveBadgeStyle
    var systemImage: String? = nil
}

private enum LiveBadgeStyle { case range, deload, peak, done, pr }

/// The reference plain check path (`checkSvg`): M4.5 12.5 →
/// L10 18 → L19.5 6.5 in 24-unit space, stroke-width 3, round
/// caps/joins. A plain check — NO circle. Used by the DONE
/// badge (11px) and the rest-done banner icon (17px).
private struct PlainCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 4.5 * s, y: 12.5 * s))
        path.addLine(to: CGPoint(x: 10 * s, y: 18 * s))
        path.addLine(to: CGPoint(x: 19.5 * s, y: 6.5 * s))
        return path
    }
}

/// The reference `.live-badges` row wraps (`flex-wrap`, gap 7).
/// A small `Layout` keeps the wrap behaviour without a custom
/// measuring pass per badge.
private struct BadgeFlow: Layout {
    var spacing: CGFloat = 7
    var rowSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var width: CGFloat = 0
        var height: CGFloat = 0
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var isFirstInRow = true
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !isFirstInRow, rowWidth + spacing + size.width > maxWidth {
                width = max(width, rowWidth)
                height += rowHeight + rowSpacing
                rowWidth = 0
                rowHeight = 0
                isFirstInRow = true
            }
            if !isFirstInRow { rowWidth += spacing }
            rowWidth += size.width
            rowHeight = max(rowHeight, size.height)
            isFirstInRow = false
        }
        width = max(width, rowWidth)
        height += rowHeight
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        var isFirstInRow = true
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !isFirstInRow, x + spacing + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
                isFirstInRow = true
            }
            if !isFirstInRow { x += spacing }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width
            rowHeight = max(rowHeight, size.height)
            isFirstInRow = false
        }
    }
}

private enum LiveFootState { case normal, running }

/// `.eff-opt` rows (W-36; Patch 177 proportions from the
/// reference shot): 80pt min-height, r18, 13/15 padding,
/// 1.5px tint border, 56×56 ringed dot (44pt disc + tint
/// ring), 35% tint fill; `.sel` adds the inset 1.5px
/// text-coloured ring (rendered as a stroke border) — no
/// trailing checkmark; selection reads from the border.
/// Patch 178.2 (E3): the comment used to claim "r14" while
/// the code applied `radiusS` (18) — the comment now matches
/// the code; the radius itself is unchanged (it cannot be
/// settled from the shot). Patch 178.2 (E2): label 16 → 19
/// and description 14 → 17 (screenshot estimates,
/// veto-flagged). Patch 178.2 (E4): fill/border are now
/// selection-dependent — the selected row reads stronger,
/// unselected rows more muted (hues preserved; opacities
/// are estimates, veto-flagged).
private struct EffOptRow: View {
    var effort: Effort
    var isSelected: Bool
    var action: () -> Void

    private var tint: Color { effortColor(effort) }

    var body: some View {
        // Patch 203.1: rows/circles halved from Patch 203
        // (user-directed Dec 13, 2026): 18pt circle frame /
        // 14pt fill, 15pt label, 13pt desc, 6pt vertical
        // padding, 48pt min height — the floor legible text
        // allows (a literal 28pt row cannot hold two lines).
        Button(action: action) {
            HStack(spacing: PlatonLayout.space10) {
                ZStack {
                    Circle().stroke(tint.opacity(0.5), lineWidth: 1)
                    Circle().fill(tint).frame(width: 14, height: 14)
                }
                .frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(menuLabel)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                    Text(desc)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
            }
            .padding(.vertical, PlatonLayout.space6)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(tint.opacity(fillOpacity))
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous).stroke(tint.opacity(borderOpacity), lineWidth: 1.5))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous).strokeBorder(PlatonColor.text, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    /// Menu-only display string (Patch 177): the reference
    /// third row reads "MAX EFFORT". `Effort.label` stays
    /// "Max" — it is shared with the set-row accessibility
    /// label, so the longer wording is scoped to this row.
    private var menuLabel: String {
        effort == .max ? "MAX EFFORT" : effort.label.uppercased()
    }

    private var borderOpacity: Double {
        // Patch 178.2 (E4): selection-dependent — the selected
        // row carries a full-strength border, unselected rows
        // a muted one. `isSelected` is the same signal the
        // dialog already computes (done set rated this effort).
        isSelected ? 1.0 : 0.35
    }

    private var fillOpacity: Double {
        // Patch 178.2 (E4): selection-dependent — stronger
        // fill on the selected row, more muted elsewhere.
        isSelected ? 0.55 : 0.22
    }

    private var desc: String {
        switch effort {
        case .easy: return "Could have done 3+ more reps"
        case .ideal: return "Could have done 1–3 more reps"
        case .max: return "No more reps with good form"
        }
    }
}

// MARK: - Library / detail / Add Activity local views (Patch 59, W-20–W-26, W-45)

/// `.exrow` (W-20/W-26): surface fill, transparent border,
/// r24, 9/16 padding, 80pt min-height (76pt for swap rows);
/// 60×60 thumbnail; `.exn` 600/16; `.exs` muted 14/500
/// tabular = first primary muscle · equipment; `.lib-sel`
/// link-soft fill when selected; no trailing chevron
/// (Patch 551 — it sat under the A-Z rail); `.swap-reason`
/// rows. Local — no shared card row carries this shape.
private struct ExRowView: View {
    var entry: ExerciseEntry
    var minHeight: CGFloat = 94
    var swapReason: String? = nil
    var isSelected: Bool = false
    /// `.lib-add` pill state: nil = no pill (library/swap
    /// rows). Non-nil renders the Add / "Added ✓" toggle
    /// pill at the row's trailing edge; `onLibAdd`
    /// fires on pill taps only.
    var libAddIsAdded: Bool? = nil
    var onLibAdd: (() -> Void)? = nil
    /// Patch 99.11: `showAdded` renders the muted "Added"
    /// label at the trailing edge (picker rows);
    /// `hideSubline` drops the muscle ·
    /// equipment line (swap rows show the name only — the
    /// section carries the meaning). Both default off, so
    /// existing call sites are unchanged. Last parameters,
    /// so construction-site label order is preserved.
    var showAdded: Bool = false
    var hideSubline: Bool = false
    /// Patch 260: swap reason chips under the name.
    var reasonChips: [String] = []

    /// Patch 408: library subline stays one clean line.
    /// Recovery entries read "Recovery", never the internal
    /// marker sentence; only the first equipment tag shows
    /// (full list remains on the exercise page).
    private var subline: String {
        let muscle = entry.primaryMuscles.first ?? ""
        let label = muscle.contains("recovery/mobility")
            ? "Recovery"
            : (muscle.isEmpty ? muscleDisplayName(entry.group)
               : muscleDisplayName(muscle))
        let tags = entry.equipment.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let equipment = (entry.name.lowercased().contains("band")
            ? tags.first { $0 == "Resistance band" } : nil)
            ?? tags.first ?? entry.equipment
        return "\(label) · \(equipment)\(entry.isCustomExercise ? " · Custom" : "")"
    }

    var body: some View {
        HStack(spacing: PlatonLayout.space11) {
            // Patch 288.1: 76pt tile (was 60); Patch 293: 64;
            // Patch 296: 67 (+5%) — figure
            // readable at library row size.
            ExerciseThumbnailView(exerciseId: entry.id, size: 67)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    // Patch 295: cap picker-row wrapping.
                    .lineLimit(2)
                if !hideSubline {
                    // Patch 283 (QA W13): custom exercises say
                    // so in the subline — the user's own rows
                    // never pass as bundled library entries.
                    Text(subline)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(2)
                        .padding(.top, PlatonLayout.space2)
                }
                if !reasonChips.isEmpty {
                    HStack(spacing: PlatonLayout.space6) {
                        ForEach(reasonChips, id: \.self) { reason in
                            PlatonChip(text: reason, horizontalPadding: 7)
                        }
                    }
                    .padding(.top, PlatonLayout.space4)
                }
                if let swapReason {
                    Text(swapReason)
                        .platonFont(PlatonType.footnote, weight: .bold)
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.top, PlatonLayout.space3)
                }
            }
            Spacer()
            if showAdded {
                Text("Added")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            } else if let isAdded = libAddIsAdded {
                // Patch 206 (F228): chip-based Add/Added toggle.
                Button { onLibAdd?() } label: {
                    PlatonChip(
                        text: isAdded ? "Added" : "Add",
                        color: isAdded ? PlatonColor.volt : PlatonColor.accent,
                        systemImage: isAdded ? "checkmark" : "plus",
                        kind: isAdded ? .soft : .solid
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel(isAdded ? "Added. Tap to remove." : "Add")
            }
        }
        .padding(.vertical, PlatonLayout.space9)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous))
    }
}

/// `.wk-type` / `.wk-kinds` cells (W-45): surface fill,
/// transparent border, 600/16, 52pt min-height; selected =
/// glass-line + link-soft + link-light. Both variants follow
/// governing §D L2642 (14/12 padding, r16); the compact
/// (kinds-group) variant keeps 14/600 with 12/6 padding and
/// the same r16 (W-37). Local — no shared grid-cell component
/// matches.
private struct WkKindCell: View {
    var title: String
    var isSelected: Bool
    var compact: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .platonFont(compact ? PlatonType.sub : PlatonType.body, weight: .semibold)
                .foregroundStyle(isSelected ? PlatonColor.linkLight : PlatonColor.text)
                .padding(.vertical, compact ? 12 : 14)
                .padding(.horizontal, compact ? 6 : 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isSelected ? PlatonColor.linkSoft : PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous).stroke(isSelected ? PlatonColor.glassLine : Color.clear, lineWidth: 1))
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct HistRowData {
    var set: LoggedSet
    var badge: String
    var typeLabel: String?
    var isMuted: Bool
    var isPR: Bool

    /// `.setn-badge` tint per set type (W-24). The working
    /// badge tint is unquoted beyond "18% tints" — flagged.
    var badgeColor: Color {
        switch set.type {
        case .working: return PlatonColor.stWork
        case .warmup: return PlatonColor.stWarm
        case .drop: return PlatonColor.stDrop
        case .deload: return PlatonColor.stLight
        }
    }
}
