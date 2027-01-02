import Combine
import SwiftUI
import SwiftData
import UIKit

/// Patch 265: the Dashboard greeting header as a named
/// child owning the 60s greeting tick. The tick used to be
/// `@State` on the tab root, so every minute (and every
/// foreground return) invalidated the WHOLE Dashboard —
/// week strip, checklist, streak/DEXA tiles, and every
/// whole-history derivation behind them — to flip at most
/// one word of the greeting. Now the tick, its timer, and
/// the foreground re-check live here; the root passes only
/// the first name and the trailing buttons. Wording,
/// eyebrow, and refresh cadence are unchanged (Patch 78,
/// D-13: the reference re-checks every 60s and on
/// visibility change).
private struct DashboardGreetingHeader: View {
    var firstName: String?

    @State private var greetingTick = Date()
    @State private var greetingTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var greeting: String {
        // Reads greetingTick (bumped every 60s + on
        // foreground) so the greeting flips across
        // noon/evening with the app left open (D-13).
        let period = greetingTick.greetingPeriod
        if let name = firstName, !name.isEmpty {
            return "Good \(period), \(name)"
        }
        return "Good \(period)"
    }

    private var dateEyebrow: String {
        // Reference eyebrow ("SUNDAY, NOVEMBER 29"):
        // weekday + full date, uppercase, for today — the
        // same date the greeting is computed from. The
        // week-view selection does not move the header.
        greetingTick.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased()
    }

