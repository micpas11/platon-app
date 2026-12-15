import SwiftUI
import SwiftData

// MARK: - Weekly check-in flow rebuild (Patch 119, P1)
//
// The three-screen check-in experience from the Dec 1, 2026 queued
// spec (files/queued-weekly-checkin-flow-2026-12-01.md): summary
// → interstitial → recommendation, around the EXISTING engine.
// Nothing in the engine changes: the verdict still comes from
// `checkInVerdict` over two consecutive weekly medians (±0.2
// lb/week tolerance), the step is the standing ±150 kcal advisory
// step, TDEE still comes from `PlatonTargets`, and accepting a new
// centre recalculates macros from the goal split
// (`GoalMacroSplit`). No reference-picture number is seeded,
// logged, or hard-coded anywhere in this file — every value is
// computed from the user's own WeighIn / FoodEntry rows.
//
// The 10 spec open questions are PROPOSED here and flagged for
// Michael's veto in the Patch 119 companion — they are not settled
// by this file. In particular: the Food Logs explainer's
// "<80%-of-goal days carry less weight" sentence is NOT rendered,
// because no such weighting exists in the engine and inventing one
// would change the math silently (see Q3 in the companion).
// Fresh check-ins only: editing a recorded check-in (history
// pencil) still opens the existing CheckInPage, unchanged.

/// The flow's three steps. The interstitial is never in the
/// navigation back stack: Back from the recommendation returns to
/// the summary, and Back from the summary exits the flow.
private enum CheckInFlowStep {
    case summary
    case building
    case recommendation
}

/// Status tiers for the summary cards. Thresholds are proposals
/// (Q2 in the companion), flagged for veto.
private enum CheckInCardTier {
    case great
    case good
    case low
    case none
}

struct CheckInFlowView: View {
    var profile: Profile?
    var datedWeeklyMedians: [WeeklyMedian]
    var weighInDates: [Date] = []
    var foodEntries: [FoodEntry] = []
    /// Estimated TDEE from the presenting tab (Dashboard,
    /// Patch 254): nil when the profile is incomplete — the
    /// TDEE card then shows no estimate rather than inventing
    /// one.
    var estimatedTDEE: Double? = nil
    /// Whether the TDEE estimate blended measured activity
    /// (`usedBlend`): the HIGH CONF. / LOW CONF. pill mapping
    /// (Q4 in the companion).
    var tdeeUsedBlend: Bool = false
    /// The live calorie target centre (`PlatonTargets.calorieCenter`,
    /// customs-first): the "current" the recommendation moves from.
    var currentCalorieCenter: Double? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Stored check-ins, for the same-week upsert CheckInPage
    /// uses: recording never inserts a second record for the
    /// same week.
    @Query private var storedCheckIns: [CheckInRecord]

    @State private var step: CheckInFlowStep = .summary
    @State private var expandedCards: Set<Int> = []
    @State private var showManualTargets = false
    @State private var showConfidenceInfo = false

    // MARK: - Window statistics (trailing 7 days, Q3 proposal)

    /// The trailing 7 calendar days ending today, inclusive.
    /// Proposal (Q3): the summary always covers a full 7 days,
    /// rather than the partial calendar week to date.
    private var windowDays: [Date] {
        let today = Date().dayStart
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
    }

    private var weighInDayCount: Int {
        let logged = Set(weighInDates.map(\.dayStart))
        return windowDays.filter { logged.contains($0) }.count
    }

    private var foodTotalsByDay: [Date: Double] {
        var totals: [Date: Double] = [:]
        for entry in foodEntries {
            let day = entry.date.dayStart
            guard windowDays.contains(day) else { continue }
            totals[day, default: 0] += entry.calories
        }
        return totals
    }

    /// Days in the window with any food logged (total > 0 — the
    /// same "logged day" rule Streaks.swift uses).
    private var loggedFoodDays: [Date] {
        foodTotalsByDay.filter { $0.value > 0 }.map(\.key)
    }

    private var loggedFoodDayCount: Int { loggedFoodDays.count }

