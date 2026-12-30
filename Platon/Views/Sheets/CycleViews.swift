import SwiftUI
import SwiftData

/// Cycle tracking: opt-in, off by default, visible only when the
/// profile's sex is female. The sex gate is enforced BOTH by the
/// callers (Dashboard and Settings) AND defensively inside
/// `CycleTrackingView` itself (Patch 31, UM-28): a future caller
/// that forgets the gate can never expose cycle UI to the wrong
/// profile. Discreet mode does NOT hide anything on this sheet
/// (Patch 84, W-60): the reference `renderCycleSheet` has no
/// discreet branch and shows full phase detail regardless —
/// discreet gating applies only to the Dashboard pill
/// (`renderCyclePill`, v.126 L39626). The discreet toggle row
/// stays on the sheet as the reference renders it. The first
/// CycleState is created inside CycleLogSheet's Save, so this
/// view can log a first period with no state yet; reaching it
/// the first time needs a Dashboard entry point (see the H-13
/// seam note in the Patch 20 report).
///
/// Patch 24 (one pattern): the tracking content is
/// `CycleTrackingView` — plain content with no sheet and no
/// NavigationStack, pushed inside the caller's single stack
/// (Dashboard / Settings). Patch 31 deleted the `CycleViews`
/// sheet scaffold wrapper: it had zero call sites (UN-4b,
/// re-verified at the Patch 31 finish).
///
/// Whether cycle tracking may render for a profile. Pure helper,
/// kept at file scope so tests can pin the gate without views.
func cycleTrackingVisible(sex: Sex?) -> Bool {
    // Patch 376: one gate in Logic, asked by every surface.
    cycleTrackingAvailable(sex: sex)
}

/// Phase guidance copy, verbatim from the v.126 test build's
/// `CYCLE_GUIDANCE` (index.html L39585–L39621). This is the
/// reference surface's own text — nothing here was invented,
/// paraphrased, or added. Keyed by Logic's `CyclePhase2`.
private struct CyclePhaseGuidance {
    var intro: String
    var training: String
    var trainingResearch: String
    var nutrition: String
    var nutritionResearch: String
    var scale: String
    var scaleResearch: String
}

private let cycleGuidance: [CyclePhase2: CyclePhaseGuidance] = [
    .period: CyclePhaseGuidance(
        intro: "Hormones are at their lowest point of the cycle. How it feels varies a lot: some people feel completely normal, some feel flat or crampy for a day or two.",
        training: "Train as planned if you feel fine. If cramps or fatigue show up, go lighter or drop a set and pick it back up next session.",
        trainingResearch: "Across dozens of studies, the average effect of being on your period on strength and performance is minimal, but your personal experience may differ. Some days may feel harder due to symptoms, but the phase itself does not affect performance on average (McNulty et al. 2020).",
        nutrition: "Your targets don't change. If cramps or a low appetite make full meals hard for a day, consider shifting to some lighter food options. Eat what you can and get back to normal when it passes.",
        nutritionResearch: "You lose iron in menstrual blood, so iron-rich foods — red meat, beans, lentils, leafy greens — matter most on bleeding days. Research doesn't support needing extra calories during your period itself; appetite changes are individual.",
        scale: "The scale may sit a little higher around your period — that's water, not fat. Weigh-ins on period days are marked on your weight chart, and your trend looks through single-day moves.",
        scaleResearch: "Fluid retention commonly rises just before and during bleeding as estrogen and progesterone shift, then settles within a few days. Measured across studies, the average scale change is small and reverses after the period — which is why the trend, not any single morning, is the number to judge."
    ),
    .follicular: CyclePhaseGuidance(
        intro: "Estrogen is rising and energy often comes back after your period. Many people find this the easiest stretch of the cycle to train hard.",
        training: "A good window to push: aim for your planned top sets and progressions. If you feel strong, this is the phase to use it.",
        trainingResearch: "Some studies find strength and recovery slightly better in the follicular phase, but average differences are small and inconsistent (McNulty et al. 2020). Treat any boost as a bonus, not a promise — your own logged performance is the better guide.",
        nutrition: "Appetite is often steadier now. Hit your normal targets and your protein goal; no phase-specific changes are needed.",
        nutritionResearch: "There's no consistent evidence that calorie or macro needs change meaningfully in the follicular phase. Energy needs track your training and body weight far more than cycle phase.",
        scale: "Water retention usually settles after your period, so the scale often reads at its most settled in this phase — a good window for reading your trend.",
        scaleResearch: "After a period, the fluid retained in the late luteal phase is typically cleared and scale weight returns toward baseline. Comparing week averages within the same phase, cycle to cycle, gives the cleanest like-for-like read."
    ),
    .ovulation: CyclePhaseGuidance(
        intro: "Estrogen peaks around ovulation, roughly midway through the cycle — the exact day varies from person to person and cycle to cycle.",
        training: "Train as planned. Some people feel a small energy peak around now; others notice nothing. Either is normal.",
        trainingResearch: "Research on performance around ovulation is mixed, and the average effects are trivial to small (McNulty et al. 2020). Warm up well, as always, and train normally.",
        nutrition: "No changes needed — your targets stay the same. Appetite may dip or rise slightly for a day or two.",
        nutritionResearch: "No reliable evidence supports changing calories or macros around ovulation. What you eat across the whole week matters far more than any single day.",
        scale: "A brief blip is possible around ovulation for some people. One morning never makes a trend.",
        scaleResearch: "Short-lived fluid shifts can occur with the estrogen peak, but average scale effects are small and pass within days. Your trend line already smooths these out."
    ),
    .luteal: CyclePhaseGuidance(
        intro: "Progesterone rises after ovulation. Appetite and cravings often increase, sleep can get lighter, and premenstrual symptoms tend to build in the last few days before your period.",
        training: "Train as planned, and adjust by symptoms: on rough days, keep the session but trim a set or the load. Consistency beats perfection in this phase.",
        trainingResearch: "On average, performance differences in the luteal phase are minimal (McNulty et al. 2020) — but symptoms like poor sleep, cramps arriving early, or low mood are real and individual. Adjusting the day's session to your symptoms is a sound strategy, not a step back.",
        nutrition: "Hunger often runs higher in the late luteal phase. Planning satisfying, protein-forward meals helps — a small planned snack beats fighting cravings all evening.",
        nutritionResearch: "Resting energy expenditure may rise slightly in the luteal phase (a few percent in some studies), alongside higher appetite — one reason hunger feels louder now. The effect is small next to your total intake, so targets don't change on their own.",
        scale: "This is the phase where the scale most often jumps from water retention — sometimes a couple of pounds in the last days before your period. It's expected, and it typically drops away once bleeding starts.",
        scaleResearch: "Progesterone and estrogen shifts in the late luteal phase promote fluid retention; studies find average premenstrual weight gains that reverse within a few days of the period starting. Judging progress by 7-day averages — and comparing the same phase across cycles — avoids mistaking water for fat."
    ),
]

