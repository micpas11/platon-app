import SwiftUI
import SwiftData

// MARK: - Weekly check-in flow (Patch 119; Patch 255 all six
// review recommendations, Dec 15, 2026)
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
    /// Raw weigh-ins (Patch 255.1): the verdict reads trailing
    /// 7-day windows ending on the due day, computed in Logic
    /// (`checkInTrailingWindows`) — calendar-week medians made
    /// a Monday check-in read a one-day-old week.
    var weighIns: [(date: Date, weightLbs: Double)] = []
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
    /// The week recording keys to (Patch 255, rec 3): the due
    /// week from Dashboard, which may be last week when the
    /// check-in day was missed across a rollover. Nil falls
    /// back to the current week.
    var recordWeekStart: Date? = nil
    /// The due DAY (Patch 255.1): the trailing 7-day window
    /// ends here even when recorded late. Nil = today.
    var windowEndDate: Date? = nil
    /// Patch 643: a check-in record already exists for the
    /// due week. Passed in because the snapshot is computed
    /// in init, before the @Query below can be read; the
    /// presenting tab owns that query. With no week stamp
    /// beside the calibration prior, this record is the
    /// provenance that the prior may already include this
    /// week's blend under the old estimator.
    var hasRecordForDueWeek: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Stored check-ins, for the same-week upsert CheckInPage
    /// uses: recording never inserts a second record for the
    /// same week.
    @Query private var storedCheckIns: [CheckInRecord]
    /// Patch 284: photo sets for the visual check-in prompt.
    @Query private var photoSets: [ProgressPhotoSet]

    @State private var step: CheckInFlowStep = .summary
    @State private var expandedCards: Set<Int> = []
    @State private var showManualTargets = false
    /// Patch 255 (rec 6): the manual path records on SAVE, once.
    @State private var manualRecorded = false
    /// Patch 295: cancelling the manual editor returns to
    /// the recommendation; only an actual save exits.
    @State private var manualTargetsSaved = false
    @State private var showSaveFailed = false
    /// Patch 513: Accept could not price macros (no trend
    /// weight) — nothing applied, nothing recorded, the
    /// check-in stays due, and the dialog names the
    /// missing input instead of consuming the week.
    @State private var showMissingTrendWeight = false
    @State private var showConfidenceInfo = false
    /// Patch 284: visual prompt dismissed for this flow only;
    /// it returns next check-in if still due.
    @State private var visualPromptDismissed = false

    // MARK: - Snapshot (Patch 259: computed once)
    //
    // Every render used to recompute windows, food totals
    // (over ALL food entries, dayStart + contains per entry,
    // several times per card), evaluation and intake — the
    // tap-to-open and expand lag. Inputs are fixed for the
    // flow's lifetime, so compute once in init, single pass,
    // date-range check before any Calendar work.
    private struct Snapshot {
        var windows: (current: CheckInWindow, prior: CheckInWindow)
        var loggedFoodDayCount: Int
        /// Patch 374: days complete enough to guide from (at
        /// least half the current centre; any logged day when
        /// no centre exists). Four 100-Cal days used to pass
        /// the food gate and drive a full step.
        var completeFoodDayCount: Int
        var averageIntake: Double?
        var evaluation: CheckInEvaluation
        /// Patch 374: intake + trend calibrated TDEE, when the
        /// 28-day data supports it.
        var calibration: CheckInCalibration?
        /// Patch 482: why calibration could not run, named
        /// in the evidence instead of silence.
        var calibrationNote: String?
        /// Patch 643: the stored prior was priced by the
        /// old estimator and discarded for one fresh blend
        /// from the centre anchor; the evidence line says
        /// so — the change is labelled, never silent.
        var calibrationRepriced: Bool
    }
    private let snapshot: Snapshot

    init(profile: Profile? = nil,
         weighIns: [(date: Date, weightLbs: Double)] = [],
         weighInDates: [Date] = [],
         foodEntries: [FoodEntry] = [],
         estimatedTDEE: Double? = nil,
         tdeeUsedBlend: Bool = false,
         currentCalorieCenter: Double? = nil,
         recordWeekStart: Date? = nil,
         windowEndDate: Date? = nil,
         hasRecordForDueWeek: Bool = false) {
        self.profile = profile
        self.weighIns = weighIns
        self.weighInDates = weighInDates
        self.foodEntries = foodEntries
        self.estimatedTDEE = estimatedTDEE
        self.tdeeUsedBlend = tdeeUsedBlend
        self.currentCalorieCenter = currentCalorieCenter
        self.recordWeekStart = recordWeekStart
        self.windowEndDate = windowEndDate
        self.hasRecordForDueWeek = hasRecordForDueWeek
        let dueDay = windowEndDate ?? Date()
        let windows = checkInTrailingWindows(weighIns: weighIns, endingOn: dueDay)
        let start = windows.current.start
        let endExclusive = Calendar.current.date(byAdding: .day, value: 1, to: windows.current.end) ?? windows.current.end
        var totals: [Date: Double] = [:]
        // Patch 374: 28 days of intake for calibration, same
        // single pass; the 7-day summary reads its slice.
        let calibrationStart = Calendar.current.date(byAdding: .day, value: -27, to: windows.current.end) ?? start
        for entry in foodEntries where entry.date >= calibrationStart && entry.date < endExclusive {
            totals[entry.date.dayStart, default: 0] += entry.calories
        }
        let logged = totals.filter { $0.key >= start && $0.value > 0 }
        let completeThreshold = currentCalorieCenter.map { $0 * 0.5 } ?? 0
        let completeCount = logged.values.filter { $0 >= completeThreshold }.count
        // Patch 374: pace priced at the goal ceiling everywhere,
        // so an imported 2 lb/week bulk no longer chases a rate
        // the calorie math never funded.
        let rate: Double? = profile.map {
            let pace = min(max($0.paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: $0.goal, weightLbs: windows.current.medianLbs))
            switch $0.goal {
            case .loseFat: return -pace
            case .leanBulk: return pace
            case .maintain: return 0
            }
        }
        // Patch 374 calibration inputs: trend rate (Patch
        // 638: regression-first, see below) and daily intake
        // over the trailing 28 days.
        var calibration: CheckInCalibration? = nil
        var calibrationNote: String? = nil
        var calibrationRepriced = false
        if let profile, let centre = currentCalorieCenter {
            // Patch 638: one estimator — the regression
            // rate every TDEE surface uses, median windows
            // only as the sparse fallback (Logic helper).
            // Calibration previously priced the median rate
            // first and disagreed with Estimated TDEE on
            // the same logs (~1,748 vs ~1,877, Dec 29).
            // Patch 673: keep WHICH estimator priced it —
            // only a regression-priced observed burn may
            // overrule a version-2 prior stamp (below).
            let rateEstimate = checkInCalibrationRateEstimate(
                weighIns: weighIns, endingOn: dueDay)
            let rate28 = rateEstimate?.ratePerWeek
            let dailyIntake: [(daysAgo: Int, kcal: Double)] = totals.compactMap { day, kcal in
                guard let daysAgo = Calendar.current.dateComponents(
                    [.day], from: day, to: windows.current.end
                ).day else { return nil }
                return (daysAgo: daysAgo, kcal: kcal)
            }
            // Prior expenditure implied by the live centre and
            // goal, so a hand-set target calibrates from itself,
            // not from the formula estimate it replaced.
            let pace = min(max(profile.paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: profile.goal, weightLbs: windows.current.medianLbs))
            let goalDelta: Double
            switch profile.goal {
            case .loseFat: goalDelta = -500 * pace
            case .maintain: goalDelta = 0
            case .leanBulk: goalDelta = 500 * pace
            }
            // Patch 420 (trap #5): prior is the PERSISTED
            // calibrated logged TDEE from the last recorded
            // check-in, not re-derived from today's centre —
            // re-anchoring weekly re-blended the same 28 days
            // and ratcheted 300/week regardless of confidence.
            let storedPrior = UserDefaults.standard.double(forKey: "platon.calibratedLoggedTDEE")
            // Patch 637: the prior advances once per
            // due-week. If this due-week already recorded
            // (stamp matches), re-opening shows the same
            // recommendation — the same data never blends
            // twice. Next due-week blends again from the
            // advanced prior.
            // Patch 643: the stamp now carries the estimator
            // version that priced the prior (2 = Patch 638
            // regression-first; absent = the old median
            // estimator). A stale prior is discarded for
            // ONE fresh blend from the no-prior anchor
            // (centre − goal delta: 1,900 for Michael,
            // blending observed ~1,877 to a centre of about
            // 1,890) instead of freezing the contaminated
            // ~1,830 or decaying toward it for weeks.
            // Patch 673: the phone still read 1,830 after
            // 643, so the decision no longer trusts the
            // stamp alone — an unstamped prior always
            // reprices (643 let one with no week stamp and
            // no due-week record blend through), and a
            // version-2 prior whose value cannot be a blend
            // of today's anchor and today's regression
            // observed burn reprices too (version 2 was
            // also stamped for median-fallback pricing).
            // Recording stamps version 3, so the fresh
            // blend happens exactly once. Decision logic
            // lives in Logic (`checkInCalibrationPrior`)
            // so it is testable; nothing persists until
            // the check-in records.
            let dueWeekStart = recordWeekStart
                ?? Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
            let priorStamp = UserDefaults.standard.double(
                forKey: "platon.calibratedLoggedTDEEWeek")
            // Patch 673: today's observed burn, priced
            // before the prior decision so the decision can
            // value-check the stored prior against it. The
            // same `loggedTDEE` the calibration below
            // recomputes internally — one estimator, the
            // regression rate when data supports it.
            let observedTDEE = Platon.loggedTDEE(
                dailyIntake: dailyIntake, ratePerWeek: rate28)?.tdee
            let priorDecision = checkInCalibrationPrior(
                storedPrior: storedPrior,
                stampWeekStart: priorStamp > 0
                    ? Date(timeIntervalSince1970: priorStamp) : nil,
                estimatorVersion: UserDefaults.standard.integer(
                    forKey: "platon.calibratedLoggedTDEEEstimatorVersion"),
                dueWeekStart: dueWeekStart,
                hasRecordForDueWeek: hasRecordForDueWeek,
                anchorTDEE: centre - goalDelta,
                observedTDEE: observedTDEE,
                observedIsRegression: rateEstimate?.isRegression ?? false)
            calibration = checkInCalibration(
                dailyIntake: dailyIntake,
                currentCentre: centre,
                priorTDEE: priorDecision.priorTDEE,
                goal: profile.goal,
                paceLbsPerWeek: pace,
                ratePerWeek: rate28,
                sex: profile.sex,
                alreadyCalibrated: priorDecision.alreadyCalibrated
            )
            // Label the reprice only when a calibration
            // actually priced from the anchor; with no
            // calibration the formula note below speaks.
            calibrationRepriced = priorDecision.repriced && calibration != nil
            if calibration == nil {
                calibrationNote = rate28 == nil
                    ? "Your burn estimate still uses the starting formula: it needs weigh-ins on 10 or more days over the last 3 weeks before your logs can set it."
                    : "Your burn estimate still uses the starting formula: it needs 10 or more complete food-log days over the last 28 days before your logs can set it."
            }
        }
        snapshot = Snapshot(
            windows: windows,
            loggedFoodDayCount: logged.count,
            completeFoodDayCount: completeCount,
            averageIntake: checkInWeightedIntake(dailyKcal: Array(logged.values), calorieCenter: currentCalorieCenter),
            evaluation: {
                // Patch 420: 21-day robust regression rate
                // when data supports it (~2.7x as precise as
                // two medians), noise-scaled keep band;
                // median windows remain the sparse fallback.
                let band = checkInKeepBand(weighInDaysPerWindow: min(windows.current.loggedDays, windows.prior.loggedDays))
                // Patch 443: a regression verdict needs recent
                // data too — 10 weigh-in days ending two weeks
                // ago must not verdict this week.
                if windows.current.loggedDays >= 3,
                   let regression = checkInRegressionRate(weighIns: weighIns, endingOn: dueDay),
                   let target = rate {
                    let verdict: CheckInVerdict = abs(regression - target) <= band ? .keep
                        : regression < target - band ? .increaseCalories : .decreaseCalories
                    return CheckInEvaluation(verdict: verdict, block: nil, ratePerWeek: regression, separationDays: 21)
                }
                let base = evaluateTrailingCheckIn(current: windows.current, prior: windows.prior, targetRateLbsPerWeek: rate)
                guard let baseRate = base.ratePerWeek, let target = rate else { return base }
                let verdict: CheckInVerdict = abs(baseRate - target) <= band ? .keep
                    : baseRate < target - band ? .increaseCalories : .decreaseCalories
                return CheckInEvaluation(verdict: verdict, block: nil, ratePerWeek: baseRate, separationDays: base.separationDays)
            }(),
            calibration: calibration,
            calibrationNote: calibrationNote,
            calibrationRepriced: calibrationRepriced
        )
    }

    // MARK: - Window statistics (trailing 7 days, Patch 255.1)

    /// The summary + verdict window: the trailing 7 days
    /// ending on the due day (Patch 255.1 — Patch 255's
    /// calendar week left a Monday check-in with one day of
    /// data). Prior window is the 7 days before that.
    private var windows: (current: CheckInWindow, prior: CheckInWindow) { snapshot.windows }

    private var summaryWeekLabel: String {
        let start = windows.current.start.formatted(.dateTime.month(.abbreviated).day())
        let end = windows.current.end.formatted(.dateTime.month(.abbreviated).day())
        return "Last 7 days · \(start)–\(end)"
    }

    private var weighInDayCount: Int { windows.current.loggedDays }

    private var loggedFoodDayCount: Int { snapshot.loggedFoodDayCount }

    /// 80%-day weighted average intake (Patch 255, rec 4),
    /// from the snapshot.
    private var averageIntake: Double? { snapshot.averageIntake }

    // MARK: - Verdict (shared guards, Patch 206 F155)

    /// Trailing-window guard evaluation (Patch 255.1):
    /// both 7-day windows need 3+ logged days; rate scaled
    /// by centre separation (`evaluateTrailingCheckIn`).
    private var evaluation: CheckInEvaluation { snapshot.evaluation }

    private var targetRate: Double? {
        guard let profile else { return nil }
        // Patch 374: ceiling-capped pace, matching the snapshot.
        let pace = min(max(profile.paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: profile.goal, weightLbs: windows.current.medianLbs))
        switch profile.goal {
        case .loseFat: return -pace
        case .leanBulk: return pace
        case .maintain: return 0
        }
    }

    private var calibration: CheckInCalibration? { snapshot.calibration }
    private var calibrationNote: String? { snapshot.calibrationNote }
    private var calibrationRepriced: Bool { snapshot.calibrationRepriced }

    private var verdict: CheckInVerdict { evaluation.verdict }

    /// The stored verdict strings, identical to CheckInPage's, so
    /// history and CSV export read the same wording from both
    /// entry points.
    /// Computed step (Patch 255, rec 4): rate-error-derived,
    /// clamped 50...300 kcal/day, replacing fixed ±150
    /// (`checkInComputedStepKcal`). Signed; 0 when keeping or
    /// when no rate is computable.
    private var computedStep: Int {
        guard let rate = evaluation.ratePerWeek, let target = targetRate else { return 0 }
        let days = min(windows.current.loggedDays, windows.prior.loggedDays)
        return checkInComputedStepKcal(
            ratePerWeek: rate, targetRateLbsPerWeek: target,
            keepBandLbsPerWeek: checkInKeepBand(weighInDaysPerWindow: days),
            weighInDaysPerWindow: days)
    }

    private var verdictText: String? {
        // Patch 462: transition steps name themselves in
        // history, so a +100 reverse step never reads as a
        // generic verdict move.
        if transitionStep != nil, let origin = transitionOrigin {
            let label = origin == .loseFat ? "reverse transition" : "step-down transition"
            if appliedDelta > 0 { return "Increase calories by \(appliedDelta) Cal/day (\(label) step)." }
            if appliedDelta < 0 { return "Decrease calories by \(-appliedDelta) Cal/day (\(label) step)." }
            return "Keep calories as they are (\(label) held)."
        }
        // Patch 343: guidance wording wins over the raw verdict.
        if guidance == .adherenceHold {
            return "Keep your calories as they are. You're already eating past your target, so the goal this week is to hit the target you have."
        }
        switch verdict {
        case .keep:
            // Patch 374: calibration can move the centre even
            // on an on-pace week (eating well under centre with
            // a stable trend means the centre, not adherence,
            // is wrong) — wording follows the actual delta.
            if appliedDelta > 0 { return "Increase calories by \(appliedDelta) Cal/day." }
            if appliedDelta < 0 { return "Decrease calories by \(-appliedDelta) Cal/day." }
            return "Keep calories as they are."
        // Patch 280 (D2): wording follows the ACTUAL signed
        // delta — the intake floor can flip/zero it.
        case .increaseCalories, .decreaseCalories:
            if appliedDelta > 0 { return "Increase calories by \(appliedDelta) Cal/day." }
            if appliedDelta < 0 { return "Decrease calories by \(-appliedDelta) Cal/day." }
            return "Keep calories as they are."
        case .notEnoughData:
            if calibration != nil {
                if appliedDelta > 0 { return "Increase calories by \(appliedDelta) Cal/day." }
                if appliedDelta < 0 { return "Decrease calories by \(-appliedDelta) Cal/day." }
                return "Keep calories as they are."
            }
            return nil
        }
    }

    /// The guard explanation shown when no verdict is computable
    /// (CheckInPage's guard copy, reused).
    private var guardReason: String? {
        if case .needFoodLog(let days) = guidance {
            return "Only \(days) food-log day\(days == 1 ? "" : "s") in the last 7 days. An adjustment needs at least 4 logged days so it guides from what you actually ate, not just the scale."
        }
        switch evaluation.block {
        case .gapWeek:
            return "The two 7-day windows are not next to each other, so comparing them would not be a one-week rate. Keep weighing in, then check in again."
        case .stale:
            return "Recent weigh-ins are missing. Log weigh-ins over the next few days, then check in again."
        case .latestPartial(let days):
            return "Only \(days) day\(days == 1 ? "" : "s") with weigh-ins in the last 7 days. Log weigh-ins on at least 3 days in a 7-day window, then check in again."
        case .priorPartial(let days):
            return "Only \(days) day\(days == 1 ? "" : "s") with weigh-ins in the 7 days before that, so it can't be compared fairly. Log weigh-ins on at least 3 days in each 7-day window, then check in again."
        case .notEnoughWeeks, nil:
            return "Two 7-day windows of weigh-ins are needed for a check-in verdict."
        }
    }

    /// Exact missing input (Patch 255, rec 1): badge naming
    /// what is needed, e.g. "NEED 1 MORE WEIGH-IN DAY".
    private var missingInputBadge: String? {
        if case .needFoodLog(let days) = guidance {
            let needed = max(4 - days, 1)
            return "NEED \(needed) MORE FOOD-LOG DAY\(needed == 1 ? "" : "S")"
        }
        switch evaluation.block {
        case .latestPartial(let days), .priorPartial(let days):
            let needed = max(3 - days, 1)
            return "NEED \(needed) MORE WEIGH-IN DAY\(needed == 1 ? "" : "S")"
        case .notEnoughWeeks:
            return "NEED 2 WEEKS OF WEIGH-INS"
        case .gapWeek:
            return "NEED RECENT WEIGH-INS"
        case .stale:
            return "NEED RECENT WEIGH-INS"
        case nil:
            return nil
        }
    }

    /// Return-when copy (Patch 255, rec 1): nothing is
    /// recorded, so the check-in stays due until the data
    /// exists — say exactly when to come back.
    private var returnWhenText: String {
        if case .needFoodLog = guidance {
            return "Nothing is recorded yet, so this check-in stays due. This check-in reads the 7 days ending on its due day, so backfill any missing food logs in that window — or it re-reads fresh on your next check-in day."
        }
        switch evaluation.block {
        case .latestPartial:
            // Patch 454: dropped the unused `needed` local
            // (Xcode warning); the copy never named the count.
            return "Nothing is recorded yet, so this check-in is still due. It looks at the 7 days ending on its due day. Add any missing weigh-ins from that week, or wait and it will look at a fresh week on your next check-in day."
        case .priorPartial:
            return "Nothing is recorded yet, so this check-in is still due. Keep weighing in. Once you have at least 3 weigh-in days in each of the last two weeks, come back and we'll have a recommendation for you."
        case .gapWeek, .stale, .notEnoughWeeks, nil:
            return "Nothing is recorded yet, so this check-in is still due. Log your weight on at least 3 days in each of the last two weeks, then come back."
        }
    }

    /// Evidence line (Patch 255, rec 2): both compared week
    /// trends and the rate vs target, shown in the flow (the
    /// edit page already computed this; the flow never did).
    /// User-visible wording is "trend", never "median".
    private var evidenceText: String? {
        guard let priorMedian = windows.prior.medianLbs,
              let currentMedian = windows.current.medianLbs,
              let target = targetRate else { return nil }
        func range(_ window: CheckInWindow) -> String {
            "\(window.start.formatted(.dateTime.month(.abbreviated).day()))–\(window.end.formatted(.dateTime.month(.abbreviated).day()))"
        }
        let kg = profile?.unitsWeight == .kilograms
        let unit = kg ? "kg" : "lbs"
        func shown(_ lbs: Double) -> Double { kg ? lbs * 0.45359237 : lbs }
        var text = "Trend: prior 7 days (\(range(windows.prior))) \(shown(priorMedian).cleanNumber) \(unit) → last 7 days (\(range(windows.current))) \(shown(currentMedian).cleanNumber) \(unit)."
        if let rate = evaluation.ratePerWeek {
            text += " Rate \(rate >= 0 ? "+" : "")\(shown(rate).cleanNumber) \(unit)/week; target \(target >= 0 ? "+" : "")\(shown(target).cleanNumber) \(unit)/week."
        }
        if let averageIntake {
            text += " You ate an average of \(cappedInt(averageIntake)) Cal a day. Days where you logged at least 80% of your target count more."
        }
        if let calibration {
            // Patch 420 honest label: intake is self-reported
            // (underreports 12-21% vs DLW), so this is
            // calibrated LOGGED TDEE — the right target in
            // logged calories, not measured expenditure.
            text += " Based on your logs, you burn about \(cappedInt(calibration.observedTDEE)) Cal a day. That's from \(calibration.eligibleDays) days of complete food logging over the last 28 days, where you ate an average of \(cappedInt(calibration.averageIntake)) Cal a day."
            // Patch 643: a repriced prior names itself —
            // the centre moved because the estimator
            // changed, not because the logs did.
            if calibrationRepriced {
                text += " Burn estimate repriced with the updated method."
            }
        }
        if calibration == nil, let calibrationNote {
            text += " \(calibrationNote)"
        }
        // Patch 462: the transition explains itself beside
        // the trend evidence it was guarded by.
        if let transitionText {
            text += " \(transitionText)"
        }
        // Patch 420 mesocycle/cycle-aware annotation: peak
        // and deload weeks shift glycogen/water, and luteal
        // retention (~0.4 kg) can read as fat change in a
        // 7-vs-7 comparison. Annotate, never silently adjust.
        if let profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate {
            let phaseNow = phase(startDate: start, today: windowEndDate ?? Date(),
                                 hardWeeks: profile.mesocycleHardWeeks,
                                 deloadWeeks: profile.mesocycleDeloadWeeks,
                                 extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            if phaseNow == .deload {
                text += " It's a deload week, so your weight may hold extra water and hide fat loss this week."
            } else if phaseNow == .peak {
                text += " It's a peak week, so soreness and water weight can move your weight up or down this week."
            }
        }
        if profile?.cycleTrackingEnabled == true, profile?.sex == .female {
            text += " Your cycle can shift your water weight from week to week. Looking at 28 days smooths most of that out."
        }
        return text
    }

    /// Snapshot frozen into the record at record time (Patch
    /// 255, rec 6), so history stays auditable.
    private var evidenceSnapshotText: String {
        var parts: [String] = []
        if let evidenceText { parts.append(evidenceText) }
        parts.append("\(summaryWeekLabel): \(weighInDayCount) weigh-in day\(weighInDayCount == 1 ? "" : "s"), \(loggedFoodDayCount) food-log day\(loggedFoodDayCount == 1 ? "" : "s").")
        if let estimatedTDEE { parts.append("Estimated TDEE ~\(estimatedTDEE.macroWholeNumber) Cal.") }
        if appliedDelta != 0 { parts.append("Suggested step \(appliedDelta > 0 ? "+" : "")\(appliedDelta) Cal/day.") }
        if let guardReason, verdict == .notEnoughData { parts.append(guardReason) }
        return parts.joined(separator: " ")
    }

    // MARK: - Recommendation (Patch 255: computed step)

    private func roundToTen(_ value: Double) -> Int {
        Int((value / 10).rounded()) * 10
    }

    // MARK: - Phase transition step (Patch 462)
    //
    // An in-progress move into maintenance (reverse up from a
    // cut, step down from a bulk) proposes its next 100-Cal
    // step here, ahead of calibration/verdict centres: the
    // transition IS the plan the user accepted at goal change.
    // Gates: maintain goal, stored origin/destination, 4+
    // complete food-log days, a trend rate to guard with, and
    // actual intake near the current step (a step the user is
    // not eating near yet is adherence, not transition).
    // Calibration reprices the destination when it exists —
    // logged maintenance beats the formula estimate the plan
    // started from.
    private var transitionOrigin: Goal? {
        guard let profile, profile.goal == .maintain,
              let raw = profile.transitionOriginGoalRaw,
              let origin = Goal(rawValue: raw),
              origin == .loseFat || origin == .leanBulk,
              profile.transitionDestinationCentre != nil
        else { return nil }
        return origin
    }

    private var transitionStep: (centre: Int, completes: Bool)? {
        guard let profile, let origin = transitionOrigin,
              let current = currentCalorieCenter,
              let storedDestination = profile.transitionDestinationCentre,
              snapshot.completeFoodDayCount >= 4,
              let intake = averageIntake
        else { return nil }
        switch origin {
        case .loseFat:
            guard intake >= current - 150 else { return nil }
        case .leanBulk:
            guard intake <= current + 150 else { return nil }
        case .maintain:
            return nil
        }
        let destination = calibration?.observedTDEE ?? storedDestination
        let days = min(windows.current.loggedDays, windows.prior.loggedDays)
        return goalTransitionNextCentre(
            origin: origin,
            currentCentre: current,
            destinationCentre: destination,
            ratePerWeek: evaluation.ratePerWeek ?? calibration?.ratePerWeek,
            keepBandLbsPerWeek: checkInKeepBand(weighInDaysPerWindow: days)
        )
    }

    private var transitionText: String? {
        guard let origin = transitionOrigin, let step = transitionStep,
              let current = currentCentreInt else { return nil }
        let delta = step.centre - current
        switch origin {
        case .loseFat:
            if delta > 0 {
                return step.completes
                    ? "Coming out of your cut: this last +\(delta) Cal step gets you to your estimated maintenance. Accept it and you're done bringing calories up — normal check-ins take it from there."
                    : "Coming out of your cut: +\(delta) Cal this week, still working up toward your estimated maintenance. Your weight isn't climbing too fast, so you're good for the next step."
            }
            return step.completes
                ? "You're done coming out of your cut. Your target is already at your estimated maintenance, so no step is needed."
                : "We'll hold off this week. Your weight is already going up, so your calories stay where they are instead of adding another 100."
        case .leanBulk:
            if delta < 0 {
                return step.completes
                    ? "Coming out of your bulk: this last \(delta) Cal step gets you to your estimated maintenance. Accept it and you're done bringing calories down — normal check-ins take it from there."
                    : "Coming out of your bulk: \(delta) Cal this week, still working down toward your estimated maintenance. Your weight isn't dropping too fast, so you're good for the next step."
            }
            return step.completes
                ? "You're done coming out of your bulk. Your target is already at your estimated maintenance, so no step is needed."
                : "We'll hold off this week. Your weight is already going down, so your calories stay where they are instead of cutting another 100."
        case .maintain:
            return nil
        }
    }

    /// The proposed new centre: the current centre moved by
    /// the computed advisory step (Patch 255, rec 4), rounded
    /// to the nearest 10 like `calorieTargetCenter`. Nil when
    /// there is no verdict or no current centre to move from.
    private var newCentre: Int? {
        guard let current = currentCalorieCenter else { return nil }
        // Patch 462: an active phase transition's next step
        // wins over calibration/verdict centres (floored/capped
        // like every recommendation).
        if let transitionStep {
            return min(max(transitionStep.centre, recommendedCalorieFloor(sex: profile?.sex)), 8000)
        }
        // Patch 420: calibration is no longer discarded when
        // the weekly verdict lacks data — 28 good days stand
        // on their own (the food gate below still applies).
        if verdict == .notEnoughData, calibration == nil { return nil }
        // Patch 374: calibrated centre wins when the 28-day
        // intake + trend data supports it — including on an
        // on-pace week, where it corrects a centre the data
        // has already disproved. Bounded/floored in Logic.
        if let calibration {
            return calibration.desiredCentre
        }
        switch verdict {
        case .keep:
            // Floor applies even to Keep: a sub-floor centre is
            // raised to the recommendation floor, never pinned.
            return min(max(roundToTen(current), recommendedCalorieFloor(sex: profile?.sex)), 8000)
        case .increaseCalories, .decreaseCalories:
            // Patch 259 floor: never recommend a centre below
            // actual weighted intake when intake is already
            // below target (avg 1487 -> was recommending
            // 1420-1520, -300 cap).
            return checkInRecommendedCentre(currentCentre: current, step: computedStep, weightedAvgIntake: averageIntake, sex: profile?.sex)
        case .notEnoughData: return nil
        }
    }

    private var currentCentreInt: Int? {
        currentCalorieCenter.map { Int($0.rounded()) }
    }

    /// The actually applied delta (new centre minus current
    /// centre): the computed step when the current centre is
    /// already a multiple of 10, slightly less/more when
    /// rounding binds on a custom centre.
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

    /// Patch 343: intake-aware guidance over the raw verdict.
    /// Patch 374: the food gate counts complete-enough days,
    /// and strong calibration data bypasses the adherence
    /// hold — intake far from target over 28 complete days is
    /// the measurement, not non-adherence.
    private var guidance: CheckInGuidance {
        let base = checkInGuidance(
            verdict: verdict,
            loggedFoodDays: snapshot.completeFoodDayCount,
            averageIntake: averageIntake,
            currentCentre: currentCalorieCenter
        )
        // Patch 420: calibration bypasses only the adherence
        // hold (intake far from centre over 28 days IS the
        // measurement); a current-week food-log collapse
        // still blocks — old data must not override it.
        if calibration != nil, base == .adherenceHold {
            return .proceed
        }
        // Patch 462: a transition step already passed its own
        // intake-near-current gate; the adherence hold would
        // only double-block the accepted plan.
        if transitionStep != nil, base == .adherenceHold {
            return .proceed
        }
        return base
    }

    private var recommendationState: RecommendationState {
        if verdict == .notEnoughData, calibration == nil { return .noVerdict }
        guard newCentre != nil, currentCentreInt != nil else { return .noTarget }
        // Patch 343: too little intake data to adjust from —
        // no recommendation, nothing records, stays due.
        if case .needFoodLog = guidance { return .noVerdict }
        // Adherence hold and sub-25 deltas keep the target.
        if guidance == .adherenceHold { return .keep }
        // Patch 374: final delta decides, so calibration can
        // adjust an on-pace week and a floored sub-floor centre
        // reads as the adjustment it is.
        return abs(appliedDelta) < 25 ? .keep : .adjustment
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
            return ("GREAT WEIGH-IN FREQUENCY", "You've been consistent over the last 7 days. That gives us the best information to adjust your calories accurately.")
        case .good:
            return ("GOOD WEIGH-IN FREQUENCY", "You've been fairly consistent over the last 7 days. More weigh-ins would help us adjust your calories more accurately.")
        case .low:
            return ("FEW WEIGH-INS", "Only \(weighInDayCount) day\(weighInDayCount == 1 ? "" : "s") with weigh-ins in the last 7 days. Weigh-ins help us adjust your calories accurately — try to log your weight most mornings.")
        case .none:
            return ("NO WEIGH-INS", "No weigh-ins in the last 7 days.")
        }
    }

    private var foodLogExplainer: (heading: String, text: String) {
        switch foodLogTier {
        case .great:
            // Patch 255 (rec 4): the 80%-day weighting now
            // exists in the engine, so the sentence renders.
            return ("GREAT NUTRITION LOGGING", "You've been consistent over the last 7 days. That gives us the best information to adjust your calories accurately. Days where you logged less than 80% of your calorie goal count less in the average, since they're usually incomplete logs.")
        case .good:
            return ("GOOD NUTRITION LOGGING", "You've been fairly consistent over the last 7 days. More logged days would help us adjust your calories more accurately.")
        case .low:
            return ("FEW FOOD LOGS", "Only \(loggedFoodDayCount) day\(loggedFoodDayCount == 1 ? "" : "s") with food logged in the last 7 days. Food logs help us adjust your calories accurately — try to log every meal.")
        case .none:
            return ("NO FOOD LOGGED", "No food logged in the last 7 days.")
        }
    }

    private var intakeExplainer: (heading: String, text: String) {
        guard let average = averageIntake, let target = currentCalorieCenter else {
            return ("NO FOOD LOGGED", "No food logged in the last 7 days. Log your meals and your average calories will show up here.")
        }
        let averageInt = cappedInt(average)
        let targetInt = cappedInt(target)
        let diff = averageInt - targetInt
        let direction: String
        if diff > 0 {
            direction = "was \(diff) Cal higher than your daily target of \(targetInt)"
        } else if diff < 0 {
            direction = "was \(-diff) Cal lower than your daily target of \(targetInt)"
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
            return ("HIGH CONFIDENCE", "TDEE is roughly how many calories you burn in a day. This number comes from your logs: what you ate over the last 28 days and how your weight trend moved. Keep logging and it stays accurate.")
        case .good:
            return ("STARTING ESTIMATE", "TDEE is roughly how many calories you burn in a day. This is only a starting estimate from your profile and activity level. Once you have enough food logs and weigh-ins, your logs set this number instead.")
        case .low:
            return ("STARTING ESTIMATE", "TDEE is roughly how many calories you burn in a day. This is only a starting estimate from your profile and activity level. Once you have enough food logs and weigh-ins, your logs set this number instead.")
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
            case .recommendation:
                recommendationStep
            }
        }
        .platonInstantTransition(value: step) // Patch 332: step swap cuts
        // Patch 567 (#9): on the recommendation step, back
        // means "back to the summary" — edge-swipe must not
        // pop the whole check-in instead.
        .background(PlatonInteractivePopGuard(disabled: step != .summary))
        .sheet(isPresented: $showManualTargets, onDismiss: {
            // Patch 295: cancel/discard stays in the flow.
            if manualTargetsSaved { dismiss() }
        }) {
            if let profile {
                PlatonInstantNavigationStack {
                    CheckInManualTargetsSheet(
                        profile: profile,
                        // Patch 634: on a verdict week a manual
                        // save concludes the check-in (Michael,
                        // Dec 29) — the editor labels it so.
                        // No-verdict/no-target weeks keep
                        // Patch 295: target only, stays due.
                        completesCheckIn: recommendationState == .adjustment
                            || recommendationState == .keep,
                        onSaved: {
                            manualTargetsSaved = true
                            recordManualSaveOnce()
                        })
                }
            }
        }
        .platonInstantTransition(value: showManualTargets) // Patch 324
        // Patch 572: not-enough-weigh-ins is a banner, not
        // a modal OK; the confidence explanation the user
        // asked for stays a native info alert (Patch 568).
        .overlay {
            if showMissingTrendWeight {
                PlatonFeedbackBanner(
                    message: "Not enough weigh-ins yet — your new target can't be priced without a weight trend. Log weigh-ins on at least 3 days in the last week, then check in again. Nothing was changed and this check-in stays due."
                ) { showMissingTrendWeight = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
            Color.clear.platonDialogHost()
                .platonNativeInfo(
                    isPresented: $showConfidenceInfo,
                    title: "About this recommendation",
                    message: confidenceInfoText,
                    clear: { showConfidenceInfo = false })
            if showSaveFailed {
                // Patch 565: non-modal banner, flow stays live.
                PlatonFeedbackBanner(
                    message: "Couldn't save — your check-in was not recorded. Try again."
                ) { showSaveFailed = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
        }
    }

    // MARK: - Screen 1: summary

    private var summaryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Your weekly weight & nutrition summary")
                    .platonFont(PlatonType.title, weight: .bold)
                    .tracking(PlatonType.trackingPageTitle)
                    .lineSpacing(-2)
                Text("Step 1 of 2 · \(summaryWeekLabel). Here's what we're using to inform your nutrition recommendation.")
                    .platonFont(PlatonType.body, weight: .medium)
                    .lineSpacing(PlatonType.body * 0.35)
                    .foregroundStyle(PlatonColor.muted)

                CheckInSummaryCard(
                    systemImage: "scalemass",
                    label: "Morning weigh-ins",
                    value: "\(weighInDayCount) of 7 days",
                    countBadge: "\(weighInDayCount)/7",
                    pill: pill(for: weighInTier, greatText: "GREAT", goodText: "GOOD", lowText: "LOW"),
                    isExpanded: expandedCards.contains(0),
                    onToggle: { toggleCard(0) },
                    explainerHeading: weighInExplainer.heading,
                    explainerText: weighInExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "fork.knife",
                    label: "Food logs",
                    value: "\(loggedFoodDayCount) of 7 days",
                    countBadge: "\(loggedFoodDayCount)/7",
                    pill: pill(for: foodLogTier, greatText: "GREAT", goodText: "GOOD", lowText: "LOW"),
                    isExpanded: expandedCards.contains(1),
                    onToggle: { toggleCard(1) },
                    explainerHeading: foodLogExplainer.heading,
                    explainerText: foodLogExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "flame.fill",
                    label: "Average calorie intake",
                    value: averageIntake.map { "\(cappedInt($0)) Cal/day" } ?? "No logs yet",
                    pill: pill(for: intakeTier, greatText: "GOOD", goodText: "GOOD", lowText: "OFF PACE"),
                    isExpanded: expandedCards.contains(2),
                    onToggle: { toggleCard(2) },
                    explainerHeading: intakeExplainer.heading,
                    explainerText: intakeExplainer.text
                )
                CheckInSummaryCard(
                    systemImage: "bolt.fill",
                    label: "Estimated TDEE",
                    value: estimatedTDEE.map { "~\( $0.macroWholeNumber) Cal" } ?? "—",
                    pill: pill(for: tdeeTier, greatText: "HIGH CONF.", goodText: "LOW CONF.", lowText: "LOW CONF."),
                    isExpanded: expandedCards.contains(3),
                    onToggle: { toggleCard(3) },
                    explainerHeading: tdeeExplainer.heading,
                    explainerText: tdeeExplainer.text
                )

                visualCheckInPrompt

                // Patch 681: actions rest above the pill
                // (fill below), not stranded mid-page.
                Spacer(minLength: 0)
                Button("See recommendation") { step = .recommendation }
                    .platonPrimary()
                Button("Review food logs") { openFoodLogs() }
                    .platonSecondary()
            }
            .platonFillMinHeight(top: PlatonLayout.margin,
                                 bottom: PlatonLayout.tabPillClearance)
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonViewportFill()
        .platonSheetTopChrome(title: "Weekly check-in", onBack: { dismiss() }) { EmptyView() }
    }


    /// Patch 284: weekly visual check-in prompt, tied to
    /// this check-in's window (due day anchor, Patch 255.1).
    /// Advisory: recording the check-in never waits on
    /// photos. "Add photos" dismisses the flow and lands on
    /// Progress Entries (notification pattern, like Review
    /// Food Logs); nothing is recorded by leaving.
    @ViewBuilder
    private var visualCheckInPrompt: some View {
        if !visualPromptDismissed,
           visualCheckInDue(photoSetDates: photoSets.map(\.date),
                            windowEnd: windowEndDate ?? Date()) {
            PlatonCard {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    HStack(spacing: PlatonLayout.gap) {
                        Image(systemName: "camera")
                            .foregroundStyle(PlatonColor.accent)
                        Text("Visual check-in")
                            .platonFont(PlatonType.body, weight: .bold)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Button { visualPromptDismissed = true } label: {
                            Image(systemName: "xmark")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Dismiss visual check-in prompt")
                    }
                    Text(photoSets.isEmpty
                        ? "No progress photos yet. Add Front, Side, and Back photos to compare week to week."
                        : "No photo set this check-in week. Add Front, Side, and Back photos to compare with last week.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                    Button("Add photos") {
                        dismiss()
                        NotificationCenter.default.post(name: .platonOpenProgressPhotos, object: nil)
                    }
                    .platonSecondary()
                }
            }
        }
    }

    private func toggleCard(_ index: Int) {
        // Patch 259: one shared spring for the whole expand —
        // unanimated insertion + material card chrome read as
        // a double-image ghost while height jumped.
        // Patch 569 (#12): the shared disclosure (same
        // spring, plus the tick this card never had).
        PlatonDisclosure.toggle {
            if expandedCards.contains(index) {
                expandedCards.remove(index)
            } else {
                expandedCards.insert(index)
            }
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

    // MARK: - Screen 3: recommendation

    private var recommendationStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Recommendation for you")
                    .platonFont(PlatonType.title, weight: .bold)
                    .tracking(PlatonType.trackingPageTitle)
                    .lineSpacing(-2)
                Text("Step 2 of 2 · Based on your overall nutrition and weight data trends.")
                    .platonFont(PlatonType.body, weight: .medium)
                    .lineSpacing(PlatonType.body * 0.35)
                    .foregroundStyle(PlatonColor.muted)

                recommendationCard
                Spacer(minLength: 0)
            }
            .platonFillMinHeight(top: PlatonLayout.margin,
                                 bottom: PlatonLayout.tabPillClearance)
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        .platonViewportFill()
        // Patch 255 (rec 1/5): actions pin to the bottom
        // instead of floating mid-screen on the half-empty
        // no-verdict page (Dec 15 screenshot).
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: PlatonLayout.gap) {
                // Patch 565: say why the actions below are
                // disabled instead of leaving them silently dim.
                if profile == nil {
                    PlatonInlineError(message: "No profile yet, so this check-in can't be recorded.")
                }
                switch recommendationState {
                case .adjustment:
                    Button("Accept new target") { acceptRecommendation() }
                        .platonPrimary()
                        .disabled(profile == nil)
                    // Patch 374: declining pins the current
                    // centre like Keep does — "keep" must not
                    // leave the baseline drifting daily.
                    Button("Keep current target") { keepCurrentTarget() }
                        .platonSecondary()
                        .disabled(profile == nil)
                case .keep:
                    Button("Keep current target") { keepCurrentTarget() }
                        .platonPrimary()
                        .disabled(profile == nil)
                case .noVerdict, .noTarget:
                    // Patch 255 (rec 1): no "Record check-in"
                    // here — recording a no-verdict burned the
                    // week. Not now exits unrecorded; the row
                    // stays due until the data exists.
                    Button("Not now") { dismiss() }
                        .platonPrimary()
                }
                Button("Adjust target manually") { adjustManually() }
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(profile == nil)
                // Patch 634: any decision here concludes the
                // check-in (Michael, Dec 29) — said out loud
                // under the buttons, never silent. No-verdict
                // weeks record nothing (Patch 295), so no
                // caption there.
                if recommendationState == .adjustment || recommendationState == .keep {
                    Text("Any choice here completes this week's check-in.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.space12)
            // Patch 633: this footer never read the
            // pushed-page reserve, so the floating tab
            // pill (top 108.5pt above the screen bottom)
            // sat over the stacked actions — Keep fully
            // behind it, Adjust half-clipped (Dec 29).
            // Same floor as Patch 613.1's Preview/Edit-day
            // footers: 118 = pill top + one gap, so Accept,
            // Keep and Adjust all rest fully above the pill
            // even when the environment reserve reads 0.
            .platonPushedFooterClearance(floor: 118)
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
                            .platonFont(PlatonType.title2)
                            .foregroundStyle(PlatonColor.accent)
                        Text(recommendationState == .adjustment ? "New calorie target" : "Your calorie target")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    if let low = rangeLow, let high = rangeHigh {
                        Text("\(low) - \(high)")
                            .platonFont(PlatonType.title, weight: .bold)
                            .tracking(PlatonType.trackingPageTitle)
                            .monospacedDigit()
                    }
                    deltaLine
                    // Patch 206 (F200): accepting also rewrites
                    // protein/carbs/fat to the goal split — show
                    // the resulting macros BEFORE the user
                    // confirms, never redistribute silently.
                    if recommendationState == .adjustment, let target = newCentre, let macros = recommendedMacros(centre: target) {
                        Text("New macros: \(macros.protein) g protein · \(macros.carbs)g carbs · \(macros.fat)g fat — one set that adds up to the new target.")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .lineSpacing(14 * 0.5)
                            .foregroundStyle(PlatonColor.text)
                    }
                    Text(recommendationExplainer)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                    if let evidenceText {
                        Text(evidenceText)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .lineSpacing(14 * 0.5)
                            .foregroundStyle(PlatonColor.text)
                    }
                    HStack(spacing: PlatonLayout.space6) {
                        PlatonChip(text: confidencePillText, color: confidencePillColor)
                        Button {
                            showConfidenceInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("About this recommendation")
                        Spacer()
                    }
                    Text(confidenceBoxText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.text)
                        .padding(PlatonLayout.margin)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PlatonColor.voltSoft)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                case .noVerdict:
                    Text("No recommendation yet")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                    if let missingInputBadge {
                        PlatonChip(text: missingInputBadge, color: PlatonColor.amber)
                    }
                    Text(guardReason ?? "Two weeks of weigh-ins are needed for a check-in verdict.")
                        .platonFont(PlatonType.body, weight: .medium)
                        .lineSpacing(PlatonType.body * 0.35)
                    Text("\(summaryWeekLabel): \(weighInDayCount) of 7 weigh-in days · \(loggedFoodDayCount) of 7 food-log days\(averageIntake.map { " · average intake \(cappedInt($0)) Cal/day" } ?? "").")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.text)
                    Text(returnWhenText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                    // Patch 295: manual save here changes
                    // targets only; it must not record.
                    Text("You can still adjust your target manually below — that changes your target only and does not record this check-in.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                case .noTarget:
                    Text("No target to adjust yet")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                    Text("Your calorie target can't be calculated yet — complete your profile and log your weight, then check in again.")
                        .platonFont(PlatonType.body, weight: .medium)
                        .lineSpacing(PlatonType.body * 0.35)
                    Text("Nothing is recorded yet — advisory only, nothing changes automatically. Complete your profile, then come back; this check-in stays due.")
                        .platonFont(PlatonType.sub, weight: .medium)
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
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "arrowtriangle.down.fill")
                        .platonFont(PlatonType.caption)
                    Text("\(-delta) Cal less than current")
                        .platonFont(PlatonType.sub, weight: .semibold)
                }
                .foregroundStyle(PlatonColor.danger)
            } else if delta > 0 {
                HStack(spacing: PlatonLayout.space6) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .platonFont(PlatonType.caption)
                    Text("\(delta) Cal more than current")
                        .platonFont(PlatonType.sub, weight: .semibold)
                }
                .foregroundStyle(PlatonColor.volt)
            }
        case .keep:
            HStack(spacing: PlatonLayout.space6) {
                Image(systemName: "checkmark.circle.fill")
                    .platonFont(PlatonType.sub, weight: .semibold)
                Text(transitionStep != nil ? "Holding here — no step this week." : guidance == .adherenceHold ? "Keep your target — focus on hitting it this week." : "On pace — no change suggested.")
                    .platonFont(PlatonType.sub, weight: .semibold)
            }
            .foregroundStyle(PlatonColor.volt)
        case .noVerdict, .noTarget:
            EmptyView()
        }
    }

    private var recommendationExplainer: String {
        // Patch 462: transition wording replaces the generic
        // pace explainer — where they came from is the reason.
        if let transitionText,
           recommendationState == .adjustment || recommendationState == .keep {
            return transitionText
        }
        switch recommendationState {
        case .adjustment:
            return "Based on what you've been eating and how your weight has been trending, we suggest changing your daily calorie target to keep you on pace with your goal."
        case .keep:
            if guidance == .adherenceHold, let averageIntake, let current = currentCalorieCenter {
                return "You're already eating an average of \(cappedInt(averageIntake)) Cal a day, which is \(averageIntake > current ? "above" : "below") your \(cappedInt(current)) Cal target. Changing the target now wouldn't fix that. Keep your target, aim to hit it this week, and we'll look at your trend again at the next check-in."
            }
            return "Based on what you've been eating and how your weight has been trending, you're on pace with your goal. Your daily calorie target stays where it is."
        case .noVerdict, .noTarget:
            return ""
        }
    }

    /// Patch 255: confidence keys off data consistency (both
    /// compared weeks' weigh-in days + this week's food-log
    /// days), not only the TDEE blend — the old pill claimed
    /// consistency it never measured. "DIALED IN" needs 5+
    /// weigh-in days in each compared week and 5+ food-log
    /// days; otherwise "ESTIMATE".
    private var isHighConsistency: Bool {
        windows.prior.loggedDays >= 5 && windows.current.loggedDays >= 5 && loggedFoodDayCount >= 5
    }

    private var confidencePillText: String {
        isHighConsistency ? "DIALED IN" : "ESTIMATE"
    }

    private var confidencePillColor: Color {
        isHighConsistency ? PlatonColor.volt : PlatonColor.amber
    }

    // Patch 151 (F79): the non-blended branch must match the
    // ESTIMATE pill and the info dialog — it must not claim
    // high confidence when the TDEE estimate was not blended.
    private var confidenceBoxText: String {
        if isHighConsistency {
            return "Your consistent weigh-ins and food logs give us enough solid data to have high confidence in this adjustment. Keep logging at this pace and we'll continue refining your target as you progress."
        }
        return "Your weigh-ins and food logs give us useful data for this assessment, but confidence is limited by logging consistency over the last 7 days. Weigh in and log food on 5+ days in each 7-day window to raise confidence as we refine your target."
    }

    private var confidenceInfoText: String {
        if isHighConsistency {
            return "High confidence comes from consistent weigh-ins (5+ days in each 7-day window) and food logs (5+ days in the last 7 days). Keep logging at this pace and we'll keep refining your target."
        }
        return "This recommendation uses two 7-day windows of weigh-ins and your weighted average intake. Confidence rises with consistency: 5+ weigh-in days in each 7-day window and 5+ food-log days earn the DIALED IN badge."
    }

    // MARK: - Recording and applying (user confirms every change)

    /// Patch 513: what actually happened to the target,
    /// marked in the stored verdict (the Patch 206 F193
    /// pattern, completed) so history never has to guess
    /// the outcome from the recommendation. Before, only
    /// accepted/manual were marked: a kept target recorded
    /// the recommendation verdict with no change, and
    /// history displayed the recommendation amount as the
    /// outcome.
    private enum CheckInOutcome {
        case accepted
        case kept
        case manual
        case notChanged

        var verdictSuffix: String {
            switch self {
            case .accepted: return " Accepted — target updated."
            case .kept: return " Kept current target."
            case .manual: return " Manual target saved."
            case .notChanged: return " Target not changed."
            }
        }
    }

    /// Records this week's check-in with the same-week upsert
    /// CheckInPage uses, then exits the flow. Recording alone
    /// never changes a target.
    private func recordAndDismiss(appliedChange: Int?, outcome: CheckInOutcome) {
        guard profile != nil else { return }
        // Patch 295: a failed save stays on screen with a
        // plain message instead of dismissing as if saved.
        if recordCheckIn(appliedChange: appliedChange, outcome: outcome) {
            dismiss()
        } else {
            showSaveFailed = true
        }
    }

    @discardableResult
    private func recordCheckIn(appliedChange: Int?, outcome: CheckInOutcome) -> Bool {
        guard let profile else { return false }
        // Patch 255 (rec 3): record against the DUE week, so a
        // late check-in clears the row it came from.
        let weekStart = recordWeekStart ?? Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        let storedVerdict = (verdictText ?? "No verdict yet")
            + outcome.verdictSuffix
        if let existing = storedCheckIns.first(where: { $0.weekStartDate.isSameDay(as: weekStart) }) {
            existing.verdict = storedVerdict
            existing.appliedCalorieChange = appliedChange
            // Patch 678: a re-record with no current
            // estimate must not drop the frozen TDEE line.
            existing.evidenceSnapshot =
                checkInEvidenceSnapshotPreservingFrozenTDEE(
                    existing: existing.evidenceSnapshot,
                    new: evidenceSnapshotText)
        } else {
            modelContext.insert(CheckInRecord(
                weekStartDate: weekStart,
                verdict: storedVerdict,
                appliedCalorieChange: appliedChange,
                evidenceSnapshot: evidenceSnapshotText
            ))
        }
        let saved = modelContext.platonSaveChecked()
        if saved, let calibration {
            // Patch 637: advance the prior once per
            // due-week only, stamped with that week. A
            // same-week re-record (upsert above) must not
            // persist a second blend of the same data —
            // that is what ratcheted the centre down after
            // a rejected recommendation.
            // Patch 643: "already advanced" also needs the
            // current estimator version. A same-week stamp
            // priced by the old estimator is stale: this
            // record overwrites prior + week + version
            // with the repriced blend, so the next open is
            // frozen at the repriced centre, not the
            // contaminated one. The three keys are written
            // together, every advance.
            // Patch 673: current is version 3, so a
            // version-2 same-week record also lands here —
            // with the repriced blend when the value check
            // failed, or the identical prior value when it
            // passed (alreadyCalibrated) and only the stamp
            // upgrades. Either way the next open is frozen
            // at version 3 and never reprices again.
            let priorStamp = UserDefaults.standard.double(
                forKey: "platon.calibratedLoggedTDEEWeek")
            let alreadyAdvanced = priorStamp > 0
                && Date(timeIntervalSince1970: priorStamp).isSameDay(as: weekStart)
                && UserDefaults.standard.integer(
                    forKey: "platon.calibratedLoggedTDEEEstimatorVersion")
                    >= checkInCalibrationEstimatorVersion
            if !alreadyAdvanced {
                UserDefaults.standard.set(calibration.calibratedTDEE, forKey: "platon.calibratedLoggedTDEE")
                UserDefaults.standard.set(weekStart.timeIntervalSince1970, forKey: "platon.calibratedLoggedTDEEWeek")
                UserDefaults.standard.set(checkInCalibrationEstimatorVersion, forKey: "platon.calibratedLoggedTDEEEstimatorVersion")
            }
        }
        return saved
    }

    /// Patch 374: macros for a centre are the coherent point
    /// target summing to that centre (protein/fat midpoints,
    /// carbs remainder), priced at the current window's trend
    /// weight — not the three range tops, which summed ~360
    /// Cal over the centre and could write 0 carbs at low
    /// centres, an override validity then silently ignored.
    private func recommendedMacros(centre: Int) -> (protein: Int, carbs: Int, fat: Int)? {
        guard let profile, let weight = windows.current.medianLbs, weight.isFinite, weight > 0 else { return nil }
        return recommendedMacroTargets(calorieCenter: centre, weightLbs: weight, goal: profile.goal)
    }

    /// Writes centre + macros into the four override fields,
    /// records, and rolls the fields back if the save fails
    /// (Patch 343: a failed save previously left the mutated
    /// target in the context for a later save to persist).
    private func applyCentreAndRecord(
        centre: Int, appliedChange: Int?, outcome: CheckInOutcome
    ) {
        // Patch 462: accepting the final transition step ends
        // the transition in the same save; a failed save rolls
        // the plan back with the target fields.
        let completesTransition = transitionStep?.completes == true
            && centre == newCentre
        // Patch 374: keeping the centre an existing override
        // already holds records only — Keep must not silently
        // rewrite a hand-set macro split to recommendation
        // macros under an unchanged calorie target.
        if let profile,
           let existing = profile.customCalorieCenter,
           Int(existing.rounded()) == centre,
           profile.customProteinTop != nil,
           profile.customCarbsTop != nil,
           profile.customFatTop != nil {
            if completesTransition {
                let priorTransition = (profile.transitionOriginGoalRaw,
                                       profile.transitionStartedAt,
                                       profile.transitionDestinationCentre)
                profile.transitionOriginGoalRaw = nil
                profile.transitionStartedAt = nil
                profile.transitionDestinationCentre = nil
                if recordCheckIn(appliedChange: appliedChange, outcome: outcome) {
                    dismiss()
                } else {
                    profile.transitionOriginGoalRaw = priorTransition.0
                    profile.transitionStartedAt = priorTransition.1
                    profile.transitionDestinationCentre = priorTransition.2
                    showSaveFailed = true
                }
            } else {
                recordAndDismiss(appliedChange: appliedChange, outcome: outcome)
            }
            return
        }
        guard let profile, let macros = recommendedMacros(centre: centre) else {
            // Patch 443: no trend weight to price macros means
            // the centre was NOT applied — never record a delta
            // that never happened. Patch 513: do not record
            // at all — recording consumed the week (the row
            // cleared, history showed the recommendation)
            // while the target never moved. Stay in the flow
            // naming the missing input; the check-in stays
            // due until it can actually apply.
            showMissingTrendWeight = true
            return
        }
        let prior = (profile.customCalorieCenter, profile.customProteinTop,
                     profile.customCarbsTop, profile.customFatTop,
                     profile.customTargetsSourceRaw,
                     profile.customMacroEngineVersion,
                     profile.customTargetsRefreshDismissedKey)
        let priorTransition = (profile.transitionOriginGoalRaw,
                               profile.transitionStartedAt,
                               profile.transitionDestinationCentre)
        profile.customCalorieCenter = Double(centre)
        profile.customProteinTop = Double(macros.protein)
        profile.customCarbsTop = Double(macros.carbs)
        profile.customFatTop = Double(macros.fat)
        // Patch 644: provenance — app-derived split, current
        // macro rule. (Keep at the same centre returns above
        // and stamps nothing: it rewrites nothing, Patch 374.)
        profile.customTargetsSourceRaw = CustomTargetsSource.checkIn.rawValue
        profile.customMacroEngineVersion = customMacroEngineVersionCurrent
        profile.customTargetsRefreshDismissedKey = nil
        if completesTransition {
            profile.transitionOriginGoalRaw = nil
            profile.transitionStartedAt = nil
            profile.transitionDestinationCentre = nil
        }
        if recordCheckIn(appliedChange: appliedChange, outcome: outcome) {
            dismiss()
        } else {
            profile.customCalorieCenter = prior.0
            profile.customProteinTop = prior.1
            profile.customCarbsTop = prior.2
            profile.customFatTop = prior.3
            profile.customTargetsSourceRaw = prior.4
            profile.customMacroEngineVersion = prior.5
            profile.customTargetsRefreshDismissedKey = prior.6
            profile.transitionOriginGoalRaw = priorTransition.0
            profile.transitionStartedAt = priorTransition.1
            profile.transitionDestinationCentre = priorTransition.2
            showSaveFailed = true
        }
    }

    /// Accept (Q1): writes the new centre plus range-derived
    /// macros, records the check-in with the applied delta,
    /// and exits. Cleared later from Settings, or automatically
    /// when goal/pace/activity changes (Patch 343).
    private func acceptRecommendation() {
        guard let target = newCentre else { return }
        applyCentreAndRecord(
            centre: target, appliedChange: appliedDelta, outcome: .accepted)
    }

    /// Patch 343: "Keep" now actually keeps — the current
    /// centre is pinned so it stops drifting daily with the
    /// rolling trend/measured blend until the next check-in
    /// (or a goal change) re-baselines it.
    private func keepCurrentTarget() {
        guard let current = currentCentreInt else {
            // Patch 513: record the actual outcome — target
            // not changed, zero change — never a bare
            // recommendation history can misread.
            recordAndDismiss(appliedChange: 0, outcome: .notChanged)
            return
        }
        // Patch 443: Keep never pins a sub-floor centre — the
        // floored centre is what gets pinned (Patch 420 floor).
        let floored = min(max(current, recommendedCalorieFloor(sex: profile?.sex)), 8000)
        // Patch 513: kept records its actual change (0, or
        // the floor raise) with the kept outcome, so
        // history shows the outcome, not the suggestion.
        applyCentreAndRecord(
            centre: floored,
            appliedChange: floored - current,
            outcome: .kept)
    }

    /// Patch 255 (rec 6): opening the manual editor records
    /// NOTHING — abandoning it must not consume the week. The
    /// check-in records when the editor actually saves
    /// (`recordManualSaveOnce`, via the editor's onSaved).
    /// Closing the sheet exits the flow.
    private func adjustManually() {
        guard profile != nil else { return }
        showManualTargets = true
    }

    private func recordManualSaveOnce() {
        guard !manualRecorded else { return }
        // Patch 295: on a no-verdict (or no-target) week a
        // manual target save must NOT record the check-in —
        // the copy promises nothing is recorded and the row
        // stays due until the data exists.
        guard recommendationState == .adjustment || recommendationState == .keep else { return }
        // Patch 462: a manual target takes over from any
        // transition plan — the plan must not fight a centre
        // the user just set by hand next week.
        let priorTransition = (profile?.transitionOriginGoalRaw,
                               profile?.transitionStartedAt,
                               profile?.transitionDestinationCentre)
        profile?.transitionOriginGoalRaw = nil
        profile?.transitionStartedAt = nil
        profile?.transitionDestinationCentre = nil
        // Patch 513: record the manual target's ACTUAL
        // change — the centre the editor just saved minus
        // the centre the recommendation moved from — not
        // nil, which made history display the
        // recommendation amount as the outcome. Nil only
        // when either centre is unknown (history then shows
        // no number, never the recommendation).
        let manualDelta: Int? = {
            guard let saved = profile?.customCalorieCenter,
                  saved.isFinite, let current = currentCentreInt
            else { return nil }
            return Int(saved.rounded()) - current
        }()
        // Patch 331: a failed record must say so, not dismiss
        // as if recorded.
        if recordCheckIn(appliedChange: manualDelta, outcome: .manual) {
            manualRecorded = true
        } else {
            profile?.transitionOriginGoalRaw = priorTransition.0
            profile?.transitionStartedAt = priorTransition.1
            profile?.transitionDestinationCentre = priorTransition.2
            manualTargetsSaved = false
            showSaveFailed = true
        }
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
    /// Patch 259: small count badge top-right (e.g. 7/7),
    /// replacing the removed Week-at-a-glance rings step.
    var countBadge: String? = nil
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
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                .fill(PlatonColor.linkSoft)
                                .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                                .overlay(
                                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                                        .stroke(PlatonColor.glassLine, lineWidth: 1)
                                )
                            Image(systemName: systemImage)
                                .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.accent)
                        }
                        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                            Text(label)
                                .platonFont(PlatonType.footnote, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                            Text(value)
                                .platonFont(PlatonType.value, weight: .bold)
                                .monospacedDigit()
                        }
                        Spacer()
                        if let countBadge {
                            Text(countBadge)
                                .platonFont(PlatonType.footnote, weight: .bold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.accent)
                                .padding(.horizontal, PlatonLayout.space7)
                                .padding(.vertical, PlatonLayout.space3)
                                .background(PlatonColor.linkSoft)
                                .clipShape(Capsule())
                                .accessibilityLabel(countBadge)
                        }
                        PlatonChip(text: pill.text, color: pill.color, kind: pill.kind)
                        Image(systemName: "chevron.down")
                            .platonDisclosureChevron(expanded: isExpanded) // Patch 569 (#12)
                            .platonFont(PlatonLayout.glyphChevron, weight: .medium, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                if isExpanded {
                    VStack(alignment: .leading, spacing: 0) {
                    Rectangle()
                        .fill(PlatonColor.line)
                        .frame(height: 1)
                        .padding(.top, PlatonLayout.space12)
                    Text(explainerHeading)
                        .platonEyebrow()
                        .padding(.top, PlatonLayout.gap)
                    Text(explainerText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .lineSpacing(14 * 0.5)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, PlatonLayout.space4)
                    }
                    .transition(.identity) // Patch 364: no cross-fade ghost
                }
            }
            .compositingGroup()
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
    /// Patch 634: forwarded to the editor so its save
    /// wording says the check-in completes.
    var completesCheckIn: Bool = false
    var onSaved: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var dirty = false
    @State private var showDiscardAlert = false

    var body: some View {
        PlatonInstantNavigationStack {
            ScrollView {
                NutritionTargetsDetailView(profile: profile, dirty: $dirty, onSaved: onSaved, completesCheckIn: completesCheckIn)
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.bottomClearance)
            }
            // Patch 635: this sheet bypasses PlatonSheet, so
            // it never inherited interactive keyboard
            // dismissal — the decimal pad (no Return) could
            // only be escaped by saving. Scroll now dismisses
            // it, Apple way; no Done pill (Patch 602).
            .scrollDismissesKeyboard(.interactively)
            // Patch 570 (#14): sheet root — X/Cancel; the
            // dirty discard guard on the tap is unchanged.
            .platonSheetTopChrome(title: "Nutrition targets", onBack: {
                if dirty {
                    showDiscardAlert = true
                } else {
                    dismiss()
                }
            }, paintsField: false, exit: .close("Cancel")) { EmptyView() }
            .overlay {
                // Patch 568: native destructive confirm.
                Color.clear.platonDialogHost()
                    .platonNativeConfirm(
                        isPresented: $showDiscardAlert,
                        title: "Discard unsaved changes?",
                        message: "Your nutrition override edits have not been saved.",
                        confirmLabel: "Discard changes",
                        destructive: true,
                        cancelLabel: "Keep editing",
                        onConfirm: {
                            dirty = false
                            dismiss()
                        },
                        clear: { showDiscardAlert = false })
            }
            // Patch 206 (F194): swipe-down respects the same
            // discard guard as the back button — unsaved edits
            // can't be discarded by a stray swipe.
            .interactiveDismissDisabled(dirty)
            .onDisappear { dirty = false }
        }
    }
}