    /// Plain mean over logged days only; nil when nothing was
    /// logged. No down-weighting: no weighting rule exists in
    /// the engine (Q3).
    private var averageIntake: Double? {
        let days = loggedFoodDays
        guard !days.isEmpty else { return nil }
        let total = days.reduce(0.0) { $0 + (foodTotalsByDay[$1] ?? 0) }
        return total / Double(days.count)
    }

    // MARK: - Verdict (shared guards, Patch 206 F155)

    /// The ONE shared guard evaluation (`evaluateCheckIn`):
    /// adjacent weeks, latest not stale, BOTH weeks ≥3 logged
    /// days, rate scaled by the weeks' centre separation so a
    /// partial current week compares like-for-like.
    private var evaluation: CheckInEvaluation {
        let weeks = datedWeeklyMedians.map {
            CheckInWeek(weekStart: $0.weekStart, medianLbs: $0.medianLbs, loggedDays: $0.loggedDays, centreDate: $0.centreDate)
        }
        let currentWeekStart = profile.map {
            Calendar.current.startOfWeek(for: Date(), weekStart: $0.weekStart)
        } ?? Date().dayStart
        return evaluateCheckIn(weeks: weeks, currentWeekStart: currentWeekStart, targetRateLbsPerWeek: targetRate)
    }

    private var latestWeek: WeeklyMedian? {
        datedWeeklyMedians.last
    }

    private var targetRate: Double? {
        guard let profile else { return nil }
        switch profile.goal {
        case .loseFat: return -profile.paceLbsPerWeek
        case .leanBulk: return profile.paceLbsPerWeek
        case .maintain: return 0
        }
    }

    private var verdict: CheckInVerdict { evaluation.verdict }

    /// The stored verdict strings, identical to CheckInPage's, so
    /// history and CSV export read the same wording from both
    /// entry points.
    private var verdictText: String? {
        switch verdict {
        case .keep: return "Keep calories as they are."
        case .increaseCalories: return "Increase calories by 150 cal/day."
        case .decreaseCalories: return "Decrease calories by 150 cal/day."
        case .notEnoughData: return nil
        }
    }

    /// The guard explanation shown when no verdict is computable
    /// (CheckInPage's guard copy, reused).
    private var guardReason: String? {
        switch evaluation.block {
        case .gapWeek:
            return "The two most recent weighed weeks are not next to each other, so comparing them would not be a one-week rate. Log weigh-ins for the missing week, then check in again."
        case .stale:
            return "The most recent weighed week is older than last week. Log weigh-ins for a recent week, then check in again."
        case .latestPartial(let days):
            return "Only \(days) day\(days == 1 ? "" : "s") with weigh-ins in the most recent week. Log weigh-ins on at least 3 days that week, then check in again."
        case .priorPartial(let days):
            return "Only \(days) day\(days == 1 ? "" : "s") with weigh-ins in the previous week, so it can't be compared fairly. Log weigh-ins on at least 3 days each week, then check in again."
        case .notEnoughWeeks, nil:
            return datedWeeklyMedians.count < 2
                ? "Two weeks of weigh-ins are needed for a check-in verdict."
                : nil
        }
    }

    // MARK: - Recommendation (Q1 proposal: standing ±150 step)

    private func roundToTen(_ value: Double) -> Int {
        Int((value / 10).rounded()) * 10
    }

    /// The proposed new centre: the current centre moved by the
    /// standing ±150 kcal advisory step (Q1), rounded to the
    /// nearest 10 like `calorieTargetCenter`. Nil when there is
    /// no verdict or no current centre to move from.
    private var newCentre: Int? {
        guard let current = currentCalorieCenter else { return nil }
        switch verdict {
        case .keep: return roundToTen(current)
        case .increaseCalories: return roundToTen(current + 150)
        case .decreaseCalories: return roundToTen(current - 150)
        case .notEnoughData: return nil
        }
    }

    private var currentCentreInt: Int? {
        currentCalorieCenter.map { Int($0.rounded()) }
    }

    /// The actually applied delta (new centre minus current
    /// centre): ±150 when the current centre is already a
    /// multiple of 10, slightly less/more when rounding binds
    /// on a custom centre.
    private var appliedDelta: Int {
        guard let current = currentCentreInt, let target = newCentre else { return 0 }
        return target - current
    }

