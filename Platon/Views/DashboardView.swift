import SwiftUI
import SwiftData
import UIKit

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date, order: .reverse) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date, order: .reverse) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \HydrationEntry.date, order: .reverse) private var hydrationEntries: [HydrationEntry]
    @Query private var cycleStates: [CycleState]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]

    /// Tab selection, owned by MainTabView: the Workout / Nutrition /
    /// check-in checklist rows switch to their tabs instead of
    /// being dead rows. Defaults to Dashboard when constructed
    /// standalone (previews).
    var tabSelection: Binding<Int> = .constant(2)

    @State private var selectedDay: Date = Date()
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
    @State private var weighInText = ""

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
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

    /// The active training program, if one is saved (same rule
    /// as WorkoutView: `programs.first { $0.isActive }` — a
    /// saved-but-inactive program is NOT the active program).
    private var activeProgram: TrainingProgram? {
        programs.first { $0.isActive }
    }

    /// Week-strip state for one day (Patch 59, D08/D09). Done,
    /// rest, and the `.what` label all come from existing native
    /// state — no new data, no invented strings:
    /// - Done: a recorded WorkoutSession exists for the day
    ///   (WorkoutView's `isCompleted` rule), OR the day has
    ///   passed (strictly before today). FLAG: "passed" fills
    ///   the ball even with nothing logged — see fix log.
    /// - Rest: the active program's `ProgramDay.isRest` for the
    ///   weekday, falling back to WorkoutView's rule (no
    ///   program day + no session + Sunday) when no program
    ///   day exists for the weekday.
    /// - Label: "Rest" for rest days (WorkoutView's wording),
    ///   else the recorded session's name, else the scheduled
    ///   program day's name, else empty. Computed but NOT
    ///   rendered: the v.126 JS week strip renders no label
    ///   (clean week rule) — removed per user decision Nov 30.
    private func weekDayState(for day: Date) -> (isDone: Bool, isRest: Bool, whatLabel: String) {
        let weekday = Calendar.current.component(.weekday, from: day)
        let session = sessions.first { $0.date.isSameDay(as: day) }
        let programDay = activeProgram?.day(forWeekday: weekday)
        let isRest = programDay?.isRest ?? (session == nil && weekday == 1)
        let isDone = session != nil || day.dayStart < Date().dayStart
        let whatLabel: String
        if isRest {
            whatLabel = "Rest"
        } else if let session {
            whatLabel = session.workoutName
        } else if let programDay, !programDay.workoutName.isEmpty {
            whatLabel = programDay.workoutName
        } else {
            whatLabel = ""
        }
        return (isDone, isRest, whatLabel)
    }

    private var greeting: String {
        let period = Date().greetingPeriod
        if let name = profile?.firstName, !name.isEmpty {
            return "Good \(period), \(name)"
        }
        return "Good \(period)"
    }

    private var dateEyebrow: String {
        // Reference eyebrow ("SUNDAY, NOVEMBER 29"): weekday +
        // full date, uppercase, for today — the same date the
        // greeting is computed from. The week-view selection
        // does not move the header.
        Date().formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased()
    }

    /// Uniform active-day rule (Patch 31, SM-5, assistant-decided
    /// and identical in every worker's brief): a day counts as
    /// active if it has a WeighIn, a FoodEntry, a WorkoutSession,
    /// OR an ActivityLog of any kind. The predicate lives here, at
    /// the day-set construction — Streaks.swift only counts
    /// consecutive days in a set it is given, so it is untouched.
    /// The TDEE blend is unchanged: cardioCaloriesByDay below
    /// still counts cardio kinds only, per the delegated model.
    private var streak: Int {
        let loggedDays = Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart) + activities.map(\.date.dayStart))
        return currentStreak(loggedDays: loggedDays, today: Date())
    }

    private var weighedInSelectedDay: Bool {
        weighIns.contains { $0.date.isSameDay(as: selectedDay) }
    }

    /// Any ActivityLog satisfies the Workout checklist item — a
    /// .bike Peloton ride included (SM-5 uniform rule). The
    /// subline wording is unchanged ("Completed").
    private var workoutDoneSelectedDay: Bool {
        sessions.contains { $0.date.isSameDay(as: selectedDay) }
            || activities.contains { $0.date.isSameDay(as: selectedDay) }
    }

    /// Nutrition checklist done state for the selected day:
    /// logged calories at or above the calorie target (no
    /// target → not done). The same expression the Nutrition
    /// row and `checklistDoneCount` already used inline.
    private var nutritionDoneSelectedDay: Bool {
        calorieTarget.map { selectedDayCalories >= $0 } ?? false
    }

    private var selectedDayCalories: Double {
        foodEntries.filter { $0.date.isSameDay(as: selectedDay) }.reduce(0) { $0 + $1.calories }
    }

    private var calorieTarget: Double? {
        guard let profile else { return nil }
        return PlatonTargets.calorieCenter(profile: profile, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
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

    /// Check-in rows follow the selected day like everything
    /// else in the checklist card (Patch 31, UN-1i,
    /// assistant-chosen, flagged): due is evaluated for
    /// the selected day's week, not for today. The onAppear reset
    /// (UM-1) makes the selected day today on every tab return,
    /// so the default view is unchanged.
    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: selectedDay)
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: selectedDay, weekStart: profile.weekStart)
        return !checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    // Patch 59 (D19, User Decision 2): no "missed" state.
    // The Weekly check-in row renders ONLY on the check-in
    // weekday (`checkInDue` above) when no check-in is recorded
    // that week, and hides again afterwards — including after
    // the check-in day passes unrecorded. The old
    // `checkInMissed` branch (row shown late) is deleted.

    /// Completed count for the checklist card header ("N of M
    /// done"): the three always-rendered rows' existing done
    /// states, using the same expressions the rows use. The
    /// Weekly check-in row only ever renders undone (due, with
    /// no check-in recorded that week — Patch 59/D19), so it
    /// contributes 0. The denominator is the rendered-row
    /// count (`checklistRowCount`), not a hardcoded 4 — see
    /// that property. The rows' existing conditional gating
    /// is preserved.
    private var checklistDoneCount: Int {
        [weighedInSelectedDay, workoutDoneSelectedDay, nutritionDoneSelectedDay].filter { $0 }.count
    }

    /// Denominator for the checklist card header: the number of
    /// rows actually rendered — the three always-rendered rows
    /// plus 1 only when the Weekly check-in row renders
    /// (`checkInDue`, the same condition the row below uses),
    /// so the header reads "0 of 3 done" in the 3-row state.
    /// Patch 48: no hardcoded 4. Patch 59 (D19): the
    /// check-in-day-only narrowing keeps this rule — the
    /// denominator is still the rendered-row count.
    private var checklistRowCount: Int {
        3 + (checkInDue ? 1 : 0)
    }

    /// Trailing status word for a checklist row — the v.126
    /// `dashSetRow` rule (L6406): done → "Done", else the
    /// row's `status` field, else blank. Only two rows ever
    /// carry a status: Weight, today and not logged → "Log"
    /// (renderDashDay), and Weekly check-in, not done →
    /// "Start" (ciRowInfo). Workout and Nutrition carry
    /// none. Completed rows render NO word — the checked
    /// box conveys done (user decision Nov 30) — so the
    /// reference "Done" is never emitted. The Patch 59
    /// first-incomplete "Next"/"Open" mapping is removed:
    /// the reference never emits "Next", and JS never
    /// assigns a `.next` class.
    private func checklistStatus(isDone: Bool, index: Int) -> ChecklistStatus {
        if isDone { return .done }
        if index == 0, selectedDay.isSameDay(as: Date()) { return .log }
        if index == 3 { return .start }
        return .none
    }

    private var enteredWeightLbs: Double? {
        guard let entered = Double(weighInText) else { return nil }
        let weightLbs = profile?.unitsWeight == .kilograms ? kgToLbs(entered) : entered
        guard (50...600).contains(weightLbs) else { return nil }
        return weightLbs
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
        if profile?.dexaEnabled == true, let dexaDate = profile?.dexaDate {
            // A past DEXA date never renders a negative countdown:
            // overdue wording with a tap target to Settings, where
            // the DEXA date is set. daysUntil itself returns
            // negatives by design (DEXALogic) and is not changed
            // here. Gating is unchanged: tile only when enabled
            // and a date exists.
            let days = daysUntil(from: Date(), to: dexaDate)
            if days < 0 {
                dexaOverdueTile
            } else {
                dexaUpcomingTile(days: days, date: dexaDate)
            }
        }
    }

    private var dexaOverdueTile: some View {
        NavigationLink(destination: SettingsView()) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 2) {
                    // Patch 59 (D07): the DEXA calendar icon,
                    // 20×20 (reference stroke 1.9 — SF glyph
                    // rendering is device-only). No other DEXA
                    // geometry changes.
                    Image(systemName: "calendar")
                        .font(.system(size: 20))
                        .foregroundStyle(PlatonColor.volt)
                    Text("DEXA date passed")
                        .font(.system(size: PlatonType.body, weight: .semibold))
                    Text("Set a new date in Settings")
                        .font(.system(size: PlatonType.sub))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("DEXA date passed — set a new date in Settings")
    }

    /// Reference `.stat` tile (v.126 L409-431 + static HTML
    /// L3099-3110, filled by renderDexaTile): 28pt icon
    /// circle (volt 15% bg, 20pt calendar, volt), number
    /// line (title3 18/700, -0.02em, tabular + caption
    /// 11/600 muted unit), label block (footnote 12: "to
    /// next Dexa" semibold text + the DEXA date, muted).
    /// "0 days" reads as "Today" with no unit. The tile is
    /// tappable into Settings, where the date is set.
    private func dexaUpcomingTile(days: Int, date: Date) -> some View {
        NavigationLink(destination: SettingsView()) {
            PlatonCard {
                VStack(alignment: .leading, spacing: 7) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.volt.opacity(0.15))
                            .frame(width: 28, height: 28)
                        Image(systemName: "calendar")
                            .font(.system(size: 20))
                            .foregroundStyle(PlatonColor.volt)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(days == 0 ? "Today" : "\(days)")
                            .font(.system(size: PlatonType.title3, weight: .bold))
                            .tracking(-0.36)
                            .monospacedDigit()
                        if days != 0 {
                            Text(days == 1 ? "day" : "days")
                                .font(.system(size: PlatonType.caption, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("to next Dexa")
                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                        Text(date.formatted(date: .abbreviated, time: .omitted))
                            .font(.system(size: PlatonType.footnote, weight: .medium))
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(days == 0 ? "DEXA is today — open Settings" : "\(days) days to next Dexa, \(date.formatted(date: .abbreviated, time: .omitted)) — open Settings")
    }

    /// Gear-button shadow (Patch 59, D03): the `PlatonCard`
    /// shadow values — radius 34 / y 14, per-theme color.
    /// Duplicated from `PlatonCard` (private there) because
    /// the gear button is not a card; the values are the
    /// v.126 `--card-shadow` values, not new literals.
    private var gearShadowColor: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.35)
            : Color(red: 0.122, green: 0.306, blue: 0.549).opacity(0.13)
    }

    // Patch 31 (SH-4): body sections extracted into @ViewBuilder
    // helpers exactly as the Patch 27 DEXA extraction was done —
    // wording, gating, and tap targets identical. The DEXA helpers
    // above stay intact and are referenced from streakAndDexaRow.
    @ViewBuilder
    private var headerRow: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(dateEyebrow)
                    .font(.system(size: PlatonType.footnote, weight: .semibold))
                    .tracking(0.72)
                    .foregroundStyle(PlatonColor.faint)
                // N-06 / Patch 67: h1.greeting line-height 1.12 (L383-389).
                // FLAG — conversion: 26pt × 1.12 = 29.1pt target line box;
                // SwiftUI's natural leading is ~26 × 1.2 = 31.2pt, so
                // lineSpacing −2 (≈ 29.1 − 31.2) is the closest
                // representable value. Single-line text: ~2pt line-box
                // difference only; glyphs themselves are unaffected.
                Text(greeting)
                    .font(.system(size: PlatonType.title, weight: .bold))
                    .tracking(-0.57)
                    .lineSpacing(-2)
            }
            Spacer()
            // Pushed (one pattern): PhilosopherStubView is a
            // pushed page (Worker E converted it in Patch 24).
            NavigationLink(destination: PhilosopherStubView()) {
                // The philosopher's FACE, cropped to the face
                // like the test build (zoomed, focus near
                // the top of the portrait) — not a scroll.
                // Patch 59 (D04): the image fills the full
                // 44pt button at scale 2.3, origin 50%/23%
                // (`.phil-btn img`); no tinted ring remains.
                Group {
                    if let uiImage = UIImage(named: "philosopher") ?? UIImage(named: "PlatonAvatar") {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .scaleEffect(2.3, anchor: UnitPoint(x: 0.5, y: 0.23))
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "scroll.fill")
                            .font(.system(size: PlatonType.title2))
                            .foregroundStyle(PlatonColor.accent)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Ask the philosopher")
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            NavigationLink(destination: SettingsView()) {
                Image(systemName: "gearshape")
                    .foregroundStyle(PlatonColor.muted)
                    .font(.system(size: PlatonType.title2))
                    .frame(width: 44, height: 44)
                    .background {
                        Circle()
                            .fill(.ultraThinMaterial)
                    }
                    .background {
                        PlatonCardBackground()
                            .clipShape(Circle())
                    }
                    .overlay {
                        Circle()
                            .stroke(PlatonColor.glassLine, lineWidth: 1)
                    }
                    .shadow(color: gearShadowColor, radius: 34, x: 0, y: 14)
            }
            .accessibilityLabel("Settings")
            .frame(minWidth: 44, minHeight: 44)
            .padding(.top, 2)
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private var streakAndDexaRow: some View {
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
        HStack(alignment: .top, spacing: 12) {
            PlatonCard {
                // Reference `.stat` (v.126 L412-431): 28pt
                // icon circle (amber 16% bg, 20×20 two-path
                // flame, hard-coded fills #ffb340/#ffd60a —
                // no SF Symbol can carry two fills), number
                // (title3 18/700, -0.02em, tabular), label
                // block (footnote 12). The subline appears
                // ONLY at streak 0 — unchanged.
                VStack(alignment: .leading, spacing: 7) {
                    ZStack {
                        Circle()
                            .fill(PlatonColor.amber.opacity(0.16))
                            .frame(width: 28, height: 28)
                        ZStack {
                            ReferenceFlameOuterShape()
                                .fill(Color(red: 1.0, green: 0.702, blue: 0.251))
                            ReferenceFlameInnerShape()
                                .fill(Color(red: 1.0, green: 0.839, blue: 0.039))
                        }
                        .frame(width: 20, height: 20)
                    }
                    Text("\(streak)")
                        .font(.system(size: PlatonType.title3, weight: .bold))
                        .tracking(-0.36)
                        .monospacedDigit()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Day streak")
                            .font(.system(size: PlatonType.footnote, weight: .semibold))
                            .foregroundStyle(PlatonColor.text)
                        if streak == 0 {
                            Text("Log food daily to build it")
                                .font(.system(size: PlatonType.footnote, weight: .medium))
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            if profile?.dexaEnabled == true, profile?.dexaDate != nil {
                dexaCountdownTile
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var cycleSection: some View {
        // Pill and first-log entry are mutually exclusive (UM-3):
        // a CycleState with logged starts shows the pill branch
        // only; an empty or absent state shows the entry branch
        // only. The pill gates itself internally — CyclePhasePill
        // (CycleViews.swift) renders only for Female + tracking
        // enabled + discreet off + a logged start — so this call
        // site adds no second gate (UM-2); the non-empty check
        // here only enforces exclusivity with the entry branch.
        if let profile, let cycleState, !cycleState.periodStarts.isEmpty {
            NavigationLink(destination: CycleTrackingView()) {
                CyclePhasePill(profile: profile, cycleState: cycleState)
            }
            .buttonStyle(.plain)
        } else if let profile, profile.sex == .female, profile.cycleTrackingEnabled,
                  cycleState?.periodStarts.isEmpty ?? true {
            // First-log entry point: cycle tracking is on
            // and sex is Female, but no CycleState exists
            // yet (or it holds no starts). Without this,
            // there is no way to reach the Cycle page
            // from the Dashboard: the only CycleState
            // insert in the app is inside CycleLogSheet,
            // reached only from that page. The push
            // already exists here
            // (pushed CycleTrackingView), so no seam is
            // needed. In discreet mode the entry shows no
            // phase detail — only the neutral "Cycle"
            // label — matching discreet semantics (phase
            // details hidden, tracking itself not hidden).
            NavigationLink(destination: CycleTrackingView()) {
                PlatonCard {
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(PlatonColor.accent)
                            .font(.system(size: PlatonType.title2))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Cycle")
                                .font(.system(size: PlatonType.body, weight: .semibold))
                            Text(profile.cycleDiscreetMode ? "Open cycle tracking" : "No period logged yet — log your first period")
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cycle — log a period start")
        }
    }

    @ViewBuilder
    private var weekViewCard: some View {
        PlatonCard {
            // V-08 / Patch 67: VStack spacing ZERO. The shared
            // PlatonSectionHeader already carries the reference
            // `.card-head` 12pt bottom margin (L452), so any stack
            // spacing here stacks on top of it (8 + 12 = 20pt
            // header→strip gap). The daybar below the strip keeps
            // its own 9pt vertical padding for separation.
            VStack(spacing: 0) {
                PlatonSectionHeader(title: "This week", trailing: weekRangeLabel)
                HStack(spacing: 4) {
                    ForEach(weekDays, id: \.self) { day in
                        let state = weekDayState(for: day)
                        DayCircle(
                            day: day,
                            isSelected: day.isSameDay(as: selectedDay),
                            isToday: day.isSameDay(as: Date()),
                            isDone: state.isDone,
                            isRest: state.isRest,
                            whatLabel: state.whatLabel
                        )
                        .onTapGesture { selectedDay = day }
                    }
                }
                if !selectedDay.isSameDay(as: Date()) {
                    // Patch 59 (D14): the `.dash-daybar` —
                    // link-soft fill, 1px line border, radius
                    // 12, padding 9/12. No `.ddl` label is
                    // rendered: the reference states no label
                    // copy and the existing copy ("Back to
                    // today" only) is kept — the Spacer holds
                    // the button right. The reference 14px
                    // bottom margin is NOT added: this bar is
                    // last in the card and `PlatonCard` already
                    // supplies 14pt bottom padding, which
                    // serves the same gap.
                    HStack {
                        Spacer()
                        Button("Back to today") { selectedDay = Date() }
                            .font(.system(size: PlatonType.sub, weight: .bold))
                            .padding(.vertical, 8)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(PlatonGradient.primaryButton)
                            .foregroundStyle(PlatonColor.buttonInk)
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 12)
                    .background(PlatonColor.linkSoft, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(PlatonColor.line, lineWidth: 1)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var checklistCard: some View {
        // Checklist: exactly Weight, Workout, Nutrition
        // (+ Weekly check-in on the check-in day only).
        // No Cardio row. Patch 59 (D19, User Decision 2):
        // the check-in row renders ONLY when `checkInDue`
        // (the selected day is the check-in weekday and no
        // check-in is recorded that week); it hides again
        // after the check-in day passes and once a check-in
        // is recorded. The old due/missed gating is narrowed
        // to check-in-day-only. The header denominator is
        // still the rendered-row count (Patch 48), so it
        // reads 3 when the check-in row is not rendered.
        PlatonCard {
            VStack(spacing: 0) {
                PlatonSectionHeader(title: "Today", trailing: "\(checklistDoneCount) of \(checklistRowCount) done")
                ChecklistRow(
                    title: "Weight",
                    subline: weighedInSelectedDay
                        ? "Logged for \(selectedDay.formatted(date: .abbreviated, time: .omitted))"
                        : (selectedDay.isSameDay(as: Date()) ? "Tap to log today's weight" : "Not logged yet"),
                    isDone: weighedInSelectedDay,
                    status: checklistStatus(isDone: weighedInSelectedDay, index: 0),
                    isFirst: true
                ) {
                    // A future week-view day can never
                    // receive a future-dated weigh-in:
                    // snap the selection back to today
                    // before opening the alert (the
                    // insert below also clamps to today
                    // as defence in depth). Assistant-
                    // chosen: snap, not block — the
                    // alert always logs for today.
                    if selectedDay.dayStart > Date().dayStart {
                        selectedDay = Date()
                    }
                    showWeighIn = true
                }
                checklistDivider
                ChecklistRow(
                    title: "Workout",
                    subline: workoutDoneSelectedDay
                        ? "Completed"
                        : "See the Workout tab",
                    isDone: workoutDoneSelectedDay,
                    status: checklistStatus(isDone: workoutDoneSelectedDay, index: 1)
                ) { tabSelection.wrappedValue = 3 }
                checklistDivider
                ChecklistRow(
                    title: "Nutrition",
                    subline: calorieTarget.map {
                        "\(selectedDayCalories.cleanNumber) / \($0.cleanNumber) cal"
                    } ?? "\(selectedDayCalories.cleanNumber) cal logged",
                    isDone: nutritionDoneSelectedDay,
                    status: checklistStatus(isDone: nutritionDoneSelectedDay, index: 2),
                    isLast: !checkInDue
                ) { tabSelection.wrappedValue = 1 }
                if checkInDue {
                    checklistDivider
                    ChecklistRow(
                        title: "Weekly check-in",
                        subline: selectedDay.isSameDay(as: Date()) ? "Due today" : "Due \(selectedDay.formatted(date: .abbreviated, time: .omitted))",
                        isDone: false,
                        status: checklistStatus(isDone: false, index: 3),
                        isLast: true
                    ) { tabSelection.wrappedValue = 4 }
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

    @ViewBuilder
    private var dashboardContent: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            headerRow
            streakAndDexaRow
            cycleSection
            weekViewCard
            if weighIns.isEmpty && foodEntries.isEmpty && sessions.isEmpty && activities.isEmpty && hydrationEntries.isEmpty {
                PlatonEmptyState(message: "No activity logged yet. Start with a weigh-in, a meal, or a workout.", systemImage: "sparkles", compact: true)
            }
            checklistCard
        }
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
            // First-run program wizard: a SINGLE modal (one sheet
            // per flow). First-run mode is non-dismissible inside
            // the wizard itself (no Cancel, interactive-dismiss-
            // disabled); finishing clears the flag there.
            .sheet(isPresented: $showFirstRunWizard) {
                ProgramSetupWizardView(isFirstRun: true) { _ in }
            }
            .alert("Log weight", isPresented: $showWeighIn) {
                // The label follows the units preference, and the
                // value is converted to pounds (the stored unit)
                // before saving. Save stays disabled outside the
                // 50–600 lb range, as in the prototype popup.
                TextField("Weight (\(profile?.unitsWeight == .kilograms ? "kg" : "lb"))", text: $weighInText)
                    .keyboardType(.decimalPad)
                Button("Save") {
                    if let weightLbs = enteredWeightLbs {
                        // Never insert a future-dated weigh-in: clamp
                        // to today if the selected day is in the
                        // future (see the Weight row action above).
                        let weighInDate = selectedDay.dayStart > Date().dayStart ? Date() : selectedDay
                        modelContext.insert(WeighIn(date: weighInDate, weightLbs: weightLbs))
                        try? modelContext.save()
                        weighInText = ""
                    }
                }
                .disabled(enteredWeightLbs == nil)
                Button("Cancel", role: .cancel) { weighInText = "" }
            }
            .onAppear {
                // UM-1: reset the week-view selection to today on
                // every return to the Dashboard tab, so a stale
                // selected day never survives a tab switch.
                selectedDay = Date()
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
            }
            .onChange(of: firstRunNeedsProgram) { _, _ in updateFirstRunWizard() }
            .onChange(of: showProfileSetup) { _, _ in updateFirstRunWizard() }
            .onChange(of: programs.count) { _, _ in updateFirstRunWizard() }
    }

    var body: some View {
        NavigationStack {
            dashboardOverlays {
                ScrollView {
                    dashboardContent
                        .padding(PlatonLayout.margin)
                        .padding(.bottom, PlatonLayout.bottomClearance)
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
        }
    }
}

private struct DayCircle: View {
    var day: Date
    var isSelected: Bool
    var isToday: Bool
    var isDone: Bool
    var isRest: Bool
    var whatLabel: String

    var body: some View {
        // Patch 59 (D08–D13): the `.day` column — gap 7,
        // padding 6 top / 2 bottom. Balls are a fixed 40×40
        // (never shrunk: no sub-40 value exists); at narrow
        // widths the 40pt ball overflows its flexible column
        // symmetrically into the card padding, as the
        // reference 7-column grid does. The column itself
        // stays flexible (`maxWidth: .infinity`) with the
        // 4pt grid gap from the parent HStack.
        VStack(spacing: 7) {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .textCase(.uppercase)
                .font(.system(size: PlatonType.caption, weight: .semibold))
                .tracking(0.55)
                // D10/D11: selected → link; today (when not
                // selected) → volt; otherwise faint.
                .foregroundStyle(dowColor)
            ZStack {
                Circle()
                    .fill(ballFill)
                // D08, User Decision 1: today stays RING-ONLY
                // (accent 2pt ring + accent number, clear
                // fill) — the reference solid volt fill for
                // today is NOT applied, even when today is
                // done. FLAG: see fix log.
                if isToday {
                    Circle()
                        .stroke(PlatonColor.accent, lineWidth: 2)
                }
                // D10: selected double-ring — 2pt bg gap +
                // link ring out to 4.5pt from the ball edge
                // (SwiftUI has no spread shadow; two stroked
                // circles approximate the box-shadow). FLAG:
                // see fix log.
                if isSelected {
                    Circle()
                        .stroke(PlatonColor.bg, lineWidth: 2)
                        .frame(width: 44, height: 44)
                    Circle()
                        .stroke(PlatonColor.accent, lineWidth: 2.5)
                        .frame(width: 48, height: 48)
                }
                Text(day, format: .dateTime.day())
                    .font(.system(size: PlatonType.body, weight: isToday ? .bold : .semibold).monospacedDigit())
                    .foregroundStyle(ballTextColor)
            }
            .frame(width: 40, height: 40)
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity)
    }

    private var dowColor: Color {
        if isSelected { return PlatonColor.accent }
        if isToday { return PlatonColor.volt }
        return PlatonColor.faint
    }

    private var ballFill: Color {
        // Today and rest days stay transparent; done days
        // take volt at 16%; anything else takes surface-2.
        // Rest wins over done (the reference cascade orders
        // `.rest` after `.done`).
        if isToday { return Color.clear }
        if isRest { return Color.clear }
        if isDone { return PlatonColor.volt.opacity(0.16) }
        return PlatonColor.surface2
    }

    private var ballTextColor: Color {
        if isToday { return PlatonColor.accent }
        if isRest { return PlatonColor.faint }
        if isDone { return PlatonColor.volt }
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
        case .log, .start, .none: return PlatonColor.faint
        }
    }
}

private struct ChecklistRow: View {
    var title: String
    var subline: String
    var isDone: Bool
    var status: ChecklistStatus
    var isFirst: Bool = false
    var isLast: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // Patch 59 (D15): the `.box` — 29×29 circle,
                // 2pt surface-3 border; when done, volt
                // fill/border with a 13×13 volt-ink check
                // (stroke 2.4, round caps/joins).
                ZStack {
                    Circle()
                        .fill(isDone ? PlatonColor.volt : Color.clear)
                    Circle()
                        .stroke(isDone ? PlatonColor.volt : PlatonColor.surface3, lineWidth: 2)
                    if isDone {
                        CheckmarkShape()
                            .stroke(PlatonColor.voltInk, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            .frame(width: 13, height: 13)
                    }
                }
                .frame(width: 29, height: 29)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: PlatonType.body, weight: .semibold))
                        .tracking(-0.16)
                        .foregroundStyle(isDone ? PlatonColor.muted : Color.primary)
                    Text(subline)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .foregroundStyle(PlatonColor.faint)
                }
                Spacer()
                // Trailing status word — shown only when the
                // row carries one ("Log"/"Start"). Completed
                // rows show NO word: the checked box already
                // says done (user decision Nov 30 — "Done" is
                // redundant); rows with no status word render
                // none either (v.126 `dashSetRow`).
                if status != .done && status != .none {
                    Text(status.label)
                        .lineLimit(1)
                        .font(.system(size: PlatonType.footnote, weight: .semibold))
                        .foregroundStyle(status.color)
                }
                // No chevron: the reference rows have none, and
                // the whole row is the Button — removing the
                // chevron removes no tap target or affordance.
            }
            // Patch 59 (D18): 16pt vertical padding per row;
            // the first row takes 2pt on top and the last row
            // 2pt at the bottom, inside the card.
            .padding(.top, isFirst ? 2 : 16)
            .padding(.bottom, isLast ? 2 : 16)
        }
        .buttonStyle(.plain)
    }
}

/// The reference checklist check (v.126 check SVG, 12×12
/// viewBox: M2 6.5 L4.8 9 L10 3), drawn at the call site's
/// frame with a 2.4pt round-cap/round-join stroke.
private struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 12
        var path = Path()
        path.move(to: CGPoint(x: 2 * s, y: 6.5 * s))
        path.addLine(to: CGPoint(x: 4.8 * s, y: 9 * s))
        path.addLine(to: CGPoint(x: 10 * s, y: 3 * s))
        return path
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