/// Calendar date labels, matching the v.126 formats
/// (`MON_FULL` month + year; `MON_SHORT` + day; `DOW_SHORT` +
/// `MON_SHORT` + day). Fixed en_US_POSIX locale so the labels
/// are the reference English forms in every locale.
private let cycleMonthFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMMM yyyy"
    return formatter
}()

private let cycleShortDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMM d"
    return formatter
}()

private let cycleHistoryDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE, MMM d"
    return formatter
}()

/// One cell of the `.cy-cal` grid: a lead blank, or a day.
private enum CycleCalendarCell: Hashable {
    case blank
    case day(Date)
}

/// The cycle-tracking page content: pushed, never sheeted. Title
/// and exit chrome come from the caller (push destination title +
/// back chevron). The log form (`CycleLogSheet`) stays a sheet: it
/// is the one genuinely modal form in this flow, presented from
/// the pushed page. The page background is the pushed-page field
/// background, independent of entry point (Patch 31, UH-1,
/// assistant-chosen): Dashboard and Settings pushes render
/// identically, with no sheet background in either.
struct CycleTrackingView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var cycleStates: [CycleState]
    @Query private var profiles: [Profile]

    @State private var showLogSheet = false
    @State private var editingStart: Date?
    @State private var pendingDeleteStart: Date?
    @State private var expandedResearchSections: Set<String> = []
    /// Which reference panel is showing (Patch 84, G3): the
    /// main sheet panel by default, or the calendar/history
    /// panel after tapping "Calendar & history" in the hero.
    /// A state-driven swap inside this one pushed page, mirroring
    /// the reference `cycleShowPanel` hidden-panel swap
    /// (v.126 L39712–39717) — the page never leaves the sheet.
    @State private var showingCalendarPanel = false

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    /// Patch 206 (F197): a stored average is only honored
    /// with at least 2 logged starts; below that it is stale
    /// (deletion to one start) and predictions fall back.
    private func effectiveAverage(starts: [Date]) -> Int? {
        starts.count >= 2 ? cycleState?.averageCycleLengthDays : nil
    }

    var body: some View {
        // Patch 31 (UM-28): defensive gate INSIDE this view — when
        // the profile sex is not Female (or no profile exists yet),
        // no cycle UI renders at all, whatever the caller did.
        if cycleTrackingVisible(sex: profile?.sex) {
            trackingBody
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    PlatonEmptyState(
                        icon: "philosopher",
                        title: "Cycle tracking",
                        message: "Cycle tracking is available when the profile sex is female."
                    )
                }
                .padding(PlatonLayout.margin)
                // Patch 678: shared 118pt clearance (Patch
                // 673 sweep).
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .platonSheetTopChrome(title: "Cycle")
        }
    }

    /// Back from the calendar panel returns to the main panel
    /// (reference `cycle-close` handler, v.126 L39794–39797:
    /// when the calendar panel is showing, close shows the main
    /// panel instead of closing the sheet); otherwise it pops
    /// the page, matching the chrome's default dismiss.
    private func cycleBackTapped() {
        if showingCalendarPanel {
            showingCalendarPanel = false
        } else {
            dismiss()
        }
    }

    @Environment(\.dismiss) private var dismiss

    private var trackingBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 84 (G3/W-60): two reference panels, one
                // pushed page. The main panel (hero + intro +
                // guidance + toggle + trailing notes) shows by
                // default; the calendar panel (grid + legend +
                // note + history) shows only after the hero's
                // "Calendar & history" button. No discreet
                // branch: the sheet shows full phase detail
                // regardless of discreet mode (W-60). With no
                // starts, the empty state takes precedence over
                // the panel flag, so a stale flag can never show
                // an empty calendar panel.
                if let starts = cycleState?.periodStarts, !starts.isEmpty {
                    if showingCalendarPanel {
                        calendarPanel(starts: starts)
                    } else {
                        cyHero(starts: starts)
                        if let phase = currentPhase(starts: starts),
                           let guidance = cycleGuidance[phase.phase] {
                            cycleSetNote(guidance.intro)
                            Group {
                                cycleSection(title: "Training", body: guidance.training, research: guidance.trainingResearch, key: "training")
                                cycleSection(title: "Nutrition", body: guidance.nutrition, research: guidance.nutritionResearch, key: "nutrition")
                                cycleSection(title: "Scale & weight", body: guidance.scale, research: guidance.scaleResearch, key: "scale")
                            }
                        }
                        // Toggle row + trailing notes share one
                        // spacing-0 stack (Patch 84, G4): the
                        // discreet note sits directly after the
                        // toggle row (0), the birth-control note
                        // 12 below it, the medical note 8 below
                        // that — the reference inline margins
                        // (v.126 L39741–39743).
                        VStack(spacing: 0) {
                            discreetToggleRow
                            cycleTrailingNotes
                        }
                    }
                } else {
                    cycleEmptyNotes
                }
            }
            .padding(PlatonLayout.margin)
            // Patch 678: shared 118pt clearance (Patch 673
            // sweep) — margin-only left the last row behind
            // the floating tab pill.
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // The `.id` resets the scroll offset on every panel swap,
        // mirroring `cycleShowPanel`'s `scrollTop = 0` (v.126
        // L39716). The chrome title swaps with the panel, as the
        // reference title does (L39715: "Calendar & history" /
        // "Your cycle"); the native main-panel title stays
        // "Cycle" (Patch 73, SH-02).
        .id(showingCalendarPanel)
        // Patch 31 (UH-1): the pushed-page chrome, owned by
        // this page (entry-point independent, Patch 73, SH-02) —
        // the field background is painted by the chrome wrapper.
        .platonSheetTopChrome(
            title: showingCalendarPanel ? "Calendar & history" : "Cycle",
            onBack: cycleBackTapped
        ) { EmptyView() }
        .sheet(isPresented: $showLogSheet) {
            CycleLogSheet(initialDate: editingStart ?? Date(), replacingDate: editingStart)
        }
        .platonInstantTransition(value: showLogSheet) // Patch 324
        .overlay {
            // Patch 568: native destructive confirm.
            Color.clear.platonDialogHost()
                .platonNativeConfirm(
                    isPresented: platonAlertBinding($pendingDeleteStart),
                    title: "Delete this logged start?",
                    message: pendingDeleteStart.map {
                        "The logged start on \($0.formatted(date: .abbreviated, time: .omitted)) will be removed. This cannot be undone."
                    } ?? "",
                    confirmLabel: "Delete",
                    destructive: true,
                    onConfirm: {
                        if let start = pendingDeleteStart, let state = cycleState {
                            state.periodStarts = state.periodStarts.filter { !$0.isSameDay(as: start) }
                            // Patch 206 (F197): clear the
                            // stored average below 2 starts.
                            if state.periodStarts.count < 2 {
                                state.averageCycleLengthDays = nil
                            }
                            modelContext.platonSaveChecked()
                        }
                    },
                    clear: { pendingDeleteStart = nil })
        }
    }

    // Patch 84 (G3): NO "Log period start" button exists on
    // this sheet — the reference sheet has none (logging happens
    // via the daily weigh-in / Settings → Cycle tracking). The
    // log form (`CycleLogSheet`) is still presented, but only
    // from the retained Edit correction path in the calendar
    // panel's history rows.

    private func currentPhase(starts: [Date]) -> (phase: CyclePhase2, cycleDay: Int)? {
        guard let last = starts.max() else { return nil }
        return phaseForCycle(
            lastPeriodStart: last,
            averageCycleLengthDays: effectiveAverage(starts: starts),
            today: Date()
        )
    }

    /// Reference phase display names (v.126 `cyclePhase()`):
    /// "Your period", "Follicular phase", "Ovulation window",
    /// "Luteal phase". Logic's raw values are not display names.
    private func cyclePhaseDisplayName(_ phase: CyclePhase2) -> String {
        switch phase {
        case .period: return "Your period"
        case .follicular: return "Follicular phase"
        case .ovulation: return "Ovulation window"
        case .luteal: return "Luteal phase"
        }
    }

    /// `.cy-hero`: cycle-soft fill, radius 18, padding 18,
    /// margin-top 16; phase 20/800 cycle color; day 700;
    /// next muted 14/500, margin-top 4 (v.126 L2834–L2837).
    private func cyHero(starts: [Date]) -> some View {
        let result = currentPhase(starts: starts)
        let next = predictedNextStart(starts: starts)
        return VStack(alignment: .leading, spacing: 0) {
            Text(result.map { cyclePhaseDisplayName($0.phase) } ?? "—")
                .platonFont(PlatonType.title2, weight: .bold)
                .foregroundStyle(PlatonColor.cycle)
            if let result {
                Text("Day \(result.cycleDay) of your cycle")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.space2)
            }
            Text(next.map {
                "Next period around \(cycleShortDateFormatter.string(from: $0)) — a prediction from your average cycle"
            } ?? "Log another period to see predictions")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.space4)
            // "Calendar & history" sits INSIDE the hero (Patch 84,
            // G3): it is part of the hero's HTML, after the
            // next-period line, not a sibling below the hero.
            calendarHistoryButton(starts: starts)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PlatonLayout.space15)
        .background(PlatonColor.cycleSoft)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    /// "Calendar & history" `.wk-opt` button (v.126 L39735,
    /// inside the hero): margin-top 14, surface-2 fill,
    /// `.tn` 16/700 −0.01em + `.td` count subline "N period(s)
    /// logged" (muted 14/500, margin-top 2), 16×16 `.rchev`.
    /// `.wk-opt` geometry (L1261–1266): gap 12, padding
    /// 14/16, radius 18 (`--radius-s`), min-height 56, 1px
    /// transparent border (no visible effect — not drawn, per
    /// the shared SH-11 pattern). The chevron takes the
    /// button's own text color: `.wk-opt` sets
    /// `color: var(--text)` and no `.rchev` color rule applies
    /// to this button (the faint `.rchev` rules at L969/L1126
    /// belong to `.copy-opt` / `.set-row` parents). Tapping
    /// shows the calendar panel (the reference also calls
    /// `renderCycleCalendar()` first, L39755 — native data is
    /// live, so no re-render call is needed).
    private func calendarHistoryButton(starts: [Date]) -> some View {
        Button {
            showingCalendarPanel = true
        } label: {
            HStack(spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Calendar & history")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                    Text(starts.count == 1 ? "1 period logged" : "\(starts.count) periods logged")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.top, PlatonLayout.space2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
            .padding(.vertical, PlatonLayout.cardPadV)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .padding(.top, PlatonLayout.space11)
        .accessibilityLabel("Calendar and history")
    }

    /// The calendar panel (Patch 84, G3): the reference
    /// `renderCycleCalendar` surface (v.126 L39760–39790) —
    /// month grid + legend + note + cycle history — shown as
    /// the second panel of this one pushed page, never as an
    /// always-visible block on the main panel.
    private func calendarPanel(starts: [Date]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cycleCalendarBlock(starts: starts)
            cycleTrendBlock(starts: starts)
            cycleHistoryBlock(starts: starts)
        }
    }

    /// Empty state (Patch 84, G3/W-59): the reference
    /// `renderCycleSheet` no-phase branch (v.126 L39727–39729)
    /// renders exactly TWO verbatim `.set-note`s and returns —
    /// no hero, no sections, no toggle row, and no log button.
    /// The centered `PlatonEmptyState` + "Log period start"
    /// button are removed. First note margin-top 18, second
    /// margin-top 12 (the inline styles on L39727–39728).
    private var cycleEmptyNotes: some View {
        VStack(alignment: .leading, spacing: 0) {
            cycleSetNote("No period logged yet. Log one from the daily weigh-in — \"Period started? → Log it\" — or set your last period start in Settings → Cycle tracking, and your phase guidance will show here.")
                .padding(.top, PlatonLayout.gap)
            cycleSetNote("On hormonal birth control or don't get a period? Pregnancy and postpartum tracking is not available in this build.")
                .padding(.top, PlatonLayout.space12)
        }
    }

    /// `.set-note` text: faint, 14/500 (v.126 L1082).
    private func cycleSetNote(_ text: String) -> some View {
        Text(text)
            .platonFont(PlatonType.sub, weight: .medium)
            .foregroundStyle(PlatonColor.muted)
    }

    /// `.cy-sec` section with its `.cy-research-btn` /
    /// `.cy-research` block (v.126 L2838–L2846): surface fill,
    /// line border, radius 18, padding 16; h3 16/700; body
    /// 14/500 in the text color; research button cycle 700/14
    /// with a top divider, margin-top 12, and 44pt min-height
    /// TOTAL including its 10pt top padding (Patch 67, V-87:
    /// the 10pt padding sits INSIDE the 44pt frame — padding
    /// applied outside the frame rendered 54pt); research text
    /// muted 14/500 with a 3px cycle left border. Research copy
    /// is the v.126 `CYCLE_GUIDANCE` text, verbatim — nothing
    /// invented. The chevron glyph is an SF symbol; the
    /// reference uses a text triangle — glyph shape is
    /// device-only.
    private func cycleSection(title: String, body: String, research: String, key: String) -> some View {
        let expanded = expandedResearchSections.contains(key)
        return VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .platonFont(PlatonType.body, weight: .bold)
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
            Text(body)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.text)
                // Patch 84 (G4/W-61): `.cy-sec p` line-height
                // 1.55 (v.126 L2840): 1.55 × 14 = 21.7, minus 14
                // = lineSpacing(7.7).
                .lineSpacing(7.7)
                .padding(.top, PlatonLayout.space8)
            VStack(spacing: 0) {
                Rectangle()
                    .fill(PlatonColor.line)
                    .frame(height: 1)
                Button {
                    // Patch 569 (#12): shared disclosure.
                    PlatonDisclosure.toggle {
                        if expanded {
                            expandedResearchSections.remove(key)
                        } else {
                            expandedResearchSections.insert(key)
                        }
                    }
                } label: {
                    HStack {
                        Text("What the research says")
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.cycle)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .platonDisclosureChevron(expanded: expanded) // Patch 569 (#12)
                            .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.cycle)
                    }
                    // `.cy-research-btn` padding `10px 0 0` INSIDE
                    // the 44pt min-height (Patch 67, V-87): the
                    // 10pt top padding is part of the 44pt total,
                    // not added outside it.
                    .padding(.top, PlatonLayout.space10)
                    .frame(minHeight: 44)
                }
                .buttonStyle(PlatonPressOpacityStyle())
            }
            .padding(.top, PlatonLayout.space12)
            if expanded {
                Text(research)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    // Patch 84 (G4/W-61): `.cy-research`
                    // line-height 1.55 (v.126 L2844) — same
                    // 7.7pt as the section body above.
                    .lineSpacing(7.7)
                    .padding(.leading, PlatonLayout.margin)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(PlatonColor.cycle)
                            .frame(width: 3)
                    }
                    .padding(.top, PlatonLayout.space6)
            }
        }
        .padding(PlatonLayout.space13)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .stroke(PlatonColor.line, lineWidth: 1)
        )
    }

    /// `.cy-cal` calendar for the current month (v.126
    /// `renderCycleCalendar`): 7-column grid, gap 4, weekday
    /// headers per the profile week-start preference, lead
    /// blanks, then the month's days. Cell states reuse the
    /// existing Logic mapping: logged = `isPeriodDay` (the
    /// 5-day window from a logged start); predicted = the same
    /// 5-day window from `predictedNextStart`; today = today.
    /// No new mapping was invented. Cell geometry (v.126
    /// L2847–L2856): 8/0 padding, radius 10, 14/600 tabular,
    /// 1.5px transparent border; logged = cycle fill + white;
    /// predicted = dashed cycle border + cycle text; today =
    /// 2px link outline. The dash lengths are not quoted in
    /// the reference — [4, 3] is used and flagged device-only.
    private func cycleCalendarBlock(starts: [Date]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Patch 84 (G3): the month heading is `.dname`
            // (v.126 L900: 20/700, −0.02em, margin 22/0/0) with
            // the calendar panel's INLINE margin-top:18px
            // (L39784) overriding the 22 — the effective top
            // margin is 18, not 22 and not 26. (The audit
            // report's "26/700" for this heading is wrong; the
            // code value governs.) 20pt at −0.02em = −0.4
            // tracking, already correct — only the top margin
            // changes, 6 → 18.
            Text(cycleMonthFormatter.string(from: Date()))
                .platonFont(PlatonType.title2, weight: .bold)
                .tracking(PlatonType.trackingValue)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, PlatonLayout.gap)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.space4), count: 7),
                spacing: PlatonLayout.space4
            ) {
                ForEach(cycleWeekdayHeaders, id: \.self) { header in
                    Text(header)
                        .platonFont(PlatonType.caption, weight: .bold)
                        .foregroundStyle(PlatonColor.muted)
                        .padding(.vertical, PlatonLayout.space4)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(cycleCalendarCells.enumerated()), id: \.offset) { _, cell in
                    cycleCalendarCell(cell, starts: starts)
                }
            }
            .padding(.top, PlatonLayout.space12)
            cycleLegend
                .padding(.top, PlatonLayout.space12)
            cycleCalendarNote(starts: starts)
                .padding(.top, PlatonLayout.space10)
        }
    }

    private var cycleWeekdayHeaders: [String] {
        (profile?.weekStart ?? .monday) == .sunday
            ? ["S", "M", "T", "W", "T", "F", "S"]
            : ["M", "T", "W", "T", "F", "S", "S"]
    }

    private var cycleCalendarCells: [CycleCalendarCell] {
        let calendar = Calendar.current
        let today = Date()
        guard let firstOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: today)),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let weekStartWeekday = (profile?.weekStart ?? .monday) == .sunday ? 1 : 2
        let lead = (firstWeekday - weekStartWeekday + 7) % 7
        var cells: [CycleCalendarCell] = Array(repeating: .blank, count: lead)
        for day in dayRange {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth) {
                cells.append(.day(date))
            }
        }
        return cells
    }

    @ViewBuilder
    private func cycleCalendarCell(_ cell: CycleCalendarCell, starts: [Date]) -> some View {
        switch cell {
        case .blank:
            Text("")
                .padding(.vertical, PlatonLayout.space8)
                .frame(maxWidth: .infinity)
        case .day(let date):
            let logged = isPeriodDay(date: date, starts: starts, averageLength: effectiveAverage(starts: starts))
            let predicted = !logged && isPredictedPeriodDay(date, starts: starts)
            let isToday = Calendar.current.isDateInToday(date)
            Text("\(Calendar.current.component(.day, from: date))")
                .platonFont(PlatonType.sub, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(logged ? Color.white : predicted ? PlatonColor.cycle : PlatonColor.text)
                .padding(.vertical, PlatonLayout.space8)
                .frame(maxWidth: .infinity)
                .background(logged ? PlatonColor.cycle : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                        .strokeBorder(
                            predicted ? PlatonColor.cycle : Color.clear,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                        .strokeBorder(isToday ? PlatonColor.accent : Color.clear, lineWidth: 2)
                )
        }
    }

    private func isPredictedPeriodDay(_ date: Date, starts: [Date]) -> Bool {
        guard let predicted = predictedNextStart(starts: starts) else { return false }
        return isPeriodDay(date: date, starts: [predicted], averageLength: nil)
    }

    /// `.cy-legend` (v.126 L2857–L2860): muted 11/600, gap 14,
    /// 12×12 radius-4 swatches.
    private var cycleLegend: some View {
        HStack(spacing: PlatonLayout.space11) {
            HStack(spacing: PlatonLayout.space6) {
                RoundedRectangle(cornerRadius: PlatonLayout.radius4, style: .continuous)
                    .fill(PlatonColor.cycle)
                    .frame(width: 12, height: 12)
                Text("Logged period days")
            }
            HStack(spacing: PlatonLayout.space6) {
                RoundedRectangle(cornerRadius: PlatonLayout.radius4, style: .continuous)
                    .strokeBorder(
                        PlatonColor.cycle,
                        style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    )
                    .frame(width: 12, height: 12)
                Text("Predicted period days")
            }
        }
        .platonFont(PlatonType.caption, weight: .semibold)
        .foregroundStyle(PlatonColor.muted)
    }

    private func cycleCalendarNote(starts: [Date]) -> some View {
        let predicted = predictedNextStart(starts: starts)
        if let predicted, let average = effectiveAverage(starts: starts) {
            return cycleSetNote(
                "Each period shows as 5 days from its logged start. Your next period is predicted around \(cycleShortDateFormatter.string(from: predicted)) from your average cycle of \(average) days — a prediction, never certain."
            )
        } else if let predicted {
            return cycleSetNote(
                "Each period shows as 5 days from its logged start. Your next period is predicted around \(cycleShortDateFormatter.string(from: predicted)) — a prediction, never certain."
            )
        } else {
            return cycleSetNote(
                "Each period shows as 5 days from its logged start. Log another period to see predictions — they come from the average of your logged cycle lengths."
            )
        }
    }

    /// Cycle history (v.126 `renderCycleCalendar`): newest first;
    /// each row's right label is "Most recent" for the newest
    /// start, otherwise the gap to the next start ("N-day
    /// cycle"). Rows are `.cy-hist-row` (v.126 L2861–L2863):
    /// 14pt, 11/0 padding, top divider, 600 date, muted 500
    /// right label. Edit/Delete are RETAINED (no reference
    /// counterpart): they are the existing correction path
    /// for a mistyped start, and removing them would strand
    /// it. The helper note below the rows is existing copy,
    /// kept for the same reason.
    /// Patch 286: plain trend from logged starts — recent
    /// cycle lengths, average/shortest/longest, and the next
    /// predicted window as a range. Arithmetic on the user's
    /// own logs only; no medical claims.
    @ViewBuilder
    private func cycleTrendBlock(starts: [Date]) -> some View {
        if let trend = cycleTrend(starts: starts) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Cycle trend")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingCardTitle)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.gap)
                Text("Recent cycles: " + trend.intervalsDays.suffix(6).map { "\($0) days" }.joined(separator: ", "))
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.text)
                    .padding(.top, PlatonLayout.space12)
                Text("Average \(trend.averageDays) days · shortest \(trend.shortestDays) days · longest \(trend.longestDays) days, from \(starts.count) logged periods.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space6)
                Text(trend.predictedEarliest == trend.predictedLatest
                    ? "Next period predicted around \(cycleShortDateFormatter.string(from: trend.predictedEarliest)) — a prediction from your logged cycles, never certain."
                    : "Next period predicted between \(cycleShortDateFormatter.string(from: trend.predictedEarliest)) and \(cycleShortDateFormatter.string(from: trend.predictedLatest)) — a range from your shortest and longest logged cycles, never certain.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space6)
            }
        } else {
            cycleSetNote("Log a second period start and your cycle trend — average, shortest, longest, and a predicted window — will show here.")
                .padding(.top, PlatonLayout.gap)
        }
    }

    private func cycleHistoryBlock(starts: [Date]) -> some View {
        let ordered = starts.sorted(by: >)
        return VStack(alignment: .leading, spacing: 0) {
            // Patch 84 (G3): `.wo-sec` (v.126 L1311: 18/700,
            // −0.015em, margin 26/0/14) — top margin 26, not 14.
            // The rows' top padding (14) below is the .wo-sec
            // bottom margin and is unchanged.
            Text("Cycle history")
                .platonFont(PlatonType.title3, weight: .bold)
                .tracking(PlatonType.trackingCardTitle)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, PlatonLayout.gap)
            VStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { index, start in
                    cycleHistoryRow(start: start, index: index, ordered: ordered)
                }
            }
            .padding(.top, PlatonLayout.gap)
            Text("Press and hold a date to edit or delete it. Delete a wrong date, then log the correct one, to fix a mistyped start.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.space12)
        }
    }

    private func cycleHistoryRow(start: Date, index: Int, ordered: [Date]) -> some View {
        let rightText: String
        if index == 0 {
            rightText = "Most recent"
        } else {
            let newer = ordered[index - 1]
            let length = Calendar.current.dateComponents([.day], from: start.dayStart, to: newer.dayStart).day ?? 0
            rightText = "\(length)-day cycle"
        }
        return VStack(spacing: 0) {
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
            HStack(spacing: PlatonLayout.gap) {
                // Patch 295: date + cycle length stack, so
                // Edit/Delete keep their targets uncrowded.
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text("Period started \(cycleHistoryDateFormatter.string(from: start))")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Text(rightText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                // Patch 685: Edit/Delete in press-and-hold
                // + kebab, one shared menu; no row tap.
                Menu { cycleHistoryMenuItems(start: start) } label: {
                    PlatonKebabGlyph()
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Period options")
            }
            .padding(.vertical, PlatonLayout.space6)
            .contentShape(Rectangle())
            .contextMenu { cycleHistoryMenuItems(start: start) }
            .accessibilityActions {
                Button("Edit period start") {
                    editingStart = start
                    showLogSheet = true
                }
                Button("Delete period start", role: .destructive) {
                    pendingDeleteStart = start
                }
            }
        }
    }

    /// Patch 685: one builder for kebab + press-and-hold.
    @ViewBuilder
    private func cycleHistoryMenuItems(start: Date) -> some View {
        Button {
            editingStart = start
            showLogSheet = true
        } label: { Label("Edit", systemImage: "pencil") }
        Button(role: .destructive) {
            pendingDeleteStart = start
        } label: { Label("Delete", systemImage: "trash") }
        .tint(PlatonColor.danger)
    }

    /// `.cy-toggle-row` (v.126 L2864): space-between, gap 12,
    /// 14/0 padding, top divider, 600 — carrying the
    /// `.meso-switch` (46×28) discreet toggle from the
    /// reference sheet. The Settings detail toggle is
    /// untouched; this row mirrors the reference surface so
    /// discreet mode can be left from the page itself.
    private var discreetToggleRow: some View {
        HStack(spacing: PlatonLayout.gap) {
            // Patch 567 (#3): the label flips the switch too.
            Button {
                discreetBinding.wrappedValue.toggle()
            } label: {
                Text("Discreet mode")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            Toggle("", isOn: discreetBinding)
                .labelsHidden()
                .platonMesoSwitch()
                .accessibilityLabel("Discreet mode")
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(PlatonColor.line)
                .frame(height: 1)
        }
    }

    private var discreetBinding: Binding<Bool> {
        Binding(
            get: { profile?.cycleDiscreetMode ?? false },
            set: { newValue in
                profile?.cycleDiscreetMode = newValue
                modelContext.platonSaveChecked()
            }
        )
    }

    /// Trailing notes (Patch 84, G4): spacing 0/12/8 — the
    /// discreet note directly after the toggle row (no inline
    /// margin, v.126 L39741), the birth-control note 12 below
    /// it (L39742, `margin-top:12px`), the medical note 8
    /// below that (L39743, `margin-top:8px`). Rendered as
    /// explicit top paddings in a spacing-0 stack, inside the
    /// spacing-0 toggle+notes group in `trackingBody`, so the
    /// outer stack gap never lands between the toggle row and
    /// the first note.
    private var cycleTrailingNotes: some View {
        VStack(alignment: .leading, spacing: 0) {
            cycleSetNote("Discreet mode hides the phase from your Dashboard. Tracking and logging keep working.")
            cycleSetNote("On hormonal birth control or don't get a period? Pregnancy and postpartum tracking is not available in this build.")
                .padding(.top, PlatonLayout.space12)
            cycleSetNote("This guidance is general information about training, nutrition and the scale across the cycle — it is not medical advice. Anything that worries you about your cycle belongs with your doctor.")
                .padding(.top, PlatonLayout.space8)
        }
    }
}

/// Small pill shown on the Dashboard only when sex == female,
/// cycle tracking is enabled, a period is logged, and discreet
/// mode is off. Callers must check the gate before presenting it.
struct CyclePhasePill: View {
    var profile: Profile
    var cycleState: CycleState?

    var body: some View {
        // Gating is verified-clean (D20): Female + tracking on +
        // discreet off + a logged start. Unchanged.
        if profile.sex == .female,
           profile.cycleTrackingEnabled,
           !profile.cycleDiscreetMode,
           let starts = cycleState?.periodStarts,
           let last = starts.max() {
            // Patch 206 (W7-36): shared card + chip geometry
            // instead of the bespoke pill (own shadow/highlight
            // deleted). Full-width row, cycle dot, phase label,
            // "Your cycle" chip trailing.
            PlatonCard(density: .flat, verticalPadding: PlatonLayout.gap, minHeight: PlatonLayout.rowCardHeight) {
                HStack(spacing: PlatonLayout.space10) {
                    Circle()
                        .fill(PlatonColor.cycle)
                        .frame(width: 10, height: 10)
                    Text(cyclePhaseLabel(
                        lastPeriodStart: last,
                        // Patch 206 (F197): stale average ignored
                        // below 2 starts.
                        averageCycleLengthDays: starts.count >= 2 ? cycleState?.averageCycleLengthDays : nil
                    ))
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    .foregroundStyle(PlatonColor.text)
                    Spacer()
                    PlatonChip(text: "Your cycle", kind: .plain)
                }
            }
        }
    }
}

/// Human-readable cycle phase for the Dashboard pill, in the
/// reference `renderCyclePill` form (Patch 67, V-76): "Day N ·
/// {phase name}" (JS v.126 L39631, names from `cyclePhase()`
/// L39554). Returns "—" when Logic returns nil (no valid phase
/// for today). The phase names are duplicated here rather than
/// calling the hero's private `cyclePhaseDisplayName` — that
/// helper is scoped to its view and this label is a free
/// function. The hero display names are untouched.
func cyclePhaseLabel(lastPeriodStart: Date, averageCycleLengthDays: Int?) -> String {
    guard let result = phaseForCycle(
        lastPeriodStart: lastPeriodStart,
        averageCycleLengthDays: averageCycleLengthDays,
        today: Date()
    ) else { return "—" }
    return "Day \(result.cycleDay) · \(cyclePhaseName(result.phase))"
}

private struct CycleLogSheet: View {
    /// The date to edit, or nil when logging a new start. When set,
    /// the picker opens on that date and saving replaces it instead
    /// of adding a second start for the same period.
    var initialDate: Date = Date()
    var replacingDate: Date?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var cycleStates: [CycleState]

    @State private var startDate = Date()
    @State private var futureError: String?
    /// Patch 100 Delta 3 (beauty #9): fires the soft error
    /// tick once per invalid Save tap (a future date). A
    /// counter, not `futureError` itself, so clearing the
    /// message never fires a second tick.
    @State private var invalidInputPulse: Int = 0

    var body: some View {
        PlatonSheetScaffold(
            title: replacingDate == nil ? "Log period start" : "Edit period start",
            onDismiss: { dismiss() }
        ) {
            VStack(spacing: PlatonLayout.gap) {
                    // Future dates are rejected: a future start made
                    // the phase read "—" and skewed the prediction
                    // and average. The picker is bounded at today
                    // and the Save guard below is the second line of
                    // defence, with an honest message (never silent).
                    DatePicker("Period start", selection: $startDate, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    if let futureError {
                        PlatonInlineError(message: futureError)
                    }
                    Button("Save") {
                        guard startDate.dayStart <= Date().dayStart else {
                            futureError = "A period start cannot be in the future. Pick today or an earlier date."
                            invalidInputPulse += 1
                            return
                        }
                        let state: CycleState
                        if let existing = cycleStates.first {
                            state = existing
                        } else {
                            state = CycleState()
                            modelContext.insert(state)
                        }
                        var starts = state.periodStarts
                        if let replacingDate {
                            starts.removeAll { $0.isSameDay(as: replacingDate) }
                        }
                        // Patch 295: landing on another logged
                        // start used to merge silently, losing
                        // one start. Say so and keep both.
                        if starts.contains(where: { $0.isSameDay(as: startDate) }) {
                            futureError = "A period start is already logged on that date. Pick a different date, or delete the other start first."
                            invalidInputPulse += 1
                            return
                        }
                        starts.append(startDate.dayStart)
                        state.periodStarts = starts
                        if starts.count < 2 {
                            state.averageCycleLengthDays = nil
                        }
                        modelContext.platonSaveChecked()
                        dismiss()
                    }
                    .platonPrimary()
                    .sensoryFeedback(.error, trigger: invalidInputPulse)
                    Spacer()
                }
                .onAppear { startDate = initialDate }
                .padding(PlatonLayout.margin)
        }
    }
}