    private enum RecommendationState {
        case adjustment
        case keep
        case noVerdict
        case noTarget
    }

    private var recommendationState: RecommendationState {
        if verdict == .notEnoughData { return .noVerdict }
        guard newCentre != nil, currentCentreInt != nil else { return .noTarget }
        return verdict == .keep ? .keep : .adjustment
    }

    // MARK: - Card tiers (Q2 proposal)

    // Patch 151 (W4-18): 0 days is .none, so the NO WEIGH-INS /
    // NO FOOD LOGGED explainer branches are reachable instead
    // of dead code behind a LOW pill.
    private var weighInTier: CheckInCardTier {
        weighInDayCount == 0 ? .none : weighInDayCount >= 6 ? .great : weighInDayCount >= 3 ? .good : .low
    }

    private var foodLogTier: CheckInCardTier {
        loggedFoodDayCount == 0 ? .none : loggedFoodDayCount >= 6 ? .great : loggedFoodDayCount >= 3 ? .good : .low
    }

    private var intakeTier: CheckInCardTier {
        guard let average = averageIntake, let target = currentCalorieCenter else { return .none }
        return abs(average - target) <= 100 ? .good : .low
    }

    private var tdeeTier: CheckInCardTier {
        guard estimatedTDEE != nil else { return .none }
        return tdeeUsedBlend ? .great : .good
    }

    private func pill(for tier: CheckInCardTier, greatText: String, goodText: String, lowText: String) -> (text: String, color: Color, kind: PlatonChipKind) {
        switch tier {
        case .great: return (greatText, PlatonColor.volt, .soft)
        case .good: return (goodText, PlatonColor.amber, .soft)
        case .low: return (lowText, PlatonColor.danger, .soft)
        case .none: return ("NO DATA", PlatonColor.text, .plain)
        }
    }

    // MARK: - Card copy (Q10: spec copy verbatim unless flagged)

    private var weighInExplainer: (heading: String, text: String) {
        switch weighInTier {
        case .great:
            return ("GREAT WEIGH-IN FREQUENCY", "Great consistency this week. This gives us the best data to accurately fine-tune your calories.")
        case .good:
            return ("GOOD WEIGH-IN FREQUENCY", "Good consistency this week. More weigh-ins would give us even better data to accurately fine-tune your calories.")
        case .low:
            return ("FEW WEIGH-INS THIS WEEK", "Only \(weighInDayCount) day\(weighInDayCount == 1 ? "" : "s") with weigh-ins this week. Weigh-ins give us the data to accurately fine-tune your calories — try to log your weight most mornings.")
        case .none:
            return ("NO WEIGH-INS", "No weigh-ins this week.")
        }
    }

    private var foodLogExplainer: (heading: String, text: String) {
        switch foodLogTier {
        case .great:
            // Q3: the spec's final sentence ("Days where you
            // logged less than 80% of your calorie goal carry
            // less weight…") is NOT rendered — no such weighting
            // exists in the engine. Flagged for veto in Q3.
            return ("GREAT NUTRITION LOGGING", "Great consistency this week. This gives us the best data to accurately fine-tune your calories.")
        case .good:
            return ("GOOD NUTRITION LOGGING", "Good consistency this week. More logged days would give us even better data to accurately fine-tune your calories.")
        case .low:
            return ("FEW FOOD LOGS THIS WEEK", "Only \(loggedFoodDayCount) day\(loggedFoodDayCount == 1 ? "" : "s") with food logged this week. Food logs give us the data to accurately fine-tune your calories — try to log every meal.")
        case .none:
            return ("NO FOOD LOGGED", "No food logged this week.")
        }
    }