    var body: some View {
        // Patch 573: the greeting is the large title
        // (date eyebrow above it, as before); the
        // philosopher/Settings buttons moved to the
        // pinned bar, and the bar's small title is this
        // same greeting, reported through the header.
        PlatonTabHeader(title: greeting, eyebrow: dateEyebrow)
        // Greeting refresh (D-13): 60s tick + foreground
        // re-check, per the reference `setInterval`. The
        // appear bump mirrors the root's old onAppear
        // refresh on tab return.
        .onReceive(greetingTimer) { greetingTick = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            greetingTick = Date()
        }
        .onAppear { greetingTick = Date() }
    }
}

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    // Patch 265: fetchLimit 1 — only `profiles.first` /
    // `cycleStates.first` (the singletons) are read here.
    @Query(DashboardView.profileProbeDescriptor) private var profiles: [Profile]

    private static var profileProbeDescriptor: FetchDescriptor<Profile> {
        var descriptor = FetchDescriptor<Profile>()
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(sort: \WeighIn.date, order: .reverse) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date, order: .reverse) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    // Patch 261: fetchLimit 1 — the Dashboard only reads
    // `hydrationEntries.isEmpty` (the no-activity empty
    // state), so fetching the whole hydration history into
    // this tab was pure waste. Same emptiness answer.
    @Query(DashboardView.hydrationProbeDescriptor) private var hydrationEntries: [HydrationEntry]

    private static var hydrationProbeDescriptor: FetchDescriptor<HydrationEntry> {
        var descriptor = FetchDescriptor<HydrationEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(DashboardView.cycleProbeDescriptor) private var cycleStates: [CycleState]

    private static var cycleProbeDescriptor: FetchDescriptor<CycleState> {
        var descriptor = FetchDescriptor<CycleState>()
        descriptor.fetchLimit = 1
        return descriptor
    }
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    /// Patch 529: this-week-only reorder overrides, so the
    /// week strip's rest state follows the dragged week,
    /// not the repeating template.
    @Query private var dayNames: [DayPlanName]

    /// Tab selection, owned by MainTabView: the Workout /
    /// Nutrition checklist rows switch to their tabs instead of
    /// being dead rows. (Patch 254: the Weekly check-in row no
    /// longer switches to Progress — it pushes the check-in
    /// flow directly, below.) Defaults to Dashboard when
    /// constructed standalone (previews).
    var tabSelection: Binding<Int> = .constant(2)

    /// Pushed destinations inside the Dashboard tab's single
    /// NavigationStack (Patch 93.3): value-based, so the tab
    /// bar can hide whenever the stack is pushed.
    /// Patch 304.2: the path is a heterogeneous
    /// `NavigationPath`, NOT `[DashboardPage]`. SettingsView's
    /// inner pushes (Settings -> Export etc.) are typeless
    /// destination links (Patch 38); SwiftUI records those in
    /// the path as internal values of another type. A typed
    /// `[DashboardPage]` binding then fatals in
    /// NavigationColumnState (`AnyNavigationPath`
    /// comparisonTypeMismatch) when SwiftUI compares/syncs the
    /// path against the typeless element — the Dec 18, 2026
    /// crash after picking saved-meals.csv, triggered when
    /// Patch 304.1's root-onAppear self-heal cleared the path
    /// while Export was still pushed. NavigationPath holds
    /// both kinds, and its count now reflects typeless pushes
    /// too.
    private enum DashboardPage: Hashable {
        case dexaDetail
        case settings
        case philosopher
        case cycle
        /// Patch 254: the Weekly check-in flow, pushed from
        /// the Dashboard checklist row (was: switch to the
        /// Progress tab and tap its "Open check-in" card).
        case weeklyCheckIn
    }

    @State private var dashboardPath = NavigationPath()

    /// Reports pushed-ness to MainTabView (Patch 570 #10):
    /// the bar persists on pushed pages; this drives the
    /// bottom clearance reserved under them. Defaults to
    /// always-false so standalone/preview construction is
    /// unaffected.
    var pushedPage: Binding<Bool> = .constant(false)

    @State private var selectedDay: Date = Date()
    /// Patch 450: true while the pager is sitting on today.
    /// Leaving the app (Home, another app) and coming back
    /// keeps whatever day was being viewed — the day only
    /// defaults back to today on a cold launch, when this
    /// @State is rebuilt. The one exception: if the pager
    /// was ON today and the calendar day rolled over while
    /// away (or while the app sat in front past midnight),
    /// it follows to the new today, so logging never stamps
    /// yesterday by accident (the Patch 100/206 stale-day
    /// bug). A deliberately browsed past day never moves.
    @State private var followingToday = true
    /// Patch 511: bumped on every foreground return and
    /// calendar-day change, whether or not the pager is
    /// following today. Read in `dashboardSnapshot`, so
    /// the today ring, missed/salmon days, streak, and
    /// check-in due rows recompute across midnight even
    /// while a past day is being browsed — the browsed
    /// day itself never moves (Patch 450 stands).
    @State private var dayTick = Date()
    /// Patch 107.2 (F47): weeks stepped from the current week
    /// (0 = current, negative = past). Forward stepping caps at
    /// the current week; resets wherever the selection resets
    /// to today.
    @State private var weekOffset = 0
    /// Patch 654: tap the week range label to pick any past
    /// day from the shared calendar (same popover Hydration
    /// uses) instead of stepping week by week.
    @State private var showDayJumpCalendar = false
    @State private var showProfileSetup = false
    @State private var setupOffered = false

    /// TEMPORARY — Patch 44 (Nov 29, 2026): first-run setup is
    /// DISABLED while the parity pass runs. The setup wizard's
    /// step-2 rows are untappable in the simulator walk (Patches
    /// 37/42/43 did not fix it), and the user deferred the setup
    /// fix until the five tabs match the reference. While this
    /// flag is true, a fresh launch goes straight to the tabs
    /// with the blank profile `ensureProfile` inserts — honest
    /// empty states, nothing seeded. The program wizard never
    /// appears either: its flag is only set when setup finishes.
    /// REVERT (when the setup fix lands): delete this flag and
    /// restore the plain `if !setupOffered, ...` condition below.
    /// The no-skip-on-first-launch rule still stands for the
    /// finished app; this bypass exists only to unblock the
    /// parity loop. Settings → Profile editing is unaffected.
    private static let setupTemporarilyDisabled = true
    /// First-run program wizard (Patch 24 contract with Worker A):
    /// Worker A sets `platon.firstRunNeedsProgram` when first-run
    /// macros are confirmed, then dismisses setup. This flag is
    /// the wizard's trigger; the wizard itself clears it on
    /// finishing (see ProgramSetupWizardView.saveProgram).
    @AppStorage("platon.firstRunNeedsProgram") private var firstRunNeedsProgram = false
    @State private var showFirstRunWizard = false
    @State private var showWeighIn = false
    /// Patch 539: true only when the sheet was opened from
    /// the weigh-in reminder — it then opens with the
    /// keyboard up. A checklist-row tap keeps the calm
    /// stepper-first open.
    @State private var weighInOpensKeyboard = false
    /// Patch 253: the daily mesocycle check-in sheet, opened
    /// from its checklist row. Completed days persist as day
    /// keys (Mesocycle.swift); the row renders only while
    /// today's check-in is still due.
    @State private var showMesocycleCheckIn = false
    /// Patch 682: the streak tile answers its tap (it looked
    /// tappable and did nothing) with the streak rule.
    @State private var showStreakInfo = false
    @AppStorage(mesocycleCheckInDaysStorageKey) private var mesocycleCheckInDaysRaw = ""

    // Patch 265: the greeting tick/timer moved into
    // `DashboardGreetingHeader` (see that child).

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let anchor = calendar.date(byAdding: .day, value: weekOffset * 7, to: Date()) ?? Date()
        let start = calendar.startOfWeek(for: anchor, weekStart: profile?.weekStart ?? .monday)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var weekRangeLabel: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        let firstLabel = first.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(firstLabel) – \(last.formatted(.dateTime.day()))"
        }
        return "\(firstLabel) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// Patch 107.2 (F47): the strip title follows the stepped
    /// week — "This week" only for the current one.
    private var weekTitle: String {
        if weekOffset == 0 { return "This week" }
        if weekOffset == -1 { return "Last week" }
        guard let first = weekDays.first else { return "This week" }
        return "Week of \(first.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// Patch 107.2 (F47): step the strip a week at a time,
    /// carrying the selection with it (same weekday) so the
    /// checklist follows. Forward stepping never passes the
    /// current week.
    private func stepWeek(by delta: Int) {
        guard weekOffset + delta <= 0 else { return }
        // Patch 569 (#6): one selection tick when the week
        // actually changes, chevron and swipe alike.
        PlatonHaptics.selection()
        weekOffset += delta
        if let shifted = Calendar.current.date(byAdding: .day, value: delta * 7, to: selectedDay) {
            selectedDay = shifted
        }
    }

    /// Patch 654: jump straight to a picked day — selection
    /// and strip move together. Future days never land here
    /// (the calendar mutes them, like Hydration).
    private func jumpToDay(_ day: Date) {
        let calendar = Calendar.current
        let weekStart = profile?.weekStart ?? .monday
        let pickedWeek = calendar.startOfWeek(for: day, weekStart: weekStart)
        let thisWeek = calendar.startOfWeek(for: Date(), weekStart: weekStart)
        let days = calendar.dateComponents([.day], from: thisWeek, to: pickedWeek).day ?? 0
        weekOffset = min(0, days / 7)
        if !day.isSameDay(as: selectedDay) {
            PlatonHaptics.selection()
        }
        selectedDay = calendar.startOfDay(for: day)
    }

    /// The active training program, if one is saved (same rule
    /// as WorkoutView: `programs.first { $0.isActive }` — a
    /// saved-but-inactive program is NOT the active program).
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    /// Week-strip state for one day (Patch 59, D08/D09). Done,
    /// rest, and the `.what` label all come from existing native
    /// state — no new data, no invented strings:
    /// - Done (Patch 93.2): the day is in the shared
    ///   `taskCompletedDays` set — at least one daily task
    ///   (weigh-in, finished session, ANY ActivityLog activity
    ///   logged in the Workout tab — Patch 100 streak rule,
    ///   user decision Dec 6, 2026 — or food totalling > 0
    ///   calories) was completed that day
    ///   (Patch 79, D-02, the streak rule). The old "passed"
    ///   clause is REMOVED: a passed day with nothing logged
    ///   stays plain. The strip and the streak read the same
    ///   set, so they can never disagree.
    /// - Rest: the active program's `ProgramDay.isRest` for the
    ///   weekday, falling back to all-rest when there is no active
    ///   program at all (Patch 78, D-15: the reference split ships
    ///   blank — every day rest). An active program with no day
    ///   for the weekday keeps the old Sunday-only fallback
    ///   (flagged partial-program edge).
    /// - Missed (Patch 93.2, Item 5): a PAST day (strictly before
    ///   today) with nothing in `taskCompletedDays` — zero of the
    ///   three daily tasks. Today is never missed (the day is not
    ///   over); future days are never missed. A missed day renders
    ///   the salmon `deleteFill` circle; see `DayCircle.ballFill`.
    /// - Label: "Rest" for rest days (WorkoutView's wording),
    ///   else the recorded session's name, else the scheduled
    ///   program day's name, else empty. Computed but NOT
    ///   rendered: the v.126 JS week strip renders no label
    ///   (clean week rule) — removed per user decision Nov 30.
    private func weekDayState(for day: Date, taskDayStarts: Set<Date>, sessionByDay: [Date: WorkoutSession], program: TrainingProgram?) -> (isDone: Bool, isRest: Bool, isMissed: Bool, whatLabel: String) {
        let weekday = Calendar.current.component(.weekday, from: day)
        let session = sessionByDay[day.dayStart]
        let programDay = program?.day(forWeekday: weekday)
        // Patch 529: a replaces-template override for this
        // date wins over the weekday template.
        let override = dayNames.first {
            $0.date.isSameDay(as: day) && $0.replacesTemplate == true
        }
        let isRest = override?.isRestOverride
            ?? programDay?.isRest ?? (program == nil ? true : (session == nil && weekday == 1))
        // Patch 100 (M33 hardening): same-day comparison,
        // not exact-instant Set membership. `taskCompletedDays`
        // is bucketed by the helper's Gregorian calendar while
        // `dayStart` uses Calendar.current; comparing calendar
        // days keeps the strip from missing a completed day if
        // the two calendars ever produce different midnight
        // instants. Identical when they agree.
        let isDone = day.dayStart <= Date().dayStart && taskDayStarts.contains(day.dayStart)
        let isMissed = !isDone && day.dayStart < Date().dayStart
        let whatLabel: String
        if isRest {
            whatLabel = "Rest"
        } else if let session, !session.exercises.isEmpty {
            // Patch 480: an empty session left on the date
            // from an earlier schedule must not name the day
            // (Dashboard said Lower A while Workout said
            // Push) — same rule Patch 479 gave the preview.
            whatLabel = session.workoutName
        } else if let override, !override.name.isEmpty {
            whatLabel = override.name
        } else if let programDay, !programDay.workoutName.isEmpty {
            whatLabel = programDay.workoutName
        } else {
            whatLabel = ""
        }
        return (isDone, isRest, isMissed, whatLabel)
    }

    private func dayAccessibilityLabel(day: Date, state: (isDone: Bool, isRest: Bool, isMissed: Bool, whatLabel: String)) -> String {
        var parts = [day.formatted(.dateTime.weekday(.wide).month(.wide).day())]
        if day.isSameDay(as: Date()) { parts.append("today") }
        if state.isDone { parts.append("task completed") }
        else if state.isMissed { parts.append("missed") }
        if day.isSameDay(as: selectedDay) { parts.append("selected") }
        return parts.joined(separator: ", ")
    }

    /// The day-starts on which at least one daily checklist task was
    /// completed (Patch 93.2): the ONE set shared by the streak and
    /// the week strip, so the two can never disagree. Same helper,
    /// same arguments, same rule (Patch 79, D-02): a weigh-in, a
    /// finished session, ANY ActivityLog activity (Patch 100
    /// streak rule, user decision Dec 6, 2026 — passed both as
    /// `fullWorkoutActivityDates` and as `activityDates`, which
    /// the helper unions), or food totalling > 0 calories. The
    /// Weekly check-in row does not count (weekly, not a daily
    /// task). Patch 100 (M33): the helper wiring itself reads
    /// correct — the Dashboard @Query has no predicate, the
    /// Nutrition save paths insert + save on the shared context,
    /// and day bucketing is startOfDay on both sides — so a food
    /// day present in the store counts here; the observed
    /// miss is a wrongly stamped entry date (see report:
    /// NutritionView `selectedDate` goes stale), fixed outside
    /// this file. Synced activities count only as Workout-tab
    /// ActivityLog rows (chosen scope, flagged).
    /// Patch 206 (W4-26): memo box for `taskCompletedDays` —
    /// the whole-history set was rebuilt ~9× per body pass (7 day
    /// circles + streak + row subline, every 60s greeting tick).
    /// Patch 511: keyed by a content hash of the helper's
    /// exact inputs, so edits and moves invalidate it too.
    private final class TaskDaysMemo {
        var signature: Int?
        var days: Set<Date> = []
    }
    @State private var taskDaysMemo = TaskDaysMemo()

    private var taskCompletedDays: Set<Date> {
        // Patch 511: content hash of exactly the inputs the
        // helper below consumes. The Patch 261 signature
        // (counts + latest dates only) missed real edits:
        // changing a past entry 0 → 500 Cal, adding
        // exercises to an existing empty session, or moving
        // a non-latest entry changed neither count nor
        // latest date, so the streak/week strip served
        // stale days until the next log or delete. Hashing
        // is O(history) integer combines with no Calendar
        // calls — the memo still skips the helper's
        // startOfDay-per-entry rebuild on every body pass.
        var hasher = Hasher()
        hasher.combine(weighIns.count)
        for weighIn in weighIns {
            hasher.combine(weighIn.date.timeIntervalSince1970.bitPattern)
        }
        hasher.combine(sessions.count)
        for session in sessions {
            hasher.combine(session.date.timeIntervalSince1970.bitPattern)
            hasher.combine(session.exercises.isEmpty)
        }
        hasher.combine(activities.count)
        for activity in activities {
            hasher.combine(activity.date.timeIntervalSince1970.bitPattern)
        }
        hasher.combine(foodEntries.count)
        for entry in foodEntries {
            hasher.combine(entry.date.timeIntervalSince1970.bitPattern)
            hasher.combine(entry.calories.bitPattern)
        }
        hasher.combine(mesocycleCheckInDaysRaw)
        let signature = hasher.finalize()
        if taskDaysMemo.signature == signature {
            return taskDaysMemo.days
        }
        let days = taskCompletedDayStarts(
            weighInDates: weighIns.map(\.date),
            // Patch 99.11: only sessions with recorded
            // exercises count — an empty session is not a
            // completed workout.
            sessionDates: sessions.filter { !$0.exercises.isEmpty }.map(\.date),
            fullWorkoutActivityDates: activities.filter { $0.kind == .fullWorkout }.map(\.date),
            foodEntries: foodEntries.map { (date: $0.date, calories: $0.calories) },
            // Patch 100: every ActivityLog date counts, not
            // just `.fullWorkout`. Assumes `activityDates` is
            // the final, defaulted parameter of
            // `taskCompletedDayStarts` (Streaks.swift) — see
            // report if the declaration order differs.
            activityDates: activities.map(\.date),
            // Patch 253: a completed daily mesocycle check-in
            // is a daily checklist task, so its day counts
            // toward the streak and the week strip like the
            // other daily rows.
            mesocycleCheckInDates: mesocycleCheckInDates(from: mesocycleCheckInDaysRaw)
        )
        taskDaysMemo.signature = signature
        taskDaysMemo.days = days
        return days
    }

    /// Streak day rule (Patch 79, D-02 — user decision Dec 1,
    /// 2026; extended Patch 100, user decision Dec 6, 2026):
    /// a day counts when the user completes at least one
    /// daily checklist task — a weigh-in, a finished session,
    /// ANY ActivityLog activity logged in the Workout tab, or
    /// food totalling > 0 calories.
    /// Replaces the uniform active-day rule (Patch 31, SM-5) for
    /// the streak only. The set is built by the shared
    /// `taskCompletedDayStarts` helper (Streaks.swift) so the
    /// Dashboard and Progress streaks stay identical; the Weekly
    /// check-in row does not count (weekly, not a daily task —
    /// proposed + flagged). The TDEE blend is unchanged:
    /// cardioCaloriesByDay below still counts cardio kinds only,
    /// per the delegated model.
    // Patch 261: streak computed once in dashboardSnapshot.

    /// Patch 261: viewed-day [start, end) interval for range
    /// compares instead of `isSameDay` (a Calendar call) per
    /// history entry.
    private var selectedDayInterval: (start: Date, end: Date) {
        let interval = Calendar.current.dateInterval(of: .day, for: selectedDay)
        let start = interval?.start ?? Calendar.current.startOfDay(for: selectedDay)
        let end = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: start)
            ?? start
        return (start, end)
    }

    private var weighedInSelectedDay: Bool {
        let interval = selectedDayInterval
        return weighIns.contains { $0.date >= interval.start && $0.date < interval.end }
    }

    /// Workout-row done rule (Patch 78, D-10; Patch 100
    /// streak rule, user decision Dec 6, 2026): a finished
    /// session, OR ANY ActivityLog activity logged in the
    /// Workout tab that day — bike, treadmill, soccer, other
    /// cardio, accessory, and full workouts all count now
    /// ("technically its still a workout"). Matches reference
    /// `wkDayDone`.
    /// Patch 99.11: the session must hold recorded exercises —
    /// an empty session does not complete the row.
    private var workoutDoneSelectedDay: Bool {
        let interval = selectedDayInterval
        return sessions.contains {
            $0.date >= interval.start && $0.date < interval.end && !$0.exercises.isEmpty
        } || activities.contains { $0.date >= interval.start && $0.date < interval.end }
    }

    /// Nutrition-row done rule (Patch 78, D-11): ANY calories
    /// logged marks the row done (reference `dashNutTodayDone =
    /// totals.cal > 0`) — not reaching the full centre target.
    // (Patch 261: evaluated once in DashboardSnapshot.)

    private var selectedDayCalories: Double {
        let interval = selectedDayInterval
        var total: Double = 0
        for entry in foodEntries where entry.date >= interval.start && entry.date < interval.end {
            total += entry.calories
        }
        return total
    }

    private var calorieTarget: Double? {
        guard let profile else { return nil }
        return PlatonTargets.calorieCenter(profile: profile, weightLbs: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
    }

    /// The weight the TDEE and macro math may use: the rolling
    /// median once at least 3 distinct days in the last 7 carry a
    /// weigh-in, else nil. The weight entered once at profile setup
    /// never feeds this math (Dec 6, 2026 decision). The weigh-in
    /// prefill below is the one place the stored setup weight still
    /// appears, as the last fallback for a first-ever weigh-in.
    private var calculationWeight: Double? {
        Platon.tdeeWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    /// Logged cardio calories by day, built locally from the app's
    /// own ActivityLog records (grouped by startOfDay, calories
    /// summed) — the same cardio-kind filter Progress and Nutrition
    /// use. Only cardio kinds
    /// count (bike, treadmill, soccer, other cardio): ActivityLog
    /// has a `kind` field, and full/accessory workout records
    /// carry no calories in the Add Activity UI, so they
    /// contribute nothing either way. Steps are always [:] here:
    /// HealthKit is unentitled in this build and
    /// HealthKitService.fetchSteps returns empty, so steps are
    /// never faked and the service is never called from UI. The
    /// blend therefore reflects logged cardio only, falling back
    /// to picker-only below 7 active days (Logic's rule).
    private var cardioCaloriesByDay: [Date: Double] {
        var byDay: [Date: Double] = [:]
        for activity in activities {
            guard activity.kind == .bike || activity.kind == .treadmill
                    || activity.kind == .soccer || activity.kind == .otherCardio,
                  let calories = activity.calories else { continue }
            byDay[activity.date.dayStart, default: 0] += calories
        }
        return byDay
    }

    /// Check-in-row gating (Patch 255, rec 3, user-confirmed
    /// Dec 15, 2026): a missed check-in is NOT gated to the
    /// check-in weekday — the row is due on the check-in day
    /// and every day after, until recorded for that week
    /// (`isCheckInDue`, Logic/CheckIn.swift; the due week is
    /// the week containing the most recent check-in weekday,
    /// so a miss across a week rollover stays due). Still
    /// today's view only: selecting another day never shows it.
    private var checkInDue: Bool {
        guard let profile else { return false }
        guard selectedDay.isSameDay(as: Date()) else { return false }
        return isCheckInDue(
            today: Date(),
            checkInWeekday: profile.checkInWeekday,
            weekStart: profile.weekStart,
            recordedWeekStarts: checkIns.map(\.weekStartDate)
        )
    }

    /// The week a check-in recorded from the row belongs to
    /// (Patch 255): the due week, which may be last week when
    /// the check-in day was missed across a rollover. Passed
    /// to the flow so recording keys to the due week and the
    /// row clears.
    private var checkInRecordWeekStart: Date? {
        guard let profile else { return nil }
        return checkInDueWeekStart(today: Date(), checkInWeekday: profile.checkInWeekday, weekStart: profile.weekStart)
    }

    /// Patch 643: whether the due week already has a
    /// recorded check-in. The flow's snapshot is computed
    /// in its init, before its own @Query can be read, so
    /// Dashboard (which owns this query) passes it in: an
    /// unstamped calibration prior beside an existing
    /// record may already include this week's blend under
    /// the old estimator and must reprice, not re-blend.
    private var checkInRecordedForDueWeek: Bool {
        guard let weekStart = checkInRecordWeekStart else { return false }
        return checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    // MARK: - Weekly check-in flow inputs (Patch 254)
    //
    // The exact inputs the Progress tab used to pass the flow
    // when its "Open check-in" card pushed it — same helpers,
    // same arguments, so the verdict, TDEE card, confidence
    // pill, and recommendation centre are identical. Only the
    // entry point moved: Dashboard row → flow, directly.

    /// Blended/picker TDEE estimate for the flow's TDEE card
    /// (was ProgressView's `estimatedTDEE`, verbatim;
    /// `cardioCaloriesByDay` above applies the same
    /// cardio-kind filter `groupCardioCaloriesByDay` does).
    private var estimatedTDEE: Double? {
        guard let profile else { return nil }
        return PlatonTargets.tdee(profile: profile, weightLbs: calculationWeight, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
    }

    /// Whether the TDEE estimate comes from logged intake + trend —
    /// the flow's HIGH/LOW CONF. pill input (was
    /// `tdeeBreakdown?.usedBlend` on Progress; same
    /// bmrMifflin / activityFactor / measuredActivityCalories
    /// / blendedTDEE chain, steps still [:] — HealthKit is
    /// unentitled in this build).
    private var tdeeUsedBlend: Bool {
        // Patch 482: HIGH CONF. means the number came from
        // logged intake + trend, not that measured activity
        // was blended into the picker formula.
        guard let profile else { return false }
        return PlatonTargets.loggedTDEE(profile: profile) != nil
    }

    /// Daily mesocycle check-in row gating (Patch 253, user
    /// design Dec 15, 2026): renders ONLY in today's view,
    /// only while a mesocycle is enabled and running, and
    /// only until today's check-in is recorded — then it goes
    /// away for the day, exactly like the Weekly check-in
    /// row, and returns tomorrow. One per day; not editable
    /// from the Dashboard once done (weekly-row behaviour).
    private var mesocycleCheckInActiveToday: Bool {
        guard let profile else { return false }
        guard selectedDay.isSameDay(as: Date()) else { return false }
        return mesocycleIsActive(
            enabled: profile.mesocycleEnabled,
            startDate: profile.mesocycleStartDate,
            today: Date(),
            hardWeeks: profile.mesocycleHardWeeks,
            deloadWeeks: profile.mesocycleDeloadWeeks,
            extraDeloadWeeks: max(0, profile.mesocycleDeloadExtensionWeeks ?? 0)
        )
    }

    private var mesocycleCheckInDoneToday: Bool {
        mesocycleCheckInActiveToday
            && mesocycleCheckInRecorded(raw: mesocycleCheckInDaysRaw, on: Date())
    }

    private var mesocycleCheckInDue: Bool {
        mesocycleCheckInActiveToday && !mesocycleCheckInDoneToday
    }

    // Patch 255 (rec 3) supersedes Patch 59/D19: a missed
    // check-in stays due on/after the check-in day until
    // recorded for that week (`checkInDue` above).

    /// Completed count for the checklist card header ("N of M
    /// done"): the three always-rendered rows' existing done
    /// states, using the same expressions the rows use. The
    /// Weekly check-in row only ever renders undone (due, with
    /// no check-in recorded that week — Patch 59/D19), so it
    /// contributes 0. The denominator is the rendered-row
    /// count (`checklistRowCount`), not a hardcoded 4 — see
    /// that property. The rows' existing conditional gating
    /// is preserved.
    // (Patch 261: done/row counts derived once in
    // DashboardSnapshot from the same done/due locals the
    // rows render — denominator stays the rendered-row count,
    // Patch 48/59/253 rules unchanged.)

    /// Trailing status word for a checklist row — the v.126
    /// `dashSetRow` rule (L6406): done → "Done", else the
    /// row's `status` field, else blank. Only the Weekly
    /// check-in row ever carries a status now ("Start",
    /// `ciRowInfo`). Completed rows render NO word — the checked
    /// box conveys done (user decision Nov 30) — so the
    /// reference "Done" is never emitted. The Patch 59
    /// first-incomplete "Next"/"Open" mapping is removed:
    /// the reference never emits "Next", and JS never
    /// assigns a `.next` class. Patch 78: the Weight row no
    /// longer emits "Log" either — the Daily Weigh-in sheet
    /// spec's row ("Log your weight" + chevron) supersedes
    /// the Patch 72 words for the not-logged-today state,
    /// and "Log" beside "Log your weight" would duplicate
    /// the call-to-action. FLAGGED user call: if the "Log"
    /// word should stay alongside the chevron, restore the
    /// index-0 branch.
    private func checklistStatus(isDone: Bool, index: Int) -> ChecklistStatus {
        if isDone { return .done }
        // Index 3 = daily mesocycle check-in, 4 = Weekly
        // check-in (Patch 253): both carry "Start" while due.
        if index == 3 || index == 4 { return .start }
        return .none
    }

    /// Checklist card header title (Patch 78, D-08): "Today"
    /// when viewing today, else "Mon, Nov 24" (reference
    /// `renderDashDay`).
    private var checklistTitle: String {
        if selectedDay.isSameDay(as: Date()) { return "Today" }
        return selectedDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// The weigh-in recorded on the selected day, if any
    /// (weigh-ins arrive latest-first, so `first` is the
    /// day's latest).
    private var selectedDayWeighIn: WeighIn? {
        let interval = selectedDayInterval
        return weighIns.first { $0.date >= interval.start && $0.date < interval.end }
    }

    /// Unit label for weigh-in surfaces: the reference `wUnit()`
    /// ("lbs"/"kg") — not `UnitPreference.label` ("lb").
    private var weightUnitLabel: String {
        profile?.unitsWeight == .kilograms ? "kg" : "lbs"
    }

    /// One-decimal weight in the profile's unit (reference
    /// `toFixed(1)`; kg converts from stored lbs).
    private func formattedWeight(_ weightLbs: Double) -> String {
        let value = profile?.unitsWeight == .kilograms ? lbsToKg(weightLbs) : weightLbs
        return String(format: "%.1f", value) + " " + weightUnitLabel
    }

    /// Lowercase relative-day word for the checklist row's
    /// "Last:" subline ("today"/"yesterday"/abbreviated date),
    /// matching the spec picture's row copy.
    private func relativeDayWord(_ date: Date) -> String {
        if date.isSameDay(as: Date()) { return "today" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()),
           date.isSameDay(as: yesterday) { return "yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Weight-row title (Patch 78): "Log your weight" in the
    /// not-logged-today state (weigh-in sheet spec, superseding
    /// Patch 72 for that state); "Weight" (Patch 72,
    /// reference-verified) everywhere else.
    private var weightRowTitle: String {
        selectedDay.isSameDay(as: Date()) && selectedDayWeighIn == nil ? "Log your weight" : "Weight"
    }

    /// Weight-row subline (Patch 78, D-09 + sheet spec): a logged
    /// day shows the weight itself; today unlogged shows the
    /// last weight ("Last: …") when one exists, else the Patch 72
    /// call-to-action (kept as the no-history fallback); other
    /// unlogged days read past "Not logged" / future blank.
    private var weightRowSubline: String {
        if let weighIn = selectedDayWeighIn {
            return formattedWeight(weighIn.weightLbs)
        }
        if selectedDay.isSameDay(as: Date()) {
            if let last = weighIns.first(where: { $0.date.dayStart <= Date().dayStart }) {
                return "Last: \(formattedWeight(last.weightLbs)) • \(relativeDayWord(last.date))"
            }
            return "Tap to log today's weight"
        }
        return selectedDay.dayStart < Date().dayStart ? "Not logged" : ""
    }

    /// Workout-row subline (Patch 78, D-10; Patch 100):
    /// done names the finished session (or any same-day
    /// activity's label), or "Workout complete" on a rest day;
    /// unlogged reads "Rest day", the scheduled program name, or "Workout" today,
    /// and past "Not logged" / future blank otherwise.
    private func workoutRowSubline(state: (isDone: Bool, isRest: Bool, isMissed: Bool, whatLabel: String), workoutDone: Bool) -> String {
        if workoutDone {
            if state.isRest { return "Workout complete" }
            // Patch 100: any same-day activity's label may
            // name the row, not only `.fullWorkout` ones.
            let name = sessions.first { $0.date.isSameDay(as: selectedDay) && !$0.exercises.isEmpty }?.workoutName
                ?? activities.first { $0.date.isSameDay(as: selectedDay) }?.customText?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let name, !name.isEmpty { return name }
            return "Workout complete"
        }
        if state.isRest { return "Rest day" }
        if selectedDay.isSameDay(as: Date()) {
            return state.whatLabel.isEmpty ? "Workout" : state.whatLabel
        }
        return selectedDay.dayStart < Date().dayStart ? "Not logged" : ""
    }

    /// Nutrition-row subline (Patch 78, D-11): with a target,
    /// "{cal} of {low}–{high} kcal" (range = centre ∓ 50,
    /// reference `CAL_RANGE`; `cleanNumber` formatting per the
    /// open N-06 question — no thousands separators); without
    /// a target, "{cal} kcal logged" when > 0, else blank
    /// today and past "Not logged" / future blank otherwise.
    /// Non-today logged days reuse the current target (the
    /// day's own target is not stored — flagged).
    private func nutritionRowSubline(calories: Double, target: Double?) -> String {
        if calories > 0 || selectedDay.isSameDay(as: Date()) {
            if let target {
                let low = target - 50, high = target + 50
                return "\(calories.macroWholeNumber) of \(low.macroWholeNumber)\u{2013}\(high.macroWholeNumber) Cal"
            }
            if calories > 0 { return "\(calories.macroWholeNumber) Cal logged" }
            return ""
        }
        return selectedDay.dayStart < Date().dayStart ? "Not logged" : ""
    }

    /// First-run program wizard gate (Patch 24, wizard-wiring
    /// only): present the wizard while the flag is set and no
    /// program exists; clear the flag without presenting if a
    /// program already exists. Never presents over first-run
    /// setup — when setup is showing, the caller re-checks once
    /// setup dismisses (see the `showProfileSetup` onChange), so
    /// the wizard never stacks on top of the setup sheet.
    private func updateFirstRunWizard() {
        guard firstRunNeedsProgram else {
            showFirstRunWizard = false
            return
        }
        if !programs.isEmpty {
            firstRunNeedsProgram = false
            showFirstRunWizard = false
            return
        }
        guard !showProfileSetup else { return }
        showFirstRunWizard = true
    }

    // Patch 27: the DEXA countdown tile lives in its own
    // @ViewBuilder so the compiler type-checks Dashboard's body
    // in pieces — one giant body expression timed out the
    // type-checker (CI: "unable to type-check in reasonable
    // time"). Wording, gating, and tap targets are unchanged.
    @ViewBuilder
    private var dexaCountdownTile: some View {
        if let profile, profile.dexaEnabled, let dexaDate = profile.dexaDate {
            // A past DEXA date never renders a negative countdown:
            // overdue wording with a tap target to the DEXA detail,
            // where the DEXA date is set. daysUntil itself returns
            // negatives by design (DEXALogic) and is not changed
            // here. Gating is unchanged: tile only when enabled
            // and a date exists.
            let days = daysUntil(from: Date(), to: dexaDate)
            if days < 0 {
                dexaOverdueTile(days: days, date: dexaDate, profile: profile)
            } else {
                dexaUpcomingTile(days: days, date: dexaDate, profile: profile)
            }
        }
    }

    /// Overdue DEXA tile (Patch 78, D-01): the SAME `.stat`
    /// shape as the upcoming tile — 28pt icon circle, number +
    /// "day(s) ago" unit, label block "DEXA date passed" /
    /// "{date}" (Patch 319: "to next DEXA" under a passed
    /// countdown read as nonsense).
    /// Tap-to-detail (D-22, decided Dec 1, 2026): the tile opens
    /// the DEXA detail page directly (`DexaDetailView`, the exact
    /// destination the Settings DEXA row opens).
    private func dexaOverdueTile(days: Int, date: Date, profile: Profile) -> some View {
        NavigationLink(value: DashboardPage.dexaDetail) {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.space7) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.voltSoft)
                            .frame(width: 28, height: 28)
                        Image(systemName: "calendar")
                            .platonFont(PlatonType.title2)
                            .foregroundStyle(PlatonColor.volt)
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                            Text("\(abs(days))")
                                .platonFont(PlatonType.title3, weight: .bold)
                                .tracking(PlatonType.trackingCardTitle)
                                .monospacedDigit()
                            Text(days == -1 ? "day ago" : "days ago")
                                .platonFont(PlatonType.caption, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("DEXA date passed")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(2, reservesSpace: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("DEXA date passed \(abs(days)) \(days == -1 ? "day" : "days") ago — set a new date in Settings")
    }

    /// Reference `.stat` tile (v.126 L409-431 + static HTML
    /// L3099-3110, filled by renderDexaTile): 28pt icon
    /// circle (volt 15% bg, 20pt calendar, volt), number
    /// line (title3 18/700, -0.02em, tabular + caption
    /// 11/600 muted unit), label block (footnote 12, semibold
    /// text + the DEXA date, muted). Patch 319 wording:
    /// 0 days reads "Today" / "DEXA day", 1 day reads
    /// "Tomorrow" / "next DEXA", 2+ reads "N days" /
    /// "to next DEXA" — "Today / to next DEXA" was the
    /// awkward stack Michael flagged. The tile is
    /// tappable into the DEXA detail (D-22, decided), where the
    /// date is set.
    private func dexaUpcomingTile(days: Int, date: Date, profile: Profile) -> some View {
        NavigationLink(value: DashboardPage.dexaDetail) {
            PlatonCard {
                // D-18: `.stat` gap 7 is icon↔wrapper; number→label
                // is 4 (`.lbl` margin-top). Patch 692: NO vertical
                // maxHeight stretch (see streakAndDexaRow).
                VStack(alignment: .leading, spacing: PlatonLayout.space7) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.voltSoft)
                            .frame(width: 28, height: 28)
                        Image(systemName: "calendar")
                            .platonFont(PlatonType.title2)
                            .foregroundStyle(PlatonColor.volt)
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                            Text(days == 0 ? "Today" : days == 1 ? "Tomorrow" : "\(days)")
                                .platonFont(PlatonType.title3, weight: .bold)
                                .tracking(PlatonType.trackingCardTitle)
                                .monospacedDigit()
                            if days >= 2 {
                                Text("days")
                                    .platonFont(PlatonType.caption, weight: .semibold)
                                    .foregroundStyle(PlatonColor.muted)
                            }
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(days == 0 ? "DEXA day" : days == 1 ? "next DEXA" : "to next DEXA")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(2, reservesSpace: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel(days == 0 ? "DEXA is today — open Settings" : days == 1 ? "DEXA is tomorrow, \(date.formatted(date: .abbreviated, time: .omitted)) — open Settings" : "\(days) days to next DEXA, \(date.formatted(date: .abbreviated, time: .omitted)) — open Settings")
    }

    // Patch 31 (SH-4): body sections extracted into @ViewBuilder
    // helpers exactly as the Patch 27 DEXA extraction was done —
    // wording, gating, and tap targets identical. The DEXA helpers
    // above stay intact and are referenced from streakAndDexaRow.
    @ViewBuilder
    private var headerRow: some View {
        // Tab header (Patch 91.12; Patch 573 large
        // title): the shared `PlatonTabHeader` carries
        // the greeting/eyebrow. The greeting wording +
        // time-awareness are unchanged; Patch 265: the
        // header is the `DashboardGreetingHeader` child,
        // which owns the 60s greeting tick. The buttons
        // that used to sit in this row are in the pinned
        // bar now (`headerButtons` below, D-17 chrome
        // unchanged).
        DashboardGreetingHeader(firstName: profile?.firstName)
    }

    /// Patch 573: the philosopher + Settings buttons,
    /// moved verbatim from the old header row into the
    /// pinned large-title bar (mockups B/C), so they
    /// stay reachable while the Dashboard is scrolled.
    /// Patch 636: 5pt top padding (see below) — the bar
    /// row is their 44pt height plus that nudge.
    @ViewBuilder
    private var headerButtons: some View {
        HStack(spacing: PlatonLayout.space10) {
                // Pushed (one pattern): PhilosopherStubView is a
                // pushed page (Worker E converted it in Patch 24).
                NavigationLink(value: DashboardPage.philosopher) {
                    // The philosopher's FACE, cropped to the face
                    // like the test build (zoomed, focus near
                    // the top of the portrait) — not a scroll.
                    // Patch 59 (D04): the image fills the full
                    // 44pt button; no tinted ring remains.
                    // Patch 636 (mockup A, wider): scale 1.85,
                    // origin 50%/6% — the old 2.3x at 23%
                    // cropped the hair and laurel off the top.
                    // Patch 78 (D-17): the shared `.gear-btn`
                    // chrome — 1px glass-line ring + shadow
                    // (Patch 642: small header shadow, fits the
                    // 5pt top padding) — on the filled circle.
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
                }
                .accessibilityLabel("Ask the philosopher")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                NavigationLink(value: DashboardPage.settings) {
                    Image(systemName: "gearshape")
                        .foregroundStyle(PlatonColor.muted)
                        .platonFont(PlatonType.title2)
                        .frame(width: 44, height: 44)
                        .background {
                            // Patch 352: opaque, no material (ghost scroll).
                            Circle()
                                .fill(PlatonColor.surfaceSolid)
                        }
                        .background {
                            PlatonCardBackground()
                                .clipShape(Circle())
                        }
                        .overlay {
                            Circle()
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        }
                        .platonShadow(.header)
                }
                .accessibilityLabel("Settings")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            // Patch 636 (Michael, Dec 29): avatar + gear sit
            // a few points lower, off the safe-area top.
            // Padding, not offset, so the 44pt targets move
            // with the circles. The pinned bar grows 44→49;
            // the greeting below keeps its fixed inset
            // (44 + 9.5 gap), leaving ~4.5pt clear — nothing
            // is pushed into the date/greeting layout.
            .padding(.top, 5)
    }

    @ViewBuilder
    private func streakAndDexaRow(_ snap: DashboardSnapshot) -> some View {
        // Reference `.stats` grid (v.126 L409-411 + static
        // HTML L3089-3110): 1fr 1fr, 12px gap — the DEXA
        // countdown tile sits BESIDE the streak tile, never
        // below it. When the DEXA tile is hidden the grid
        // collapses to 1fr and the streak tile goes
        // full-width (renderDexaTile). Both tiles are the
        // reference `.stat` shape; their matched content
        // heights keep the row level. The outer gate below
        // duplicates dexaCountdownTile's own gate so the
        // HStack holds no EmptyView (and no extra spacing)
        // when DEXA is off; the tile's internal gate remains
        // authoritative for what renders.
        //
        // Patch 692 (revert to pre-681 height): neither tile
        // carries `maxHeight: .infinity` any more. Before
        // Patch 681 the ScrollView proposed an indefinite
        // height, so that stretch collapsed to the tiles'
        // natural ~116pt and only levelled the row. Patch
        // 681's `platonFillMinHeight` now gives the column a
        // finite minimum height, and a maxHeight-infinity
        // tile is a flexible child competing with the
        // Spacer above the cycle section for the slack —
        // so both top cards grew tall and empty. Width
        // stretch stays (1fr 1fr); height is natural again,
        // levelled by the matched structure + two reserved
        // footnote lines on both tiles (Patch 295). The
        // Spacer is once more the ONLY slack absorber, so
        // the column still fills to one gap above the tab
        // pill exactly as Patch 681 intended.
        HStack(alignment: .top, spacing: PlatonLayout.gap) {
            // Patch 682: whole tile is the button — same
            // explainer the Progress streak tile shows.
            Button {
                showStreakInfo = true
            } label: {
            PlatonCard {
                // Reference `.stat` (v.126 L412-431): 28pt
                // icon circle (amber 16% bg, 20×20 two-path
                // flame, hard-coded fills #ffb340/#ffd60a —
                // no SF Symbol can carry two fills), number
                // (title3 18/700, -0.02em, tabular), label
                // block (footnote 12). Patch 78: the subline
                // ALWAYS shows (D-03 — the reference never
                // conditions it); gap 7 is icon↔wrapper and
                // number→label is 4 (D-18). Patch 692: NO
                // vertical maxHeight stretch (see below).
                VStack(alignment: .leading, spacing: PlatonLayout.space7) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.amberSoft)
                            .frame(width: 28, height: 28)
                        ZStack {
                            ReferenceFlameOuterShape()
                                .fill(Color(red: 1.0, green: 0.702, blue: 0.251))
                            ReferenceFlameInnerShape()
                                .fill(Color(red: 1.0, green: 0.839, blue: 0.039))
                        }
                        .frame(width: 20, height: 20)
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.space4) {
                        Text("\(snap.streak)")
                            // Patch 682: explicit ink — inside
                            // the new Button the tint would
                            // otherwise recolour the number.
                            .foregroundStyle(PlatonColor.text)
                            .platonFont(PlatonType.title3, weight: .bold)
                            .tracking(PlatonType.trackingCardTitle)
                            .monospacedDigit()
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Day streak")
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                            Text("Complete any task to keep it going!")
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                // Patch 295: reserve both lines so
                                // this tile matches the DEXA tile.
                                .lineLimit(2, reservesSpace: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("\(snap.streak) day streak")
            .accessibilityHint("Tap for how the streak counts")
            .frame(maxWidth: .infinity)
            .overlay {
                Color.clear.platonDialogHost()
                    .platonNativeInfo(
                        isPresented: $showStreakInfo,
                        title: "Day streak",
                        message: "Your streak is how many days in a row you've done at least one daily task: log your weight, finish a workout, log food, or log any activity in the Workout tab. If you haven't done one yet today, your streak through yesterday is still going.",
                        buttonLabel: "Done",
                        clear: { showStreakInfo = false })
            }
            if profile?.dexaEnabled == true, profile?.dexaDate != nil {
                dexaCountdownTile
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var cycleSection: some View {
        // Pill only (Patch 78, D-06): the reference renders
        // nothing on the Dashboard when no period is logged
        // (`renderCyclePill` hides the pill) — the first-log
        // entry card is deleted. First-period logging still
        // has paths: Settings → Cycle tracking, and the
        // weigh-in sheet's period row (D-14) when tracking
        // is on. The pill gates itself internally —
        // CyclePhasePill renders only for Female + tracking
        // enabled + discreet off + a logged start.
        // Patch 206 (F196): gate HERE, not only inside the pill —
        // discreet mode / tracking off / non-female must leave no
        // invisible NavigationLink (tap target + stack gap) behind.
        if let profile, let cycleState, !cycleState.periodStarts.isEmpty,
           profile.sex == .female, profile.cycleTrackingEnabled, !profile.cycleDiscreetMode {
            NavigationLink(value: DashboardPage.cycle) {
                CyclePhasePill(profile: profile, cycleState: cycleState)
            }
            .buttonStyle(PlatonPressOpacityStyle())
        }
    }

    @ViewBuilder
    private func weekViewCard(_ snap: DashboardSnapshot) -> some View {
        PlatonCard {
            // V-08 / Patch 67: VStack spacing ZERO. The shared
            // PlatonSectionHeader already carries the reference
            // `.card-head` 12pt bottom margin (L452), so any stack
            // spacing here stacks on top of it (8 + 12 = 20pt
            // header→strip gap). Patch 78 (D-07): the
            // `.dash-daybar` lives in the CHECKLIST card now, not
            // here — the reference puts it between the checklist
            // head and the rows.
            VStack(spacing: 0) {
                // Patch 107.2 (F47): the range label flanked by
                // week-stepping chevrons (trailing-view header
                // overload). The forward chevron is muted and
                // disabled on the current week.
                PlatonSectionHeader(title: snap.weekTitle) {
                    // Patch 158 (W4-10): 44pt hit targets — the
                    // chevron glyphs are unchanged; only the
                    // tappable frame grows (was 32pt).
                    HStack(spacing: PlatonLayout.gapRow) {
                        Button { stepWeek(by: -1) } label: {
                            Image(systemName: "chevron.left")
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.accent)
                                // Patch 206 (F233): height capped so
                                // the header row is not inflated by
                                // the 44pt hit frame; width keeps 44.
                                .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Previous week")
                        // Patch 654: the range label is a
                        // real button — tap it to pick any
                        // past day from the calendar.
                        Button { showDayJumpCalendar = true } label: {
                            Text(snap.weekRangeLabel)
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.accent)
                                .frame(minHeight: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Pick a day, showing \(snap.weekRangeLabel)")
                        .popover(isPresented: $showDayJumpCalendar, attachmentAnchor: .point(.bottom), arrowEdge: .top) {
                            DayJumpCalendarPopover(selectedDate: selectedDay) { day in
                                showDayJumpCalendar = false
                                jumpToDay(day)
                            }
                            .presentationCompactAdaptation(.popover)
                            .presentationBackground(PlatonColor.sheetBg)
                        }
                        Button { stepWeek(by: 1) } label: {
                            Image(systemName: "chevron.right")
                                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                                .foregroundStyle(weekOffset == 0 ? PlatonColor.muted : PlatonColor.accent)
                                .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .disabled(weekOffset == 0)
                        .accessibilityLabel("Next week")
                    }
                }
                // Patch 295: 2pt gaps give each day column
                // >=44pt at 375pt wide, so the selected ring
                // (41pt, DayCircle) never overlaps neighbours.
                HStack(spacing: PlatonLayout.space2) {
                    ForEach(snap.weekDays.indices, id: \.self) { dayIndex in
                        let day = snap.weekDays[dayIndex]
                        let state = snap.weekStates[dayIndex]
                        // Patch 654: a real Button, not a tap
                        // gesture. The old stack — press-
                        // highlight drag(0) + onTapGesture +
                        // card day-swipe + tab swipe + scroll
                        // — could eat the tap, so past-week
                        // days looked unpickable (Dec 29:
                        // "no way to pick a day"). A Button
                        // is how Apple builds this; picking
                        // still ticks, re-tap stays silent.
                        Button {
                            if !day.isSameDay(as: selectedDay) {
                                PlatonHaptics.selection()
                            }
                            selectedDay = day
                        } label: {
                            DayCircle(
                                day: day,
                                isSelected: day.isSameDay(as: selectedDay),
                                isToday: day.isSameDay(as: Date()),
                                isDone: state.isDone,
                                isRest: state.isRest,
                                isMissed: state.isMissed,
                                whatLabel: state.whatLabel
                            )
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        // Patch 206 (W4-25): day circles announce
                        // date + state + selection to VoiceOver.
                        .accessibilityLabel(dayAccessibilityLabel(day: day, state: state))
                        .accessibilityAddTraits(day.isSameDay(as: selectedDay) ? [.isSelected] : [])
                    }
                }
            }
        }
        // Patch 569 (Apple handling #6): the week strip
        // pages by swipe, not chevrons only — the whole
        // card tracks the finger on the shared gesture,
        // resisting toward next week while on this week
        // (the forward chevron's cap). Day-circle taps are
        // untouched (the gesture needs 12pt of travel and
        // rejects vertical drags, so page scroll is never
        // fought); the selection carries with the week,
        // exactly as the chevrons carry it.
        .platonDaySwipe(
            canMove: { direction in direction < 0 || weekOffset < 0 },
            onMove: { stepWeek(by: $0) }
        )
    }

    @ViewBuilder
    private func checklistCard(_ snap: DashboardSnapshot) -> some View {
        // Checklist: Weight, Workout, Nutrition
        // (+ Daily check-in while a mesocycle runs and today's
        // is unrecorded, Patch 253; + Weekly check-in when due,
        // Patch 255: on/after the check-in day until recorded
        // for that week — a miss is never gated away).
        // Patch 577 (user, Dec 27, 2026): on a rest day with
        // nothing logged, the Workout row is removed entirely
        // — an empty circle read as a missed task. A workout
        // or activity logged on a rest day still shows its
        // completed row (completed work is never hidden).
        // No Cardio row. The header denominator is
        // still the rendered-row count (Patch 48), so it
        // reads 3 when the check-in row is not rendered.
        PlatonCard {
            VStack(spacing: 0) {
                // Patch 313/314 (user, Dec 18, 2026): the shared
                // header's row is always 44pt with the title
                // centred (the "This week" look), so "Today" /
                // "2 of 4 done" centre identically instead of
                // hugging the card's top corners.
                PlatonSectionHeader(title: snap.checklistTitle, trailing: "\(snap.checklistDoneCount) of \(snap.checklistRowCount) done")
                // Patch 78 (D-07): the `.dash-daybar` sits INSIDE
                // the checklist card, between the head and the
                // rows — link-soft fill, 1px line border, radius
                // 12, padding 9/12, 14pt bottom margin, `.ddl`
                // "Showing {day}" label + Back to today button
                // (reference `renderDashDay` L6426–6428). Hidden
                // when viewing today.
                if !selectedDay.isSameDay(as: Date()) {
                    HStack(spacing: PlatonLayout.gap) {
                        Text("Showing \(selectedDay.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        PlatonBackToTodayButton { selectedDay = Date(); weekOffset = 0 }
                    }
                    .padding(.vertical, PlatonLayout.space9)
                    .padding(.horizontal, PlatonLayout.margin)
                    .background(PlatonColor.linkSoft, in: RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                            .stroke(PlatonColor.line, lineWidth: 1)
                    )
                    .padding(.bottom, PlatonLayout.space14)
                }
                ChecklistRow(
                    title: snap.weightRowTitle,
                    subline: snap.weightRowSubline,
                    isDone: snap.weighedIn,
                    status: checklistStatus(isDone: snap.weighedIn, index: 0),
                    isFirst: true,
                    showsChevron: true
                ) {
                    // The sheet logs the VIEWED day's weight
                    // (Patch 93.3) — the selection is passed in
                    // at presentation and untouched by the save.
                    weighInOpensKeyboard = false
                    showWeighIn = true
                }
                if snap.workoutRowVisible {
                    checklistDivider
                    ChecklistRow(
                        title: "Workout",
                        subline: snap.workoutRowSubline,
                        isDone: snap.workoutDone,
                        status: checklistStatus(isDone: snap.workoutDone, index: 1)
                    ) {
                        // Patch 295: hand the viewed day over,
                        // like Nutrition — a past-day row no
                        // longer just lands on today.
                        NotificationCenter.default.post(
                            name: .platonOpenWorkoutTab, object: selectedDay)
                    }
                }
                checklistDivider
                ChecklistRow(
                    title: "Nutrition",
                    subline: snap.nutritionRowSubline,
                    isDone: snap.nutritionDone,
                    isOverRange: snap.nutritionOverRange,
                    status: checklistStatus(isDone: snap.nutritionDone, index: 2),
                    isLast: !snap.mesocycleDue && !snap.mesocycleDone && !snap.checkInDue
                ) {
                    // Patch 295: hand the VIEWED day to
                    // Nutrition (past-day browsing landed on
                    // today there). MainTabView switches the
                    // tab; NutritionView sets its pager day
                    // from the payload.
                    NotificationCenter.default.post(
                        name: .platonOpenNutritionTab, object: selectedDay)
                }
                if snap.mesocycleDue || snap.mesocycleDone {
                    checklistDivider
                    // Patch 295: done today stays tappable
                    // to edit today's answers (was: row
                    // vanished, no edit path).
                    ChecklistRow(
                        title: "Daily check-in",
                        subline: snap.mesocycleDone
                            ? "Done today · tap to edit"
                            : "Soreness, sleep & effort",
                        isDone: snap.mesocycleDone,
                        status: checklistStatus(isDone: snap.mesocycleDone, index: 3),
                        isLast: !snap.checkInDue
                    ) { showMesocycleCheckIn = true }
                }
                if snap.checkInDue {
                    checklistDivider
                    ChecklistRow(
                        title: "Weekly check-in",
                        subline: "Review your week and adjust calories",
                        isDone: false,
                        status: checklistStatus(isDone: false, index: 4),
                        isLast: true
                    ) {
                        // Patch 254 (user, Dec 15, 2026): open
                        // the check-in flow directly — no
                        // detour through the Progress tab.
                        dashboardPath.append(DashboardPage.weeklyCheckIn)
                    }
                }
            }
        }
    }

    /// 1px divider in the `--line` color between checklist
    /// rows (Patch 59, D18). A `Divider()` keeps the system
    /// separator color; this rectangle is the reference
    /// 1px line-color rule.
    private var checklistDivider: some View {
        Rectangle()
            .fill(PlatonColor.line)
            .frame(height: 1)
    }

    /// Patch 261: everything the root cards render, computed
    /// ONCE per body pass. Before, each card re-read computed
    /// properties that re-scanned history / re-ran the target
    /// chain: checklist done-count + row-count + each row's
    /// done/subline, week title/range/days/states, streak.
    /// The maker evaluates each input once (task days, active
    /// program, selected-day calories/target, due flags) and
    /// derives the rest from those locals. Values identical.
    private struct DashboardSnapshot {
        var streak: Int = 0
        var weekDays: [Date] = []
        var weekStates: [(isDone: Bool, isRest: Bool, isMissed: Bool, whatLabel: String)] = []
        var weekTitle: String = ""
        var weekRangeLabel: String = ""
        var checklistTitle: String = ""
        var checklistDoneCount: Int = 0
        var checklistRowCount: Int = 3
        var weighedIn: Bool = false
        var workoutDone: Bool = false
        /// Patch 577: false only on a rest day with nothing
        /// logged — the Workout row leaves the checklist and
        /// the header denominator with it.
        var workoutRowVisible: Bool = true
        var nutritionDone: Bool = false
        var nutritionOverRange: Bool = false
        var mesocycleDue: Bool = false
        var mesocycleDone: Bool = false
        var checkInDue: Bool = false
        var weightRowTitle: String = ""
        var weightRowSubline: String = ""
        var workoutRowSubline: String = ""
        var nutritionRowSubline: String = ""
        var isEmpty: Bool = false
    }

    private var dashboardSnapshot: DashboardSnapshot {
        // Patch 511: depend on the day tick (see `dayTick`)
        // so every Date()-relative answer below — streak,
        // today ring, missed days, check-in due — refreshes
        // across midnight even when browsing a past day.
        _ = dayTick
        var snap = DashboardSnapshot()
        let taskDays = taskCompletedDays
        let program = activeProgram
        snap.streak = currentStreak(loggedDays: taskDays, today: Date())
        snap.weekDays = weekDays
        // Patch 419 (speed list #6): bucket once — the week
        // strip used to scan all sessions + task days for
        // each of 7 days (plus the selected day again).
        // First session per day wins, as `sessions.first`
        // did; task days normalize through `dayStart`, the
        // same-day comparison Patch 100 M33 required.
        var sessionByDay: [Date: WorkoutSession] = [:]
        for session in sessions {
            // Patch 480: a recorded session outranks an
            // empty one left on the same date.
            if let existing = sessionByDay[session.date.dayStart] {
                if existing.exercises.isEmpty && !session.exercises.isEmpty {
                    sessionByDay[session.date.dayStart] = session
                }
            } else {
                sessionByDay[session.date.dayStart] = session
            }
        }
        let taskDayStarts = Set(taskDays.map { $0.dayStart })
        snap.weekStates = snap.weekDays.map {
            weekDayState(for: $0, taskDayStarts: taskDayStarts, sessionByDay: sessionByDay, program: program)
        }
        snap.weekTitle = weekTitle
        snap.weekRangeLabel = weekRangeLabel
        snap.checklistTitle = checklistTitle
        snap.weighedIn = weighedInSelectedDay
        snap.workoutDone = workoutDoneSelectedDay
        let calories = selectedDayCalories
        snap.nutritionDone = calories > 0
        // Patch 481 (mockup 5C): logged still checks the
        // row, but over the range top (centre + 50) the
        // check turns amber instead of green.
        snap.mesocycleDue = mesocycleCheckInDue
        snap.mesocycleDone = mesocycleCheckInDoneToday
        snap.checkInDue = checkInDue
        snap.checklistDoneCount = [snap.weighedIn, snap.workoutDone, snap.nutritionDone, snap.mesocycleDone]
            .filter { $0 }.count
        snap.checklistRowCount = 3 + ((snap.mesocycleDue || snap.mesocycleDone) ? 1 : 0) + (snap.checkInDue ? 1 : 0)
        snap.weightRowTitle = weightRowTitle
        snap.weightRowSubline = weightRowSubline
        let selectedState = weekDayState(for: selectedDay, taskDayStarts: taskDayStarts, sessionByDay: sessionByDay, program: program)
        snap.workoutRowSubline = workoutRowSubline(state: selectedState, workoutDone: snap.workoutDone)
        // Patch 577: rest + nothing logged removes the row
        // and its slot in the denominator ("3 of 3 done",
        // never "3 of 4" for a day with no workout owed).
        // Rest + logged keeps the completed row and count.
        snap.workoutRowVisible = !selectedState.isRest || snap.workoutDone
        if !snap.workoutRowVisible {
            snap.checklistRowCount -= 1
        }
        let target = calorieTarget
        snap.nutritionOverRange = target.map { calories > $0 + 50 } ?? false
        snap.nutritionRowSubline = nutritionRowSubline(calories: calories, target: target)
        snap.isEmpty = weighIns.isEmpty && foodEntries.isEmpty && sessions.isEmpty
            && activities.isEmpty && hydrationEntries.isEmpty
        return snap
    }

    @ViewBuilder
    private var dashboardContent: some View {
        // Order (Patch 78, D-04): stats → "This week" → empty
        // state (Patch 74 slot, unchanged) → checklist → cycle
        // pill. The reference puts the cycle pill BELOW the
        // checklist card, never above the week strip.
        //
        // Patch 100.8: every section is type-erased with AnyView.
        // The device crash (Dec 6 `bt`: EXC_BAD_ACCESS in
        // swift::SubstGenericParametersFromMetadata::getMetadata,
        // called from SystemScrollViewContainer.adjustedContent)
        // is the Swift runtime recursing through the mangled
        // generic type of this ScrollView's whole content tree
        // until the phone's 1MB main-thread stack is gone — the
        // Simulator's 8MB stack absorbs it, which is why only
        // the phone crashes. Erasing each section bounds every
        // metadata decode to that section alone; rendering and
        // behavior are unchanged.
        // Patch 261: one snapshot per pass (see DashboardSnapshot).
        let snap = dashboardSnapshot
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            AnyView(headerRow)
            AnyView(streakAndDexaRow(snap))
            AnyView(weekViewCard(snap))
            if snap.isEmpty {
                // Patch 100 Delta 3 (beauty #11): avatar form,
                // compact geometry preserved (Dashboard must
                // still fit one screen). Message reworded so the
                // title carries the "no activity" line.
                AnyView(PlatonEmptyState(message: "Start with a weigh-in, a meal, or a workout.", systemImage: "philosopher", compact: true, title: "No activity yet"))
            }
            AnyView(checklistCard(snap))
            // Patch 692: sole vertical slack absorber in
            // this column — no section above may carry
            // maxHeight: .infinity or it will share the
            // fill slack and grow empty (the top cards did).
            AnyView(cycleSection)
        }
    }

    /// Patch 539: the reminder always means TODAY's weigh-in,
    /// whatever day was being browsed, keyboard up.
    private func openWeighInFromReminder() {
        selectedDay = Date()
        followingToday = true
        weekOffset = 0
        weighInOpensKeyboard = true
        showWeighIn = true
    }

    /// Sheet/alert/onAppear/onChange wiring for the Dashboard
    /// root (SH-4): the same modifiers the body used to carry,
    /// applied to the ScrollView content so the body stays a
    /// short expression. Includes the UM-1 reset: selectedDay
    /// returns to today on every onAppear (every tab return),
    /// matching the Progress/Workout/Hydration resets.
    private func dashboardOverlays<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .sheet(isPresented: $showProfileSetup) {
                if let profile { ProfileSetupView(profile: profile, isFirstRun: true) }
            }
            .platonInstantTransition(value: showProfileSetup) // Patch 324
            // First-run program wizard: a SINGLE modal (one sheet
            // per flow). First-run mode is non-dismissible inside
            // the wizard itself (no Cancel, interactive-dismiss-
            // disabled); finishing clears the flag there.
            .sheet(isPresented: $showFirstRunWizard) {
                ProgramSetupWizardView(isFirstRun: true) { _ in }
            }
            .platonInstantTransition(value: showFirstRunWizard) // Patch 324
            // Daily Weigh-in sheet (Patch 78; day-aware Patch
            // 93.3): replaces the system `.alert` log-weight
            // form (D-14). The sheet logs the VIEWED day's
            // weight — `selectedDay` captured at presentation —
            // so a past day's weigh-in saves to that day; the
            // prefill, reminders, and period row live in
            // DailyWeighInSheet below.
            .sheet(isPresented: $showWeighIn) {
                DailyWeighInSheet(
                    // Patch 93.4: the newest entry dated today or
                    // earlier — a future-dated entry (only
                    // creatable before the future-day guard) must
                    // never feed the prefill or the "Last:" line.
                    // Patch 511: bounded by the VIEWED day, not
                    // today — viewing Dec 1 prefilled Dec 24's
                    // weight, and one Save wrote it to Dec 1.
                    // Prefill and "Last:" now come from on or
                    // before the day being weighed in.
                    lastWeighIn: weighIns.first { $0.date.dayStart <= selectedDay.dayStart },
                    day: selectedDay,
                    dayWeighIn: selectedDayWeighIn,
                    profile: profile,
                    cycleState: cycleState,
                    opensKeyboard: weighInOpensKeyboard
                )
                // Patch 348: the detent lives in
                // DailyWeighInSheet, sized to its content —
                // .medium left a tall blank below Save.
                .presentationDragIndicator(.visible)
            }
            .platonInstantTransition(value: showWeighIn) // Patch 324
            // Patch 253: the daily mesocycle check-in — the
            // same sheet/questions the Workout card used to
            // open. Save records today (the row then goes away
            // until tomorrow); the fatigue suggestion derives
            // from today's recorded answers on the Workout
            // tab. Inputs reset on open while today is
            // unrecorded, so yesterday's answers never prefill
            // today's check-in.
            .sheet(isPresented: $showMesocycleCheckIn) {
                FatigueCheckInSheet(resetInputsOnAppear: true, onSave: {
                    mesocycleCheckInDaysRaw = recordingMesocycleCheckIn(raw: mesocycleCheckInDaysRaw, on: Date())
                })
                // Patch 733: sheet over the tab pill.
                .platonPresentedBottomClearanceReset()
            }
            .platonInstantTransition(value: showMesocycleCheckIn) // Patch 324
            // Patch 265: the greeting's own foreground
            // re-check lives in `DashboardGreetingHeader`.
            // Patch 450: NO selected-day reset on foreground
            // return or tab return — leaving the app is not
            // closing it (Dec 22 video: Nutrition on Friday
            // Dec 18 jumped to Today after a trip to the
            // Home screen). The viewed day and week survive
            // backgrounding, tab switches and pops; only a
            // cold launch starts on today, by @State
            // construction. Supersedes Patch 79 (D-25) and
            // the UM-1 tab-return reset below. The one
            // exception is `followingToday`: a strip left ON
            // today follows the calendar across midnight so
            // it never goes stale; a browsed past day/week
            // stays put. An open weigh-in sheet is
            // unaffected either way: it captured its day at
            // presentation (Patch 93.3).
            .onChange(of: selectedDay) {
                followingToday = selectedDay.isSameDay(as: Date())
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                // Patch 511: tick unconditionally so a browsed
                // past day's today-relative answers refresh;
                // only a pager ON today follows to the new day.
                dayTick = Date()
                if followingToday, !selectedDay.isSameDay(as: Date()) {
                    selectedDay = Date()
                    weekOffset = 0
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                dayTick = Date()
                if followingToday, !selectedDay.isSameDay(as: Date()) {
                    selectedDay = Date()
                    weekOffset = 0
                }
            }
            // Patch 539: reminder tap/action lands here —
            // today's weigh-in sheet, keyboard up, instead of
            // the Dashboard one step short. MainTabView has
            // already selected this tab.
            .onReceive(NotificationCenter.default.publisher(for: .platonWeighInReminderOpened)) { _ in
                if WeighInReminderService.consumePendingOpen() {
                    openWeighInFromReminder()
                }
            }
            .onAppear {
                // Patch 304.2: Patch 304.1's desync self-heal
                // (clear the path when root appears non-empty)
                // is REMOVED — it caused the Dec 18, 2026
                // crash. Root onAppear DOES fire while a page
                // is pushed (modal picker presentation/dismissal
                // over the stack re-appears the root), so the
                // clear ran with Settings -> Export still on
                // the stack, and comparing the typed path
                // against the typeless Export element fataled
                // (comparisonTypeMismatch). Never mutate the
                // path from root onAppear. Only sync the tab
                // bar when the stack is genuinely at root.
                if dashboardPath.isEmpty {
                    DispatchQueue.main.async { pushedPage.wrappedValue = false }
                }
                // Patch 450: no day reset here either — tab
                // returns and pops both keep the viewed day
                // and week (see the foreground handler above).
                // First run with no profile data: offer setup once.
                // Patch 44: temporarily disabled (see
                // `setupTemporarilyDisabled` above).
                if !Self.setupTemporarilyDisabled,
                   !setupOffered,
                   let profile, profile.sex == nil, profile.firstName.isEmpty {
                    setupOffered = true
                    showProfileSetup = true
                }
                // First-run program wizard: check on appear, and on
                // change below (flag, setup dismissal, program list).
                updateFirstRunWizard()
                // Patch 539: cold-launch reminder tap — the
                // post can fire before this listener exists,
                // so the pending flag is consumed here too.
                if WeighInReminderService.consumePendingOpen() {
                    openWeighInFromReminder()
                }
            }
            .onChange(of: firstRunNeedsProgram) { _, _ in updateFirstRunWizard() }
            .onChange(of: showProfileSetup) { _, _ in updateFirstRunWizard() }
            .onChange(of: programs.count) { _, _ in updateFirstRunWizard() }
    }

    var body: some View {
        NavigationStack(path: $dashboardPath) {
            dashboardOverlays {
                ScrollViewReader { scrollProxy in
                ScrollView {
                    dashboardContent
                        .padding(.horizontal, PlatonLayout.margin)
                        // Patch 573: large title rests
                        // under the pinned bar (see
                        // `tabRootTopInset`).
                        .padding(.top, PlatonLayout.tabRootTopInset)
                        .padding(.bottom, PlatonLayout.margin)
                        // Patch 211 (user video, Dec 13, 2026): full
                        // bottom clearance, like Workout (Patch 209).
                        // Patch 206 (F170) cut every tab root to the
                        // page margin on the theory that the tab bar's
                        // safe-area inset reserves its height; on
                        // device it does not reach the scroll content,
                        // so the last card on every tab was trapped
                        // behind the floating tab bar.
                        // Patch 733: margin only here — the
                        // shell owns the 106pt clearance
                        // (MainTabView, total 118pt).
                        // Patch 562: re-tap scroll-to-top anchor
                        // (after the padding, like the other
                        // tab roots, so the top margin is kept).
                        .id(PlatonTabRetap.topAnchorID)
                }
                // Patch 573: pinned large-title bar; the
                // philosopher/Settings buttons ride it.
                .platonLargeTitleBar { headerButtons }
                // Patch 562 (Apple-feel #7): re-tapping the
                // Dashboard tab pops this stack to the root,
                // or scrolls the root to the top.
                .platonTabRetap(tag: 2) { reduceMotion in
                    if dashboardPath.isEmpty {
                        PlatonTabRetap.scrollToTop(scrollProxy, reduceMotion: reduceMotion)
                    } else if !PlatonInteractivePopGuard.Center.isActive {
                        // Patch 570 (#10): never pop a guarded
                        // page (targets/profile/check-in) by
                        // re-tap — its Back asks first.
                        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                            dashboardPath = NavigationPath()
                        }
                    }
                }
                }
                .background(PlatonField())
                // Tab-root toolbar (UM-5): no opaque toolbar
                // background — the other four tab roots use the
                // same translucent bar; the opaque sheetBg
                // toolbar belongs to pushed pages via
                // platonPageTitle. Do not apply the pushed-page
                // helper here.
                // Patch 48: no navigation title — the v.126
                // reference has none. The NavigationStack stays.
            }
            .navigationDestination(for: DashboardPage.self) { page in
                dashboardDestination(for: page)
            }
            // Patch 691.6: register Settings detail destination
            // at stack root, not inside pushed Settings page
            // (comparisonTypeMismatch crash opening Export).
            .navigationDestination(for: SettingsDetail.self) { detail in
                SettingsView(initialDetail: detail)
            }
            // Patch 100.7: the tab-bar hide/show write is deferred
            // one runloop turn. Writing `pushedPage` synchronously
            // inside the push transition's own update cycle nests
            // a whole MainTabView re-evaluation inside the
            // transition's layout pass; in Release builds that
            // nesting (together with the incoming page's body
            // evaluation) overflows the main-thread stack when
            // opening Settings. The deferred write lands after
            // the transition's update completes, so the bar
            // still hides while a page is pushed and returns at
            // the root — one frame later at most, invisible.
            .onChange(of: dashboardPath.count) { _, _ in
                DispatchQueue.main.async { pushedPage.wrappedValue = !dashboardPath.isEmpty }
            }
            .onAppear {
                DispatchQueue.main.async { pushedPage.wrappedValue = !dashboardPath.isEmpty }
            }
        }
        .platonInstantTransition(value: dashboardPath.count) // Patch 324
    }

    /// The pushed page for a Dashboard path value (Patch 93.3).
    /// The DEXA detail needs a profile; the tile that links
    /// here only renders when one exists, so the nil branch is
    /// unreachable in practice (empty view, never a crash).
    @ViewBuilder
    private func dashboardDestination(for page: DashboardPage) -> some View {
        switch page {
        case .dexaDetail:
            if let profile { DexaDetailView(profile: profile) }
        case .settings:
            // Patch 100.7: deferred (see DeferredSettingsDestination).
            DeferredSettingsDestination()
        case .philosopher:
            PhilosopherStubView()
        case .cycle:
            CycleTrackingView()
        case .weeklyCheckIn:
            // Patch 254: the rebuilt three-screen flow
            // (Patch 119), pushed bare — it applies its own
            // per-step chrome, exactly as it did from
            // Progress. Inputs identical to the old Progress
            // push (see the flow-inputs computed properties
            // above; `calorieTarget` is the same
            // `PlatonTargets.calorieCenter` call Progress
            // inlined as `currentCalorieCenter`).
            CheckInFlowView(
                profile: profile,
                weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
                weighInDates: weighIns.map(\.date),
                foodEntries: foodEntries,
                estimatedTDEE: estimatedTDEE,
                tdeeUsedBlend: tdeeUsedBlend,
                currentCalorieCenter: calorieTarget,
                recordWeekStart: checkInRecordWeekStart,
                // Patch 255.1: trailing window ends on the
                // due day, even when recorded late.
                windowEndDate: profile.map { checkInDueDate(today: Date(), checkInWeekday: $0.checkInWeekday) },
                // Patch 643: due-week record provenance for
                // the calibration-prior reprice (see above).
                hasRecordForDueWeek: checkInRecordedForDueWeek
            )
        }
    }
}

/// Patch 100.7: the Settings destination, deferred one update
/// cycle. `navigationDestination` evaluates the destination's body
/// inside the push transition's own layout pass; in Release builds
/// evaluating the full Settings body nested inside that pass (with
/// the transition's preference reads and the tab-bar state write)
/// overflows the main-thread stack — the crash that started with
/// Patch 100, phone-only, Simulator-clean. Rendering a trivial
/// placeholder for the transition and swapping in the real page
/// once it has appeared moves the heavy body evaluation into its
/// own update cycle, after the transition completes. No behavior
/// change: the placeholder is never visible in practice (the swap
/// happens in the same appearance pass), the page, back button,
/// and chrome are exactly SettingsView's, and popping/re-pushing
/// builds a fresh destination each time.
private struct DeferredSettingsDestination: View {
    @State private var appeared = false

    var body: some View {
        Group {
            if appeared {
                SettingsView()
            } else {
                // Patch 591: opaque placeholder with the
                // same chrome Settings arrives with, so
                // the push reads as the page arriving,
                // not a blank slab (Dec 27 video).
                VStack(spacing: 0) {
                    PlatonSheetTopBar(title: "Settings", onBack: {}) {
                        EmptyView()
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(PlatonField())
                .toolbar(.hidden, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
            }
        }
        .onAppear { appeared = true }
    }
}

/// Patch 247 (user, Dec 15, 2026): weigh-in entry locks to
/// ONE decimal digit as typed/pasted — "146.214" can no
/// longer be entered. Digits pass, the first decimal point
/// passes, at most one digit after it; extra points/digits
/// are dropped. A leading point gains its zero (".5" →
/// "0.5"). Other characters pass through untouched so the
/// existing invalid-text error state (Patch 206, F195 —
/// comma decimal etc.) still fires instead of silently
/// rewriting the value. Weigh-in field only; no other
/// field's precision changes. Internal (not private) so
/// LogicTests can cover it.
func sanitizeWeighInText(_ text: String) -> String {
    var result = ""
    var seenDot = false
    var fractionDigits = 0
    for char in text {
        if char.isNumber {
            if seenDot {
                guard fractionDigits < 1 else { continue }
                fractionDigits += 1
            }
            result.append(char)
        } else if char == "." {
            guard !seenDot else { continue }
            seenDot = true
            result.append(char)
        } else {
            result.append(char)
        }
    }
    if result.hasPrefix(".") { result = "0" + result }
    return result
}

/// Daily Weigh-in bottom sheet (Patch 78 — reference-spec build,
/// Dec 1, 2026). The picture governs layout/composition; Platón
/// tokens govern colors/type, both themes. The stepper opens
/// prefilled with the most recent logged weight (profile weight
/// when no weigh-in exists yet; "—" when neither exists) and
/// +/− step 0.1 in display units (the reference pop's
/// `step="0.1"`). Saving logs the viewed day's weight
/// (Patch 93.3; before, always today's weight, as the
/// reference pop does). Reminders persist via @AppStorage and are
/// scheduled as daily on-device local notifications by
/// WeighInReminderService (Patch 80, user-confirmed): the toggle
/// asks permission on first switch-on, changing the time
/// reschedules, switching off cancels. Value entry is
/// stepper + direct typing (Patch 100, M48): tapping the
/// weight number opens a decimal-pad field; the steppers
/// keep working alongside. The period row
/// (D-14) shows only when cycle tracking is visible (Female +
/// tracking on, discreet included — reference `cycleVisible()`).
private struct DailyWeighInSheet: View {
    let lastWeighIn: WeighIn?
    /// The day being weighed in (Patch 93.3): the Dashboard's
    /// selected day — today when the sheet opens from today, a
    /// past day when it opens while viewing one. Frozen in
    /// `@State` at first presentation (Patch 93.4): the sheet
    /// content closure re-evaluates from the parent's state,
    /// so a plain `let` would follow a selection change under
    /// an open sheet (the foreground reset to today) and
    /// redirect the save. State survives re-evaluation, so the
    /// day the sheet opened for is the day it saves to.
    @State private var day: Date
    /// The viewed day's existing entry, if any — the upsert
    /// target (Patch 79): saving again for the same day
    /// overwrites this record instead of inserting another one.
    /// Frozen with `day` for the same reason.
    @State private var dayWeighIn: WeighIn?
    let profile: Profile?
    let cycleState: CycleState?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    /// Reminder persistence without a model change (no schema
    /// migration): enabled flag + minutes-since-midnight.
    /// Defaults are assistant-chosen and FLAGGED: reminders OFF,
    /// 7:00 AM — never the picture's 4:35 AM (reference-app
    /// display, not the user's data).
    @AppStorage("platon.weighInReminderEnabled") private var reminderEnabled = false
    @AppStorage("platon.weighInReminderMinutes") private var reminderMinutes = 420

    /// Display-unit weight (nil = nothing to prefill).
    @State private var weight: Double?
    /// Patch 511: the prefill as first shown (display units)
    /// and its exact stored-lbs source. An untouched Save
    /// must not rewrite the day's entry through the
    /// display-unit round-trip (142.5 lb → 64.6 kg →
    /// 142.4 lb stored); see `saveWeight`.
    private let initialWeight: Double?
    private let initialPrefillLbs: Double?
    /// Patch 100 (M48): direct numeric entry state. The
    /// number is a label until tapped; tapping swaps in the
    /// decimal-pad field below, seeded with the current
    /// value. Steppers stay live alongside.
    @State private var isEditingWeight = false
    @State private var typedWeightText = ""
    @FocusState private var weightFieldFocused: Bool
    /// Patch 734: last focus change, for the tap-outside
    /// guard below (the live-workout Patch 715 pattern).
    @State private var weightFocusChangedAt = Date.distantPast
    /// Patch 100 (M38): true when the system notification
    /// authorization is denied, so the sheet can explain
    /// instead of silently doing nothing on toggle-on.
    @State private var notificationsDenied = false
    @State private var periodLoggedForDay: Bool
    @State private var showTimePicker = false
    /// Patch 295 (save-failure class): this sheet saves with
    /// `platonSave()` + a LOCAL alert — the MainTabView alert
    /// sits behind this sheet, and dismissing anyway lost
    /// the typed weight with no visible reason.
    @State private var showSaveFailed = false
    @State private var showRemovePeriodConfirm = false

    init(lastWeighIn: WeighIn?, day: Date, dayWeighIn: WeighIn?, profile: Profile?, cycleState: CycleState?, opensKeyboard: Bool = false) {
        self.lastWeighIn = lastWeighIn
        _day = State(initialValue: day)
        _dayWeighIn = State(initialValue: dayWeighIn)
        self.profile = profile
        self.cycleState = cycleState
        // Prefill (spec Part B, Patch 93.4): the VIEWED day's
        // own entry first, else the most recent logged weight,
        // else the profile weight, else nil. The viewed day's
        // entry must win: prefilling the newest weight while
        // viewing an older day showed the wrong value, and
        // saving silently overwrote the older day with it.
        // Converted to display units, rounded to 1 decimal like
        // the reference pop.
        let isKg = profile?.unitsWeight == .kilograms
        let prefillLbs = dayWeighIn?.weightLbs ?? lastWeighIn?.weightLbs ?? profile?.weightLbs
        let prefill = prefillLbs.map { Self.roundToTenth(isKg ? lbsToKg($0) : $0) }
        _weight = State(initialValue: prefill)
        // Patch 539: opened from the reminder, the sheet
        // starts in direct entry (seeded like a tap on the
        // number) so the keyboard is already up; the field's
        // onAppear asserts focus as it renders.
        _isEditingWeight = State(initialValue: opensKeyboard)
        _typedWeightText = State(initialValue: opensKeyboard
            ? (prefill.map { String(format: "%.1f", $0) } ?? "")
            : "")
        initialWeight = prefill
        initialPrefillLbs = prefillLbs
        _periodLoggedForDay = State(initialValue: cycleState?.periodStarts.contains { $0.isSameDay(as: day) } ?? false)
    }

    private static func roundToTenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private var isKg: Bool { profile?.unitsWeight == .kilograms }

    /// Reference `wUnit()`: "lbs"/"kg".
    private var unitLabel: String { isKg ? "kg" : "lbs" }

    /// Sheet heading (Patch 93.3): "Enter today's weight"
    /// on today, the viewed day named otherwise.
    private var headingText: String {
        day.isSameDay(as: Date())
            ? "Enter today's weight"
            : "Enter Weight for \(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
    }

    /// "today" / "yesterday" / "Mon, Dec 1" for the period
    /// label (Patch 93.3): the row belongs to the viewed day.
    private var dayLabel: String {
        if day.isSameDay(as: Date()) { return "today" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()),
           day.isSameDay(as: yesterday) { return "yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private var weightText: String {
        guard let weight else { return "—" }
        return String(format: "%.1f", weight)
    }

    /// Stored-unit value, rounded to 1 decimal; nil when empty.
    private var weightLbs: Double? {
        guard let weight else { return nil }
        return Self.roundToTenth(isKg ? kgToLbs(weight) : weight)
    }

    /// Patch 104.2: the typed text parsed exactly the way
    /// `commitTypedWeight()` parses it — trimmed, finite,
    /// clamped at 0, rounded to 1 decimal, converted to
    /// stored lbs — so `canSave` can judge the pending value
    /// while it is still being typed. Nil for empty or
    /// unparseable text, in which case the committed value
    /// stands (the same rule commit applies).
    private var pendingWeightLbs: Double? {
        let trimmed = typedWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value.isFinite else { return nil }
        let display = Self.roundToTenth(max(0, value))
        return Self.roundToTenth(isKg ? kgToLbs(display) : display)
    }

    /// Reference save guard: 50–600 lbs stored (pop min/max).
    /// Future days can never save (Patch 93.4): the week strip
    /// lets a future day be selected, but a weigh-in dated
    /// ahead would fill its circle green and corrupt the
    /// "Last:" line and the cycle phase.
    private var isFutureDay: Bool { day.dayStart > Date().dayStart }

    /// Patch 206 (F195): non-empty typed text the parser rejects
    /// (comma decimal, double dots) is an ERROR state — Save
    /// disables and the sheet says so. It must never silently
    /// save the prefilled previous value for that day.
    private var typedWeightInvalid: Bool {
        guard isEditingWeight else { return false }
        let trimmed = typedWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && pendingWeightLbs == nil
    }

    private var canSave: Bool {
        guard !isFutureDay, !typedWeightInvalid else { return false }
        // Patch 104.2: while editing, the pending typed value
        // decides when it parses; otherwise the committed
        // value stands — exactly the commit rule, so Save
        // activates as a valid number is typed instead of
        // waiting for focus loss.
        let lbs = (isEditingWeight ? pendingWeightLbs : nil) ?? weightLbs
        guard let lbs else { return false }
        return (50...600).contains(lbs)
    }

    private var lastLine: String {
        guard let last = lastWeighIn else { return "No weigh-ins yet" }
        return "Last: \(formatWeight(last.weightLbs)) • \(relativeDayTime(last.date))"
    }

    private func formatWeight(_ lbs: Double) -> String {
        let value = isKg ? lbsToKg(lbs) : lbs
        return String(format: "%.1f", value) + " " + unitLabel
    }

    private func relativeDayTime(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if date.isSameDay(as: Date()) { return "Today at \(time)" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()),
           date.isSameDay(as: yesterday) { return "Yesterday at \(time)" }
        return "\(date.formatted(date: .abbreviated, time: .omitted)) at \(time)"
    }

    private var cycleVisible: Bool {
        profile?.sex == .female && profile?.cycleTrackingEnabled == true
    }

    private var reminderDate: Date {
        Calendar.current.date(bySettingHour: reminderMinutes / 60, minute: reminderMinutes % 60, second: 0, of: Date()) ?? Date()
    }

    private var reminderTimeString: String {
        reminderDate.formatted(date: .omitted, time: .shortened)
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { reminderDate },
            set: { newValue in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                reminderMinutes = (comps.hour ?? 7) * 60 + (comps.minute ?? 0)
            }
        )
    }

    /// Reminder toggle (Patch 80): switching ON asks permission
    /// first and the stored value is set only from the result, so
    /// a denial leaves the toggle off with no visible flip-flop
    /// (the system prompt is modal, so the toggle cannot be
    /// re-tapped while it is up). Switching OFF cancels at once.
    /// Patch 100 (M38): when the system authorization is denied,
    /// `sync` returns false with no prompt, and the toggle ends
    /// OFF with the denied note shown (see
    /// `deniedRemindersNote`) instead of silently nothing. A
    /// fresh prompt denial (M39) lands in the same denied state,
    /// so the same note shows; the M39 requirements — switch
    /// back off, no reminder set — are unchanged. Authorization
    /// is never requested repeatedly: only the settings state
    /// is read after a failed sync.
    private var reminderToggleBinding: Binding<Bool> {
        Binding(
            get: { reminderEnabled },
            set: { newValue in
                guard newValue != reminderEnabled else { return }
                if newValue {
                    Task { @MainActor in
                        let scheduled = await WeighInReminderService.sync(
                            enabled: true,
                            minutes: reminderMinutes,
                            requestPermissionIfNeeded: true
                        )
                        reminderEnabled = scheduled
                        // Patch 100.2: `await` cannot sit to the
                        // right of `&&`. Hoist it into its own
                        // statement, keeping the short-circuit:
                        // when scheduling succeeded, the denied
                        // check never runs and the flag is false.
                        if scheduled {
                            notificationsDenied = false
                        } else {
                            notificationsDenied = await WeighInReminderService.notificationsDenied()
                        }
                    }
                } else {
                    reminderEnabled = false
                    notificationsDenied = false
                    WeighInReminderService.cancelReminder()
                }
            }
        )
    }

    /// Patch 100 (M38): refresh the denied-state flag from the
    /// system settings. Read-only — never prompts. Covers the
    /// reassert path: if the user revoked notifications in
    /// Settings after the reminder was stored ON, the stored
    /// flag is flipped off by `reassertFromStoredValues` and
    /// this check surfaces the explanation when the sheet
    /// next opens or returns to the foreground.
    private func refreshNotificationDeniedState() {
        Task { @MainActor in
            notificationsDenied = await WeighInReminderService.notificationsDenied()
        }
    }

    /// Patch 100 (M38): opens the app's page in iPhone
    /// Settings, where notifications can be re-enabled.
    private func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Patch 100 (M48): begin direct entry, seeding the
    /// field with the current value (empty when nothing is
    /// set). Focus is re-asserted by the field's onAppear
    /// once it renders.
    private func beginEditingWeight() {
        typedWeightText = weight.map { String(format: "%.1f", $0) } ?? ""
        isEditingWeight = true
    }

    /// Patch 100 (M48): commit typed text into `weight`,
    /// rounded to 1 decimal in display units. Empty or
    /// unparseable text restores the previous value instead
    /// of inventing one; the 50–600 lb save range stays
    /// enforced by `canSave`/`saveWeight`, not here, so a
    /// typed value outside it simply cannot save yet. The
    /// lower end is clamped at 0 as a display guard, matching
    /// `stepWeight`. Idempotent: a second call after the
    /// edit ends is a no-op.
    /// Returns false when the typed text is unparseable
    /// (Patch 206, F195): editing stays open with the error
    /// shown, and callers (steppers, Save) must not proceed on
    /// the previous value. Empty text still restores the
    /// previous value, as before.
    @discardableResult
    private func commitTypedWeight() -> Bool {
        guard isEditingWeight else { return true }
        let trimmed = typedWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            isEditingWeight = false
            weightFieldFocused = false
            return true
        }
        guard let value = Double(trimmed), value.isFinite else { return false }
        weight = Self.roundToTenth(max(0, value))
        isEditingWeight = false
        weightFieldFocused = false
        return true
    }

    private func stepWeight(by delta: Double) {
        // Patch 100 (M48): a stepper tap commits any pending
        // typed text first, so stepping never discards an
        // edit. From empty, stepping starts at 0 and Save
        // stays disabled until the value reaches the valid
        // range. Lower end clamped at 0 as a display guard,
        // not a value choice.
        guard commitTypedWeight() else { return }
        weight = Self.roundToTenth(max(0, (weight ?? 0) + delta))
    }

    /// Patch 359: after a weigh-in save/delete, the stored
    /// profile weight re-pulls the rolling 7-day trend, so
    /// "current weight" updates from weigh-ins and is never
    /// typed. Runs before the checked save, so a failed save
    /// rolls the weigh-in and the profile weight back together.
    /// No trend (no past weigh-ins left), no write.
    private func syncStoredWeightToTrend() {
        guard let profile else { return }
        let all = (try? modelContext.fetch(FetchDescriptor<WeighIn>())) ?? []
        guard let trend = Platon.currentTrendWeight(
            weighIns: all.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        ) else { return }
        profile.weightLbs = trend
    }

    private func saveWeight() {
        // Patch 100 (M48): Save commits pending typed text
        // first, so a typed value saves even if the keyboard
        // is still up and focus never left the field.
        guard commitTypedWeight() else { return }
        guard !isFutureDay, let lbs = weightLbs, (50...600).contains(lbs) else { return }
        let periodStarted = periodLoggedForDay
            || (cycleState?.periodStarts.contains { $0.isSameDay(as: day) } ?? false)
        // Patch 511: dirty check. Stepping away and back, or
        // retyping the same value, is clean again — only a
        // different display value counts as an edit.
        let isDirty = weight != initialWeight
        if !isDirty, let existing = dayWeighIn, existing.date.isSameDay(as: day) {
            // Untouched Save on a day that already has an
            // entry writes NOTHING to the weight: the old
            // path converted the rounded display prefill
            // back to lbs, so a kg user's 142.5 lb silently
            // became 142.4 lb. The one thing an untouched
            // Save may still sync is the period flag (the
            // period row saves CycleState immediately, but
            // the entry's flag only lands here).
            if periodStarted && !existing.periodStarted {
                existing.periodStarted = true
                guard modelContext.platonSave() else {
                    showSaveFailed = true
                    return
                }
            }
            dismiss()
            return
        }
        // Untouched Save on a day with NO entry still logs
        // the prefill (the quick re-log), but at its exact
        // source lbs — never the display-unit round-trip.
        let saveLbs = isDirty ? lbs : (initialPrefillLbs ?? lbs)
        guard (50...600).contains(saveLbs) else { return }
        // Patch 79 (upsert rule, user decision) + Patch 93.3:
        // one entry per day — saving again for the VIEWED day
        // overwrites that day's entry with the most recent value
        // instead of inserting another record. Before 93.3 the
        // save always wrote today's date, so opening the sheet
        // while viewing a past day overwrote TODAY and left the
        // viewed day empty (circle stayed salmon, checklist
        // stayed open). An already-true periodStarted is
        // preserved (OR — proposed + flagged). `day` was
        // captured at presentation, so the sheet staying open
        // across midnight still saves to the day it opened for.
        if let existing = dayWeighIn, existing.date.isSameDay(as: day) {
            existing.weightLbs = saveLbs
            existing.periodStarted = existing.periodStarted || periodStarted
        } else {
            modelContext.insert(WeighIn(date: day, weightLbs: saveLbs, periodStarted: periodStarted))
        }
        syncStoredWeightToTrend()
        guard modelContext.platonSave() else {
            showSaveFailed = true
            return
        }
        dismiss()
    }

    /// Patch 295: delete this day's weigh-in (there was no
    /// delete path — a mistyped weight could only be
    /// overwritten, never removed). Patch 558 (Apple-feel
    /// #3): immediate, no confirmation — the sheet dismisses
    /// as part of the delete, revealing the shared Undo pill
    /// for five seconds. The snapshot is every stored field,
    /// captured BEFORE the delete; Undo re-inserts those
    /// exact values and re-syncs the stored profile weight
    /// to the trend, mirroring the delete. A failed save
    /// keeps the sheet, says so locally, and offers no pill.
    private func deleteWeighIn() {
        guard let existing = dayWeighIn, existing.date.isSameDay(as: day) else { return }
        let context = modelContext
        let profile = profile
        let date = existing.date
        let weightLbs = existing.weightLbs
        let periodStarted = existing.periodStarted
        modelContext.delete(existing)
        syncStoredWeightToTrend()
        guard modelContext.platonSave() else {
            showSaveFailed = true
            return
        }
        dayWeighIn = nil
        dismiss()
        PlatonUndoCenter.shared.show(message: "Deleted weigh-in") {
            context.insert(WeighIn(date: date, weightLbs: weightLbs, periodStarted: periodStarted))
            // Patch 359 mirror: the stored profile weight
            // re-pulls the rolling trend with the restored
            // weigh-in counted, before the checked save, so a
            // failure rolls both back together.
            if let profile {
                let all = (try? context.fetch(FetchDescriptor<WeighIn>())) ?? []
                if let trend = Platon.currentTrendWeight(
                    weighIns: all.map { (date: $0.date, weightLbs: $0.weightLbs) },
                    endDate: Date(),
                    days: 7
                ) {
                    profile.weightLbs = trend
                }
            }
            return context.platonSaveChecked()
        }
    }

    /// Period logging mirrors `logCycleStartToday`
    /// (SettingsView): append the viewed day's day-start to
    /// the existing CycleState, or insert one; idempotent.
    /// Patch 93.3: the viewed day, not always today — the
    /// sheet can now save a past day's weigh-in, and its
    /// period row belongs to that day.
    private func logPeriodStart() {
        guard !isFutureDay else { return }
        let start = day.dayStart
        let state: CycleState
        if let existing = cycleState {
            state = existing
        } else {
            state = CycleState()
            modelContext.insert(state)
        }
        var starts = state.periodStarts
        if !starts.contains(where: { $0.isSameDay(as: start) }) {
            starts.append(start)
        }
        state.periodStarts = starts
        guard modelContext.platonSave() else {
            showSaveFailed = true
            return
        }
        periodLoggedForDay = true
    }

    /// Patch 295: undo a period log for this day (it was
    /// irreversible from here). Removes the CycleState start
    /// for the day and clears the weigh-in's flag; confirmed
    /// in the body, local alert on save failure.
    private func removePeriodStart() {
        if let cycleState {
            cycleState.periodStarts = cycleState.periodStarts.filter { !$0.isSameDay(as: day) }
        }
        if let existing = dayWeighIn, existing.date.isSameDay(as: day) {
            existing.periodStarted = false
        }
        guard modelContext.platonSave() else {
            showSaveFailed = true
            return
        }
        periodLoggedForDay = false
    }

    /// Patch 348: content-sized sheet height (see the
    /// detent in `body`). Fixed type tokens make the row
    /// heights predictable; estimates err a few points
    /// tall so text never clips. Patch 348.2: base
    /// restored to 335pt — the card size was perfect;
    /// only the content moves down, via top padding in
    /// `body` (user, Dec 20, 2026: "all the content,
    /// the size of the card is perfect").
    private var sheetHeight: CGFloat {
        var height: CGFloat = 335
        if isFutureDay { height += 26 }
        if typedWeightInvalid { height += 41 }
        if notificationsDenied { height += 89 }
        if dayWeighIn != nil { height += 55 }
        if cycleVisible { height += 55 }
        return height
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space11) {
            header
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
            Text(headingText)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
            if isFutureDay {
                Text("Weigh-ins can't be logged for future days.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            stepperField
            if typedWeightInvalid {
                PlatonInlineError(message: "That weight can't be read — type it like 142.5, with a dot for decimals.")
            }
            remindersRow
            // Patch 100 (M38): the denied note appears under
            // the reminder row when the system authorization is
            // denied; it animates on the shared spring
            // (beauty #1) and uses only existing tokens
            // (beauty #13, no new colors).
            if notificationsDenied {
                deniedRemindersNote
            }
            saveButton
            if dayWeighIn != nil {
                Button("Remove weigh-in", role: .destructive) {
                    deleteWeighIn()
                }
                .tint(PlatonColor.danger) // Patch 728: icon/ink red, not global volt
                .platonFont(PlatonType.sub, weight: .semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            if cycleVisible {
                periodRow
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 348.2: content sits a few points lower
        // inside the same-sized card (extra top padding;
        // the trailing Spacer absorbs it at the bottom).
        // Patch 538: that extra is now the shared
        // sheet-header clearance (18 -> 20, Spacer absorbs).
        .padding(.top, PlatonLayout.sheetHeaderTop)
        .padding(.bottom, PlatonLayout.margin)
        // Patch 348: sheet height fits the content instead
        // of the fixed .medium detent, which left a large
        // blank below Save (user, Dec 20, 2026: "too much
        // blank space... make it lower"). Base covers
        // header, heading, stepper, reminders, Save, gaps,
        // padding, and the bottom safe area; each extra row
        // that can appear adds its own height so nothing
        // clips when it shows.
        .presentationDetents([.height(sheetHeight)])
        // Patch 566 (#14): partial detent, so the grabber
        // shows — same rule as every other partial sheet.
        .presentationDragIndicator(.visible)
        .presentationBackground(PlatonColor.sheetBg)
        // Patch 734: no scroll view in this fixed-height
        // sheet, so interactive swipe-down has nothing to
        // ride — a tap outside the field drops the decimal
        // pad instead (Patch 715 pattern). The tap is
        // SIMULTANEOUS: steppers, Save, the reminder toggle
        // and period row all keep working, and every one of
        // them already commits typed text first, so the
        // resign (which commits via the field's onChange)
        // is idempotent in either order. The 0.3s guard
        // keeps the tap INTO the field from resigning it:
        // focus lands on touch-down, this tap fires on
        // touch-up. No Done pill (Patch 602 stands).
        .simultaneousGesture(
            TapGesture().onEnded {
                guard weightFieldFocused,
                      Date().timeIntervalSince(weightFocusChangedAt) > 0.3
                else { return }
                weightFieldFocused = false
            }
        )
        .onChange(of: weightFieldFocused) { _, _ in
            weightFocusChangedAt = Date()
        }
        .animation(PlatonMotion.spring, value: notificationsDenied)
        // Patch 100 (M38): the denied state is checked when
        // the sheet opens and on every foreground return, so
        // a revocation made in Settings while the sheet was
        // open is reflected instead of silently dead. Never
        // prompts from here.
        .onAppear { refreshNotificationDeniedState() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            refreshNotificationDeniedState()
        }
        // Patch 80: a time change while reminders are on
        // reschedules the daily notification. No permission
        // request from here: if permission is gone, the toggle
        // flips off so the UI stops claiming a reminder exists.
        .onChange(of: reminderMinutes) { _, _ in
            guard reminderEnabled else { return }
            Task { @MainActor in
                let scheduled = await WeighInReminderService.sync(
                    enabled: true,
                    minutes: reminderMinutes,
                    requestPermissionIfNeeded: false
                )
                // Patch 100 (M38): a failed reschedule with
                // denied authorization surfaces the note, the
                // same as the toggle-on path.
                if !scheduled {
                    reminderEnabled = false
                    notificationsDenied = await WeighInReminderService.notificationsDenied()
                }
            }
        }
        .sheet(isPresented: $showTimePicker) {
            timePickerSheet
        }
        .platonInstantTransition(value: showTimePicker) // Patch 324
        // Patch 295: local save-failure alert (see
        // `showSaveFailed`) + the period-log confirmation
        // (Patch 558: weigh-in removal is immediate + Undo;
        // the period log stays in this sheet, where the undo
        // pill would be hidden, so it keeps its red confirm).
        // Patch 565: non-modal banner inside the sheet,
        // not a modal alert — retry without dismissing.
        .overlay(alignment: .top) {
            if showSaveFailed {
                PlatonFeedbackBanner(
                    message: "Couldn't save — your change was undone. Please try again."
                ) { showSaveFailed = false }
                .padding(.top, PlatonLayout.gap)
            }
        }
        // Patch 728: on an overlay dialog host with the
        // scoped accent tint — Cancel reads Apple's
        // blue; tinting the page would re-tint
        // everything under it.
        .overlay {
            Color.clear.platonDialogHost()
                .tint(PlatonColor.accent)
                .confirmationDialog("Remove period log?", isPresented: $showRemovePeriodConfirm, titleVisibility: .visible) {
                    Button("Remove period log", role: .destructive) { removePeriodStart() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The period start logged for \(dayLabel) will be removed.")
                }
        }
        // Patch 602: no Done pill while typing (Apple
        // way). The typed weight commits on focus loss,
        // Save, and steppers — verified in code, as
        // before; swipe the keyboard down to commit.
    }

    private var header: some View {
        HStack(alignment: .top, spacing: PlatonLayout.gap) {
            Image(systemName: "scalemass")
                .platonFont(PlatonType.display)
                .foregroundStyle(PlatonColor.accent)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                Text("Daily Weigh-in")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                Text(lastLine)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            Spacer()
            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
    }

    private var stepperField: some View {
        HStack(spacing: 0) {
            PlatonRepeatButton(action: { stepWeight(by: -0.1) }) {
                Image(systemName: "minus")
                    .platonFont(PlatonType.title2, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Decrease weight")
            Spacer()
            // Patch 100 (M48): tapping the number opens
            // direct numeric entry (decimal keyboard, 1-decimal
            // rounding on commit). The field commits when focus
            // leaves it, when Done is tapped, when a stepper is
            // tapped, and when Save is tapped — no single exit
            // path is load-bearing. Numbers stay tabular
            // (beauty #8); both states keep a 44pt target
            // (beauty #10); the swap animates on the shared
            // spring (beauty #1).
            if isEditingWeight {
                TextField("Weight", text: $typedWeightText)
                    .platonFont(PlatonType.hero, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.text)
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .focused($weightFieldFocused)
                    // Patch 100.2: there is no frame(width:minHeight:)
                    // overload — width and minimum height are
                    // separate frame calls.
                    .frame(width: 150)
                    .frame(minHeight: 44)
                    .onAppear { weightFieldFocused = true }
                    // Patch 247: one decimal digit max, enforced
                    // as typed/pasted (see sanitizeWeighInText).
                    .onChange(of: typedWeightText) { _, newValue in
                        let sanitized = sanitizeWeighInText(newValue)
                        if sanitized != newValue { typedWeightText = sanitized }
                    }
                    .onChange(of: weightFieldFocused) { _, focused in
                        if !focused { commitTypedWeight() }
                    }
                    // Patch 295/602: no keyboard Done toolbar
                    // and no Done pill (Apple way) — focus
                    // loss above commits the typed weight.
                    .accessibilityLabel("Weight, type a value in \(unitLabel)")
            } else {
                Button(action: { withAnimation(PlatonMotion.spring) { beginEditingWeight() } }) {
                    HStack(alignment: .firstTextBaseline, spacing: PlatonLayout.space4) {
                        Text(weightText)
                            .platonFont(PlatonType.hero, weight: .bold)
                            .monospacedDigit()
                            // Patch 100 Delta 3 (beauty #2): the
                            // weigh-in number glides to its new
                            // value on the shared spring instead
                            // of snapping (steppers and typed
                            // commits both flow through `lbs`).
                            .platonRollingNumber(value: weight ?? 0)
                            .foregroundStyle(PlatonColor.text)
                        Text(unitLabel)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Weight \(weightText) \(unitLabel). Tap to type a value.")
            }
            Spacer()
            PlatonRepeatButton(action: { stepWeight(by: 0.1) }) {
                Image(systemName: "plus")
                    .platonFont(PlatonType.title2, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Increase weight")
        }
        .padding(.horizontal, PlatonLayout.space8)
        .padding(.vertical, PlatonLayout.space10)
        .background(PlatonColor.surface2, in: RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
    }

    private var remindersRow: some View {
        HStack(spacing: PlatonLayout.space4) {
            // Patch 567 (#3): the label flips the switch;
            // Edit keeps its own tap.
            Button {
                // Patch 572: the label tap ticks here; the
                // switch itself keeps Apple's own haptic.
                // The old sensoryFeedback on the switch
                // stacked a second tick on top of it.
                PlatonHaptics.selection()
                reminderToggleBinding.wrappedValue.toggle()
            } label: {
                Text("Daily reminders • \(reminderTimeString)")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            Button("Edit") { showTimePicker = true }
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            Spacer()
            Toggle("", isOn: reminderToggleBinding)
                .labelsHidden()
                // Patch 206 (F226): the one switch look.
                .platonMesoSwitch()
                .accessibilityLabel("Daily reminders")
        }
    }

    /// Patch 100 (M38): the denied-state note. The switch
    /// ends OFF (the toggle binding sets it from the failed
    /// `sync` result); this explains why and offers the way
    /// back. Existing tokens only — muted explainer text,
    /// accent action (beauty #13); the button clears the 44pt
    /// minimum (beauty #10).
    private var deniedRemindersNote: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space4) {
            Text("Reminders are turned off in iPhone Settings, so the daily weigh-in reminder can't be scheduled.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
            Button("Open iPhone Settings") { openNotificationSettings() }
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel("Open iPhone Settings to turn notifications on")
        }
    }

    private var saveButton: some View {
        Button("Save weight") { saveWeight() }
            .platonFont(PlatonType.body, weight: .bold)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
            // Patch 572: one disabled dim (the style's),
            // not the style's plus an explicit opacity.
            .buttonStyle(PlatonPressOpacityStyle())
            .disabled(!canSave)
    }

    private var periodRow: some View {
        // Patch 295: a logged period can be removed again
        // (confirmed) — it was irreversible from this sheet.
        Button(periodLoggedForDay ? "Period logged for \(dayLabel) ✓ · Remove" : "Period started? → Log it") {
            if periodLoggedForDay {
                showRemovePeriodConfirm = true
            } else {
                logPeriodStart()
            }
        }
        .platonFont(PlatonType.sub, weight: .semibold)
        .foregroundStyle(periodLoggedForDay ? PlatonColor.volt : PlatonColor.accent)
        .frame(maxWidth: .infinity, minHeight: 44)
        .disabled(isFutureDay)
    }

    private var timePickerSheet: some View {
        VStack(spacing: PlatonLayout.space11) {
            Text("Reminder time")
                .platonFont(PlatonType.title3, weight: .bold)
                .foregroundStyle(PlatonColor.text)
            DatePicker("", selection: timeBinding, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
            Button("Done") { showTimePicker = false }
                .platonFont(PlatonType.body, weight: .bold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(PlatonGradient.primaryButton)
                .foregroundStyle(PlatonColor.buttonInk)
                .clipShape(Capsule())
        }
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 538: sheet title clears the corner/grabber.
        .padding(.top, PlatonLayout.sheetHeaderTop)
        .padding(.bottom, PlatonLayout.margin)
        .presentationDetents([.fraction(0.4)])
        .presentationBackground(PlatonColor.sheetBg)
        .presentationDragIndicator(.visible) // Patch 566 (#14): partial detent shows the grabber
    }
}

private struct DayCircle: View {
    var day: Date
    var isSelected: Bool
    var isToday: Bool
    var isDone: Bool
    var isRest: Bool
    var isMissed: Bool
    var whatLabel: String

    var body: some View {
        // Patch 59 (D08–D13): the `.day` column — gap 7,
        // padding 6 top / 2 bottom. Patch 295: ball 36×36
        // with a 41pt selected ring — the old 40pt ball /
        // 46.5pt ring overlapped neighbouring columns at
        // 375pt wide (column ≈44.7pt with the 2pt gaps).
        // The column stays flexible (`maxWidth: .infinity`)
        // and the whole column is the tap target.
        VStack(spacing: PlatonLayout.space7) {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .textCase(.uppercase)
                .platonFont(PlatonType.caption, weight: .semibold)
                .tracking(PlatonType.trackingCaption)
                // D10/D11: selected → link; today (when not
                // selected) → volt; otherwise faint.
                .foregroundStyle(dowColor)
            ZStack {
                Circle()
                    .fill(ballFill)
                // Patch 645 (supersedes D08 ring-only): a
                // DONE today reads exactly like a done past
                // day — volt ring + voltSoftStrong fill +
                // volt number. Only a not-yet-done today
                // stays ring-only (accent 2pt ring + accent
                // number, clear fill). The blue outer ring
                // below still means "selected".
                if isToday {
                    Circle()
                        .stroke(isDone ? PlatonColor.volt : PlatonColor.accent, lineWidth: 2)
                }
                // D10: selected double-ring — 2pt bg gap +
                // link ring out to 4.5pt from the ball edge
                // (SwiftUI has no spread shadow; two stroked
                // circles approximate the box-shadow). Patch 78
                // (D-20): exact frames — 42pt bg-gap circle,
                // 46.5pt link circle (reference L1502).
                if isSelected {
                    Circle()
                        // Patch 443: gap ring in the card's surface
                        // colour, not page bg (mismatched halo).
                        .stroke(PlatonColor.surface, lineWidth: 2)
                        .frame(width: 38, height: 38)
                    Circle()
                        .stroke(PlatonColor.accent, lineWidth: 2.5)
                        .frame(width: 41, height: 41)
                }
                Text(day, format: .dateTime.day())
                    .platonFont(PlatonType.body, weight: isToday ? .bold : .semibold, monospacedDigit: true)
                    .foregroundStyle(ballTextColor)
            }
            .frame(width: 36, height: 36)
        }
        .padding(.top, PlatonLayout.space6)
        .padding(.bottom, PlatonLayout.space2)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var dowColor: Color {
        if isSelected { return PlatonColor.accent }
        if isToday { return PlatonColor.volt }
        return PlatonColor.muted
    }

    private var ballFill: Color {
        // Patch 93.2: DONE beats REST — a completed rest day
        // fills green, exactly like a completed
        // training day. Patch 645: DONE also beats today —
        // a done today fills green like a done past day;
        // only a not-yet-done today stays ring-only (clear).
        // Item 5: a MISSED day (past,
        // nothing completed) fills salmon (`deleteFill`, the
        // same #ff8a73 as the Delete fills — second meaning
        // approved by the user Dec 2, 2026; see fix log).
        // Patch 106 (F33): rest days read exactly like plain
        // days — neither done nor missed fills surface-2,
        // whether rest or not.
        // Patch 93.3: the done fill rises from 16% to 32% —
        // the user found 16% too pale next to the solid
        // salmon, and asked for the green to be brought up
        // (not the salmon lightened: `deleteFill` is the
        // shared Delete fill and must not change). Strip-local
        // only: the Workout day cards keep their 16% fill.
        if isDone { return PlatonColor.voltSoftStrong }
        if isToday { return Color.clear }
        if isMissed { return PlatonColor.deleteFill }
        return PlatonColor.surface2
    }

    private var ballTextColor: Color {
        // Patch 106 (F33): rest status never changes the
        // numeral — only done/missed/today do.
        // Item 5: a missed day's numeral takes `deleteInk`
        // — the same pairing as the swipe Delete button
        // (Patch 561: navy on the salmon, 6.33:1; white
        // was 2.30:1. Deliberately NOT `buttonInk`: it
        // flips with the theme, the salmon does not).
        // Checked before rest: a missed rest day needs
        // the delete ink, not faint. Missed can never coincide
        // with today or done, so the order against those two
        // is unreachable either way.
        if isMissed { return PlatonColor.deleteInk }
        // Patch 645: done beats today, so a done today's
        // number is volt like a done past day's.
        if isDone { return PlatonColor.volt }
        if isToday { return PlatonColor.accent }
        return PlatonColor.text
    }
}

/// Trailing status word of a checklist row (v.126
/// `dashSetRow`: "Log"/"Start" render with the `.open`
/// class — faint — and every other incomplete row renders
/// no word at all).
private enum ChecklistStatus {
    case done, log, start, none

    var label: String {
        switch self {
        case .done: return "Done"
        case .log: return "Log"
        case .start: return "Start"
        case .none: return ""
        }
    }

    var color: Color {
        switch self {
        case .done: return PlatonColor.volt
        case .log, .start, .none: return PlatonColor.muted
        }
    }
}

private struct ChecklistRow: View {
    var title: String
    var subline: String
    var isDone: Bool
    var isOverRange: Bool = false
    var status: ChecklistStatus
    var isFirst: Bool = false
    var isLast: Bool = false
    /// Trailing chevron (Patch 78): only the Weight row shows
    /// one — the weigh-in sheet spec's row carries a chevron.
    /// The reference rows have none (other rows unchanged).
    var showsChevron: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: PlatonLayout.space11) {
                // Patch 59 (D15): the `.box` — 29×29 circle,
                // 2pt surface-3 border; when done, volt
                // fill/border with a 13×13 volt-ink check
                // (stroke 2.4, round caps/joins).
                // Patch 100 Delta 3 (beauty #3): the shared
                // completion check — same 29pt box, but the
                // check draws itself on with the launch
                // screen's trim technique + a light success
                // haptic when the row completes while mounted.
                PlatonCompletionCheck(isComplete: isDone, isOverRange: isOverRange)
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    // Patch 295: one line each, truncating —
                    // long workout names squeezed the status
                    // word / chevron at the 293 scale.
                    Text(title)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(isDone ? PlatonColor.muted : PlatonColor.text)
                        .lineLimit(1)
                    Text(subline)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                // Trailing status word — shown only when the
                // row carries one ("Log"/"Start"). Completed
                // rows show NO word: the checked box already
                // says done (user decision Nov 30 — "Done" is
                // redundant); rows with no status word render
                // none either (v.126 `dashSetRow`).
                if status != .done && status != .none {
                    Text(status.label)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .platonFont(PlatonType.footnote, weight: .semibold)
                        .foregroundStyle(status.color)
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.accent)
                }
                // No chevron on other rows: the reference rows
                // have none, and the whole row is the Button —
                // removing the chevron removes no tap target or
                // affordance.
            }
            // Patch 59 (D18): 16pt vertical padding per row;
            // the first row takes 2pt on top and the last row
            // 2pt at the bottom, inside the card.
            .padding(.top, isFirst ? 2 : 16)
            .padding(.bottom, isLast ? 2 : 16)
            // Patch 99: the whole padded row rect is the tap
            // target (the Patch 42 dead-zone fix) — without a
            // hit shape only the rendered glyphs were tappable,
            // so the row felt tappable only on the word itself.
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        // Patch 206 (W4-25): done state is announced, not only
        // conveyed by the check glyph.
        .accessibilityValue(isDone ? (isOverRange ? "Done, over range" : "Done") : "Not done")
    }
}

/// The reference streak flame's outer path (v.126 static HTML,
/// 24×24 viewBox), as a `Shape` so it can carry its own fill.
/// The SVG arc (`A5 5`) is two cubic Béziers (kappa 0.5523) —
/// identical to the semicircle to <0.01pt at 20pt. Coordinates
/// are scaled from the 24-unit viewBox into `rect`.
private struct ReferenceFlameOuterShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.move(to: p(12, 2.5))
        path.addCurve(to: p(9.7, 8.9), control1: p(12.6, 5.7), control2: p(11.1, 7.4))
        path.addCurve(to: p(7, 14.5), control1: p(8.2, 10.5), control2: p(7, 12.2))
        path.addCurve(to: p(12, 19.5), control1: p(7, 17.261), control2: p(9.239, 19.5))
        path.addCurve(to: p(17, 14.5), control1: p(14.761, 19.5), control2: p(17, 17.261))
        path.addCurve(to: p(15.6, 10.6), control1: p(17, 13), control2: p(16.4, 11.8))
        path.addCurve(to: p(13.5, 12.7), control1: p(15.1, 11.6), control2: p(14.4, 12.3))
        path.addCurve(to: p(12, 2.5), control1: p(13.8, 9.8), control2: p(13.2, 5.8))
        path.closeSubpath()
        return path
    }
}

/// The reference streak flame's inner path (v.126 static HTML,
/// 24×24 viewBox). Its two quarter-circle arcs are cubic
/// Béziers (kappa 0.5523), matching the arcs to <0.01pt.
private struct ReferenceFlameInnerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.move(to: p(12, 21.5))
        path.addCurve(to: p(8.8, 18.3), control1: p(10.233, 21.5), control2: p(8.8, 20.067))
        path.addCurve(to: p(10.4, 15), control1: p(8.8, 16.9), control2: p(9.6, 15.9))
        path.addCurve(to: p(12, 12.7), control1: p(11, 14.3), control2: p(11.6, 13.6))
        path.addCurve(to: p(13.6, 15), control1: p(12.4, 13.6), control2: p(13, 14.3))
        path.addCurve(to: p(15.2, 18.3), control1: p(14.4, 15.9), control2: p(15.2, 16.9))
        path.addCurve(to: p(12, 21.5), control1: p(15.2, 20.067), control2: p(13.767, 21.5))
        path.closeSubpath()
        return path
    }
}