    private var intakeExplainer: (heading: String, text: String) {
        guard let average = averageIntake, let target = currentCalorieCenter else {
            return ("NO FOOD LOGGED", "No food logged in the last 7 days. Log your meals and your average intake will appear here.")
        }
        let averageInt = cappedInt(average)
        let targetInt = cappedInt(target)
        let diff = averageInt - targetInt
        let direction: String
        if diff > 0 {
            direction = "was \(diff) kcal higher than your daily target of \(targetInt)"
        } else if diff < 0 {
            direction = "was \(-diff) kcal lower than your daily target of \(targetInt)"
        } else {
            direction = "matched your daily target of \(targetInt)"
        }
        switch intakeTier {
        case .good:
            return ("CLOSE TO TARGET", "Your average calorie intake \(direction). This is a good level of accuracy. The closer you can get, the better!")
        case .low:
            return ("OFF TARGET", "Your average calorie intake \(direction). The closer you can get, the better!")
        default:
            return ("CLOSE TO TARGET", "Your average calorie intake \(direction). The closer you can get, the better!")
        }
    }

    private var tdeeExplainer: (heading: String, text: String) {
        switch tdeeTier {
        case .great:
            return ("HIGH CONFIDENCE", "We've got a strong read on your TDEE from your consistent logging. Your body changes over time, so we'll keep this updated as you go. Staying consistent is what keeps it accurate.")
        case .good:
            return ("ESTIMATED TDEE", "This estimate uses your profile activity level only — no recent logged activity was available to blend in. Log cardio activity and we'll keep refining it as you go.")
        case .low:
            return ("ESTIMATED TDEE", "This estimate uses your profile activity level only — no recent logged activity was available to blend in. Log cardio activity and we'll keep refining it as you go.")
        case .none:
            return ("NO ESTIMATE YET", "Complete your profile and log your weight to estimate your TDEE.")
        }
    }

    // MARK: - Body

    var body: some View {
        Group {
            switch step {
            case .summary:
                summaryStep
            case .building:
                buildingStep
            case .recommendation:
                recommendationStep
            }
        }
        .sheet(isPresented: $showManualTargets, onDismiss: { dismiss() }) {
            if let profile {
                NavigationStack {
                    CheckInManualTargetsSheet(profile: profile)
                }
            }
        }
        .overlay {
            if showConfidenceInfo {
                PlatonPopDialog(title: "About this recommendation", onClose: { showConfidenceInfo = false }) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(confidenceInfoText)
                            .font(.system(size: PlatonType.body))
                            .lineSpacing(16 * 0.55)
                            .padding(.top, 8)
                        Button("OK") { showConfidenceInfo = false }
                            .platonPopStart()
                            .padding(.top, 14)
                    }
                }
            }
        }
    }

    // MARK: - Screen 1: summary

    private var summaryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Your Weekly Weight & Nutrition Summary")
                    .font(.system(size: PlatonType.title, weight: .bold))
                    .tracking(PlatonType.trackingPageTitle)
                    .lineSpacing(-2)
                Text("Here's what we're using to inform your nutrition recommendation for this week.")
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .lineSpacing(16 * 0.35)
                    .foregroundStyle(PlatonColor.muted)

                CheckInSummaryCard(
                    systemImage: "scalemass",
                    label: "Morning Weigh-ins",
                    value: "\(weighInDayCount) of 7 days",
                    pill: pill(for: weighInTier, greatText: "GREAT", goodText: "GOOD", lowText: "LOW"),
                    isExpanded: expandedCards.contains(0),
                    onToggle: { toggleCard(0) },
                    explainerHeading: weighInExplainer.heading,
                    explainerText: weighInExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "fork.knife",
                    label: "Food Logs",
                    value: "\(loggedFoodDayCount) of 7 days",
                    pill: pill(for: foodLogTier, greatText: "GREAT", goodText: "GOOD", lowText: "LOW"),
                    isExpanded: expandedCards.contains(1),
                    onToggle: { toggleCard(1) },
                    explainerHeading: foodLogExplainer.heading,
                    explainerText: foodLogExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "flame.fill",
                    label: "Average Calorie Intake",
                    value: averageIntake.map { "\(cappedInt($0)) kcal/day" } ?? "No logs yet",
                    pill: pill(for: intakeTier, greatText: "GOOD", goodText: "GOOD", lowText: "OFF PACE"),
                    isExpanded: expandedCards.contains(2),
                    onToggle: { toggleCard(2) },
                    explainerHeading: intakeExplainer.heading,
                    explainerText: intakeExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "bolt.fill",
                    label: "Estimated TDEE",
                    value: estimatedTDEE.map { "~\( $0.macroWholeNumber) kcal" } ?? "—",
                    pill: pill(for: tdeeTier, greatText: "HIGH CONF.", goodText: "LOW CONF.", lowText: "LOW CONF."),
                    isExpanded: expandedCards.contains(3),
                    onToggle: { toggleCard(3) },
                    explainerHeading: tdeeExplainer.heading,
                    explainerText: tdeeExplainer.text
                )

                Button("Continue") { step = .building }
                    .platonPrimary()
                    .padding(.top, 6)
                Button("Review Food Logs") { openFoodLogs() }
                    .platonSecondary()
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonSheetTopChrome(title: "Weekly check-in", onBack: { dismiss() }) { EmptyView() }
    }

    private func toggleCard(_ index: Int) {
        if expandedCards.contains(index) {
            expandedCards.remove(index)
        } else {
            expandedCards.insert(index)
        }
    }

    /// Q5 proposal: the Nutrition tab (today's logs). The flow
    /// dismisses itself first; MainTabView switches tabs on the
    /// notification (the same pattern as the weigh-in reminder).
    /// Nothing is recorded — reviewing logs is not a check-in.
    private func openFoodLogs() {
        dismiss()
        NotificationCenter.default.post(name: .platonOpenNutritionTab, object: nil)
    }

    // MARK: - Screen 2: interstitial (Q8 proposal)

    /// No invented particle system: a standard progress control
    /// in the accent color. The recommendation is already
    /// computed (all inputs are computed properties); the step
    /// holds for a 0.9s minimum dwell so the screen never
    /// flashes past, then auto-advances. Back returns to the
    /// summary.
    private var buildingStep: some View {
        VStack(spacing: 16) {
            Spacer()
            SwiftUI.ProgressView()
                .controlSize(.large)
                .tint(PlatonColor.accent)
            Text("Building Your Recommendation")
                .font(.system(size: PlatonType.title3, weight: .bold))
                .multilineTextAlignment(.center)
            Text("Based on your app data and progress so far")
                .font(.system(size: PlatonType.body, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.bottomClearance)
        .platonSheetTopChrome(title: "Weekly check-in", onBack: { step = .summary }) { EmptyView() }
        .task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard step == .building else { return }
            step = .recommendation
        }
        .accessibilityLabel("Building your recommendation")
    }

    // MARK: - Screen 3: recommendation

    private var recommendationStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Recommendation for you")
                    .font(.system(size: PlatonType.title, weight: .bold))
                    .tracking(PlatonType.trackingPageTitle)
                    .lineSpacing(-2)
                Text("Based on your overall nutrition and weight data trends.")
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .lineSpacing(16 * 0.35)
                    .foregroundStyle(PlatonColor.muted)

                recommendationCard

                switch recommendationState {
                case .adjustment:
                    Button("Accept New Target") { acceptRecommendation() }
                        .platonPrimary()
                        .disabled(profile == nil)
                    Button("Keep Current Target") { recordAndDismiss(appliedChange: nil) }
                        .platonSecondary()
                        .disabled(profile == nil)
                case .keep:
                    Button("Keep Current Target") { recordAndDismiss(appliedChange: nil) }
                        .platonPrimary()
                        .disabled(profile == nil)
                case .noVerdict, .noTarget:
                    Button("Record check-in") { recordAndDismiss(appliedChange: nil) }
                        .platonPrimary()
                        .disabled(profile == nil)
                }
                Button("Adjust Target Manually") { adjustManually() }
                    .font(.system(size: PlatonType.body, weight: .semibold))
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(profile == nil)
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonSheetTopChrome(title: "Weekly check-in", onBack: { step = .summary }) { EmptyView() }
    }

    private var recommendationCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                switch recommendationState {
                case .adjustment, .keep:
                    HStack(spacing: PlatonLayout.gapRow) {
                        Image(systemName: "target")
                            .font(.system(size: 20))
                            .foregroundStyle(PlatonColor.accent)
                        Text(recommendationState == .adjustment ? "New Calorie Target" : "Your Calorie Target")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .foregroundStyle(PlatonColor.muted)
                    }
                    if let low = rangeLow, let high = rangeHigh {
                        Text("\(low) - \(high)")
                            .font(.system(size: PlatonType.title, weight: .bold))
                            .tracking(PlatonType.trackingPageTitle)
                            .monospacedDigit()
                    }
                    deltaLine
                    // Patch 206 (F200): accepting also rewrites
                    // protein/carbs/fat to the goal split — show
                    // the resulting macros BEFORE the user
                    // confirms, never redistribute silently.
                    if recommendationState == .adjustment, let profile, let target = newCentre {
                        let macros = GoalMacroSplit.split(for: profile.goal).macros(calories: target)
                        Text("New macros: \(macros.protein)g protein · \(macros.carbs)g carbs · \(macros.fat)g fat. Accepting replaces your current macro split with these.")
                            .font(.system(size: PlatonType.sub, weight: .semibold))
                            .lineSpacing(14 * 0.5)
                            .foregroundStyle(PlatonColor.text)
                    }
                    Text(recommendationExplainer)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                    HStack(spacing: 6) {
                        PlatonChip(text: confidencePillText, color: confidencePillColor)
                        Button {
                            showConfidenceInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("About this recommendation")
                        Spacer()
                    }
                    Text(confidenceBoxText)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.text)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.voltSoft)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM))
                case .noVerdict:
                    Text("No Recommendation Yet")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Text(guardReason ?? "Two weeks of weigh-ins are needed for a check-in verdict.")
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .lineSpacing(16 * 0.35)
                    Text("Saving records this check-in as “No verdict yet” — advisory only, nothing changes automatically.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                case .noTarget:
                    Text("No Target to Adjust Yet")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                        .foregroundStyle(PlatonColor.muted)
                    Text("Your calorie target can't be calculated yet — complete your profile and log your weight, then check in again.")
                        .font(.system(size: PlatonType.body, weight: .medium))
                        .lineSpacing(16 * 0.35)
                    Text("Saving records this check-in — advisory only, nothing changes automatically.")
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    /// The displayed range is centre ± 50, the standing UI rule
    /// from TDEE.swift's header note.
    private var rangeLow: Int? {
        switch recommendationState {
        case .adjustment: return newCentre.map { $0 - 50 }
        case .keep: return currentCentreInt.map { $0 - 50 }
        case .noVerdict, .noTarget: return nil
        }
    }

    private var rangeHigh: Int? {
        switch recommendationState {
        case .adjustment: return newCentre.map { $0 + 50 }
        case .keep: return currentCentreInt.map { $0 + 50 }
        case .noVerdict, .noTarget: return nil
        }
    }

    /// Q7 proposal: the delta line follows the verdict — red
    /// down-triangle for a decrease (the spec's case), green
    /// up-triangle for an increase, an on-pace line for keep.
    @ViewBuilder
    private var deltaLine: some View {
        switch recommendationState {
        case .adjustment:
            let delta = appliedDelta
            if delta < 0 {
                HStack(spacing: 6) {
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: PlatonType.caption))
                    Text("\(-delta) cal less than current")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                }
                .foregroundStyle(PlatonColor.danger)
            } else if delta > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: PlatonType.caption))
                    Text("\(delta) cal more than current")
                        .font(.system(size: PlatonType.sub, weight: .semibold))
                }
                .foregroundStyle(PlatonColor.volt)
            }
        case .keep:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
                Text("On pace — no change suggested.")
                    .font(.system(size: PlatonType.sub, weight: .semibold))
            }
            .foregroundStyle(PlatonColor.volt)
        case .noVerdict, .noTarget:
            EmptyView()
        }
    }

    private var recommendationExplainer: String {
        switch recommendationState {
        case .adjustment:
            return "Based on your energy intake and weight trends, we're adjusting your daily calorie target to keep you on pace with your goal."
        case .keep:
            return "Based on your energy intake and weight trends, you're on pace with your goal. Your daily calorie target stays where it is."
        case .noVerdict, .noTarget:
            return ""
        }
    }

    /// Q9 proposal: "DIALED IN" only when the TDEE estimate was
    /// blended with logged activity; otherwise the pill reads
    /// "ESTIMATE" so the card never overclaims confidence.
    private var confidencePillText: String {
        tdeeUsedBlend && estimatedTDEE != nil ? "DIALED IN" : "ESTIMATE"
    }

    private var confidencePillColor: Color {
        tdeeUsedBlend && estimatedTDEE != nil ? PlatonColor.volt : PlatonColor.amber
    }

    // Patch 151 (F79): the non-blended branch must match the
    // ESTIMATE pill and the info dialog — it must not claim
    // high confidence when the TDEE estimate was not blended.
    private var confidenceBoxText: String {
        if tdeeUsedBlend && estimatedTDEE != nil {
            return "Your consistent weigh-ins and food logs give us enough solid data to have high confidence in this adjustment. Keep logging at this pace and we'll continue refining your target as you progress."
        }
        return "Your weigh-ins and food logs give us useful data for this assessment, but confidence is limited: the TDEE estimate uses your profile activity level only, since no recent logged activity was available to blend in. Log cardio activity and keep logging at this pace to raise confidence as we refine your target."
    }

    private var confidenceInfoText: String {
        if tdeeUsedBlend && estimatedTDEE != nil {
            return "High confidence comes from consistent weigh-ins and food logs over the last two weeks, plus a TDEE estimate blended with your logged activity. Keep logging at this pace and we'll keep refining your target."
        }
        return "This recommendation uses two weeks of weigh-ins and a TDEE estimate from your profile activity level only, since no recent logged activity was available to blend in. Log cardio activity and consistent food logs to raise confidence."
    }

    // MARK: - Recording and applying (user confirms every change)

    /// Records this week's check-in with the same-week upsert
    /// CheckInPage uses, then exits the flow. Recording alone
    /// never changes a target.
    private func recordAndDismiss(appliedChange: Int?) {
        guard profile != nil else { return }
        recordCheckIn(appliedChange: appliedChange)
        dismiss()
    }

    private func recordCheckIn(appliedChange: Int?, accepted: Bool = false) {
        guard let profile else { return }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        // Patch 206 (F193): an accepted recommendation is marked
        // in the stored verdict so history can truthfully read
        // "applied" instead of "not applied automatically".
        let storedVerdict = (verdictText ?? "No verdict yet")
            + (accepted ? " Accepted — target updated." : "")
        if let existing = storedCheckIns.first(where: { $0.weekStartDate.isSameDay(as: weekStart) }) {
            existing.verdict = storedVerdict
            existing.appliedCalorieChange = appliedChange
        } else {
            modelContext.insert(CheckInRecord(
                weekStartDate: weekStart,
                verdict: storedVerdict,
                appliedCalorieChange: appliedChange
            ))
        }
        try? modelContext.save()
    }

    /// Accept (Q1): writes the new centre plus split-derived
    /// macros into the same four Profile fields the Nutrition
    /// targets override writes (all-set-or-nil invariant kept),
    /// records the check-in with the applied delta, and exits.
    /// The override can later be cleared from Settings → "Use
    /// the recommendation instead", exactly like any override.
    private func acceptRecommendation() {
        guard let profile, let target = newCentre else { return }
        let macros = GoalMacroSplit.split(for: profile.goal).macros(calories: target)
        profile.customCalorieCenter = Double(target)
        profile.customProteinTop = Double(macros.protein)
        profile.customCarbsTop = Double(macros.carbs)
        profile.customFatTop = Double(macros.fat)
        recordCheckIn(appliedChange: appliedDelta, accepted: true)
        dismiss()
    }

    /// Q6 proposal: records the check-in (the user did check
    /// in; the manual edit is follow-through), then opens the
    /// EXISTING Nutrition targets editor in a sheet. Closing
    /// the sheet exits the flow — the check-in is already
    /// recorded, so returning to Screen 3 would show a stale
    /// recommendation.
    private func adjustManually() {
        guard profile != nil else { return }
        recordCheckIn(appliedChange: nil)
        showManualTargets = true
    }
}

// MARK: - Summary card (Screen 1)

/// One expandable summary card: icon tile, label, bold value,
/// status pill, chevron; tapping expands the explainer inline
/// below a divider and flips the chevron. Geometry mirrors the
/// Progress summary cards (40pt link-soft icon tile, 17pt
/// chevron); the card itself is the shared `PlatonCard`.
private struct CheckInSummaryCard: View {
    var systemImage: String
    var label: String
    var value: String
    var pill: (text: String, color: Color, kind: PlatonChipKind)
    var isExpanded: Bool
    var onToggle: () -> Void
    var explainerHeading: String
    var explainerText: String

    var body: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onToggle) {
                    HStack(spacing: PlatonLayout.gap) {
                        ZStack {
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            Image(systemName: systemImage)
                                .font(.system(size: PlatonLayout.tileStandardGlyph))
                                .foregroundStyle(PlatonColor.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label)
                                .font(.system(size: PlatonType.footnote, weight: .semibold))
                                .foregroundStyle(PlatonColor.muted)
                            Text(value)
                                .font(.system(size: PlatonType.value, weight: .bold))
                                .monospacedDigit()
                        }
                        Spacer()
                        PlatonChip(text: pill.text, color: pill.color, kind: pill.kind)
                        Image(systemName: "chevron.down")
                            .font(.system(size: PlatonLayout.glyphChevron, weight: .medium))
                            .foregroundStyle(PlatonColor.faint)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            .animation(PlatonMotion.spring, value: isExpanded)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                if isExpanded {
                    Rectangle()
                        .fill(PlatonColor.line)
                        .frame(height: 1)
                        .padding(.top, 12)
                    Text(explainerHeading)
                        .platonEyebrow()
                        .padding(.top, PlatonLayout.gap)
                    Text(explainerText)
                        .font(.system(size: PlatonType.sub, weight: .medium))
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, 4)
                }
            }
        }
    }
}

// MARK: - Manual targets sheet (Q6)

/// The existing Nutrition targets editor, presented as a sheet
/// from the check-in flow. The editor itself is untouched; this
/// wrapper mirrors NutritionDetailPage's chrome (ScrollView +
/// sheet-top chrome + unsaved-edits discard guard) because the
/// detail page is private to SettingsView.swift. The sheet
/// paints no field background (sheet context, like the
/// FoodSearchView destinations).
private struct CheckInManualTargetsSheet: View {
    var profile: Profile

    @Environment(\.dismiss) private var dismiss
    @State private var dirty = false
    @State private var showDiscardAlert = false

    var body: some View {
        NavigationStack {
            ScrollView {
                NutritionTargetsDetailView(profile: profile, dirty: $dirty)
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .platonSheetTopChrome(title: "Nutrition targets", onBack: {
                if dirty {
                    showDiscardAlert = true
                } else {
                    dismiss()
                }
            }, paintsField: false) { EmptyView() }
            .overlay {
                if showDiscardAlert {
                    PlatonPopDialog(title: "Discard unsaved changes?", onClose: { showDiscardAlert = false }) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Your nutrition override edits have not been saved.")
                                .font(.system(size: PlatonType.body))
                                .lineSpacing(16 * 0.55)
                                .padding(.top, 8)
                            Button("Discard changes") {
                                showDiscardAlert = false
                                dirty = false
                                dismiss()
                            }
                            .platonPopStart()
                            .padding(.top, 14)
                            Button("Keep editing") { showDiscardAlert = false }
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .foregroundStyle(PlatonColor.text)
                                .padding(11)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(RoundedRectangle(cornerRadius: PlatonLayout.radiusM).stroke(PlatonColor.line, lineWidth: 1))
                                .padding(.top, 14)
                        }
                    }
                }
            }
            // Patch 206 (F194): swipe-down respects the same
            // discard guard as the back button — unsaved edits
            // can't be discarded by a stray swipe.
            .interactiveDismissDisabled(dirty)
            .onDisappear { dirty = false }
        }
    }
}
