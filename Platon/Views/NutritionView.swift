import SwiftUI
import SwiftData
import UIKit
import TipKit

enum PlatonItemCount {
    static func label(_ count: Int) -> String {
        count == 1 ? "1 item" : String(count) + " items"
    }
}

/// Destinations inside the Nutrition tab's single NavigationStack.
/// AddFoodView (Worker E) is a pushed page and is pushed here.
/// FoodSearchView (Worker E) is a FLOW ROOT: it owns its own
/// NavigationStack(path:) with internal push destinations, so it
/// is presented as this flow's ONE sheet (see `searchMeal` below),
/// never pushed into this stack. Every other detail is a pushed
/// page defined in this file.
private enum NutritionPage: Hashable {
    case editEntry(PersistentIdentifier)
    case displaySettings
    // Patch 295: date-bearing pages capture the day at push
    // time. Foregrounding after midnight resets the pager to
    // today; an open flow must keep logging to the day it was
    // opened for, never retarget to the new today.
    case breakdown(Date)
    case copyMeals(Date)
    case saveMeal(Date)
    case createSavedMeal(Meal, Date)
    // Patch 540: save-as-meal from a multi-select pick —
    // the captured day plus the picked entry ids, resolved
    // against the @Query at presentation like editEntry.
    case createSavedMealFromSelection(Date, [PersistentIdentifier])
    case savedMeals
    case renameMeal(PersistentIdentifier)
    // Patch 265: recipes are loggable (list + log page), like
    // saved meals. By persistent id, looked up from the @Query.
    case recipes(Date) // Patch 331: captured day
    case logRecipe(PersistentIdentifier, Date)
}

/// Patch 295: food-search sheet request — meal AND the day
/// captured when the meal's + was tapped.
private struct NutritionSearchRequest: Identifiable {
    var meal: Meal
    var date: Date
    var id: String { meal.rawValue }
}

/// Non-invalidating frame holder (Patch 236).

struct NutritionView: View {
    @Environment(\.modelContext) private var modelContext
    /// Patch 733: shell-owned scroll clearance mirror
    /// (MainTabView) — re-applied below only while
    /// not selecting; the selection stack owns the
    /// bottom while selecting.
    @Environment(\.platonScrollBottomClearance) private var scrollBottomClearance
    @Query private var profiles: [Profile]
    @Query(sort: \FoodEntry.date) private var allEntries: [FoodEntry]
    // Patch 469: newest saved meal first, matching the
    // Meals list in FoodSearchView.
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var savedMeals: [SavedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query(sort: \ActivityLog.date) private var activities: [ActivityLog]
    @Query(sort: \WeighIn.date) private var weighIns: [WeighIn]

    @State private var selectedDate = Date()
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
    /// Consumed/Remaining hero view, persisted like the Display
    /// Settings toggles below so the choice survives relaunch.
    @AppStorage("nutrition.display.showConsumed") private var showConsumed = true
    // Patch 106 (F26): the day-jump calendar popover, opened by
    // tapping the day pager's centre label.
    @State private var showDayJumpCalendar = false
    /// Patch 256: meal expand/collapse is remembered per day for
    /// the session. Meals start collapsed on first app open
    /// (empty state); after that the user's toggles stick across
    /// navigation — returning from Edit food, switching tabs —
    /// and browsing another day and back restores that day's
    /// choices. A day never touched starts collapsed.
    @State private var expandedMealsByDay: [Date: Set<Meal>] = [:]
    @State private var path: [NutritionPage] = []
    /// Reports pushed-ness to MainTabView (Patch 570 #10):
    /// the bar persists on pushed pages; this drives the
    /// bottom clearance reserved under them. Defaults to
    /// always-false so standalone/preview construction is
    /// unaffected.
    var pushedPage: Binding<Bool> = .constant(false)
    /// Per-macro meal-header chip visibility (Display Settings sheet).
    /// Persisted with @AppStorage so a change survives relaunch;
    /// defaults all ON; the hero macros always show.
    @AppStorage("nutrition.display.showCalChip") private var showCalChip = true
    @AppStorage("nutrition.display.showProteinChip") private var showProteinChip = true
    @AppStorage("nutrition.display.showCarbsChip") private var showCarbsChip = true
    @AppStorage("nutrition.display.showFatChip") private var showFatChip = true
    /// Patch 120 (N-08): the Smart Suggestions switch — whether
    /// the search sheet shows the Often-logged suggestions
    /// section. Default ON; persisted like the chip toggles.
    @AppStorage("nutrition.display.smartSuggestions") private var showSmartSuggestions = true
    /// The meal food search was opened for, or nil. Food search is
    /// the flow's one sheet: Worker E's FoodSearchView owns its
    /// own NavigationStack, and pushing it here would nest stacks.
    @State private var searchRequest: NutritionSearchRequest?
    @State private var entryToCopy: FoodEntry?
    /// Patch 264: a copy/delete save failed — plain message
    /// instead of the row silently staying/vanishing unsaved.
    @State private var showSaveFailedAlert = false
    @State private var saveMealMeal: Meal = .breakfast
    /// Patch 553: simple hold-and-drag reorder inside
    /// one meal — hold a food, drag the same row, let go
    /// and it commits. No reorder mode, no Done pill
    /// (Patch 545's mode ghosted and reshaped rows;
    /// Michael: "It should be a simple hold and drag").
    /// True only while a row is lifted, to freeze the
    /// page scroll under the drag. Cross-meal moves stay
    /// on multi-select Move (540) and VoiceOver below.
    @State private var reorderDragging = false
    @State private var entryReorderTip = EntryReorderTip()
    /// Patch 415: last one-tap repeat per meal/day, so a fast
    /// double tap cannot log yesterday's meal twice before
    /// @Query refreshes and the pill disappears.
    @State private var lastRepeatAt: [String: Date] = [:]
    /// Patch 536: first-use tip for the food-row
    /// swipes (right Copy, left Delete), anchored on
    /// the first logged food of the first expanded
    /// meal — never over an empty day.
    @State private var foodSwipeTip = FoodSwipeTip()
    /// Patch 540: Mail-style multi-select over the viewed
    /// day's logged foods. While active, rows show check
    /// circles and tap toggles selection; swipe and drag are
    /// off (the row renders without its swipe host and the
    /// drag/drop modifiers are not attached).
    @State private var selectionMode = false
    @State private var selectedEntryIDs: Set<PersistentIdentifier> = []
    /// Patch 576/579: the held row, so the long-hold
    /// release cannot uncheck it (one-shot, no clock —
    /// see `platonHoldGuardConsumes`).
    @State private var selectionHoldGuard: PersistentIdentifier?
    /// Patch 579: the root scroll view's proxy, kept so
    /// entering selection can scroll the held row clear
    /// of the floating bars if it was trapped under
    /// them. Assigned on appear; never read in body.
    @State private var rootScrollProxy: ScrollViewProxy?
    /// Patch 540: which bulk meal dialog is up, if any.
    @State private var bulkMealAction: BulkMealAction?

    private enum BulkMealAction: Identifiable, Equatable {
        case move
        case copy
        var id: String { self == .move ? "move" : "copy" }
        var title: String { self == .move ? "Move to meal" : "Copy to meal" }
    }

    private var profile: Profile? { profiles.first }

    /// Patch 261: everything the root renders for the viewed
    /// day, computed ONCE per body pass. Before, each computed
    /// property re-scanned the whole food history with
    /// `isSameDay` (a Calendar call per entry) and re-ran the
    /// target chain: dayEntries per meal, four macro reduces,
    /// calorieTop/macroTop/macroRanges/effectiveCalorieCenter
    /// (each rebuilding the cardio dict + calculation weight),
    /// hero top/badge/over-under — roughly 25 full scans per
    /// render. Now: one range-compare pass over the entries
    /// (day interval, no per-entry Calendar call) accumulating
    /// entries, per-meal groups, and macro sums together, and
    /// the target chain evaluated once with shared inputs.
    /// Values are identical; only recomputation is removed.
    private struct DaySnapshot {
        var entries: [FoodEntry] = []
        var byMeal: [Meal: [FoodEntry]] = [:]
        /// Patch 415: the previous day's entries by meal, for
        /// the one-tap repeat pill on an empty meal. Gathered
        /// in the same single pass — no extra history scan.
        var previousByMeal: [Meal: [FoodEntry]] = [:]
        var calories: Double = 0
        var protein: Double = 0
        var carbs: Double = 0
        var fat: Double = 0
        /// Calorie centre (the old `calorieTop` /
        /// `effectiveCalorieCenter` — they were the same call).
        var calorieCenter: Double?
        var calorieRangeTop: Double?
        var heroCalorieTop: Double?
        var calorieRangeLow: Double?
        var macroTop: (protein: Double, carbs: Double, fat: Double)?
        var macroRanges: (protein: ClosedRange<Int>, carbs: ClosedRange<Int>, fat: ClosedRange<Int>)?
        var isOverRange: Bool = false
        var isUnderRange: Bool = false
    }

    private var daySnapshot: DaySnapshot {
        var snap = DaySnapshot()
        // Range compare instead of isSameDay per entry: the
        // viewed day's [start, end) interval, computed once.
        let interval = Calendar.current.dateInterval(of: .day, for: selectedDate)
        let dayStart = interval?.start ?? Calendar.current.startOfDay(for: selectedDate)
        let dayEnd = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart
        // Patch 415: previous day's interval, for repeat.
        let previousStart = Calendar.current.date(byAdding: .day, value: -1, to: dayStart)
            ?? dayStart
        for entry in allEntries {
            if entry.date >= dayStart && entry.date < dayEnd {
                snap.entries.append(entry)
                snap.byMeal[entry.meal, default: []].append(entry)
                snap.calories += entry.calories
                snap.protein += entry.protein
                snap.carbs += entry.carbs
                snap.fat += entry.fat
            } else if entry.date >= previousStart && entry.date < dayStart {
                snap.previousByMeal[entry.meal, default: []].append(entry)
            }
        }
        // Patch 267: manual drag order within each meal
        // (ordered entries first by sortOrder, never-ordered
        // after by date — new logs append, old data unchanged).
        for meal in Array(snap.byMeal.keys) {
            snap.byMeal[meal] = Self.ordered(snap.byMeal[meal] ?? [])
        }
        // Target chain, once, with shared inputs. Logged cardio
        // calories by day (groupCardioCaloriesByDay owns the
        // cardio-kind rule); steps always [:] — no step source
        // in this build, never faked. Calculation weight: the
        // rolling median once at least 3 distinct days in the
        // last 7 carry a weigh-in, else nil (Dec 6 decision;
        // the setup weight never feeds this math).
        if let profile {
            let cardioCaloriesByDay = groupCardioCaloriesByDay(activities: activities.map {
                (date: $0.date, kind: $0.kind, calories: $0.calories)
            })
            let calculationWeight = Platon.tdeeWeight(
                weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
                endDate: Date()
            )
            snap.calorieCenter = PlatonTargets.calorieCenter(
                profile: profile, weightLbs: calculationWeight,
                cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
            snap.macroTop = PlatonTargets.macroTargets(
                profile: profile, weightLbs: calculationWeight,
                cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
            snap.macroRanges = PlatonTargets.macroRanges(
                profile: profile, weightLbs: calculationWeight,
                cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: [:])
        }
        // Range top = centre + 50, low = centre - 50 (the UI
        // presentation rule); the hero measures against the
        // positive/finite top only (positiveTargetTop).
        snap.calorieRangeTop = snap.calorieCenter.map { $0 + 50 }
        snap.calorieRangeLow = snap.calorieCenter.map { $0 - 50 }
        snap.heroCalorieTop = positiveTargetTop(snap.calorieRangeTop)
        snap.isOverRange = snap.heroCalorieTop.map { snap.calories > $0 } ?? false
        snap.isUnderRange = snap.heroCalorieTop != nil
            && (snap.calorieRangeLow.map { snap.calories < $0 } ?? false)
        // Patch 336 (user, Dec 19, 2026): the under/over/in
        // range badge beside the toggle is gone — it added no
        // value over the Remaining headline and the bar.
        // isOverRange/isUnderRange stay for the headline and
        // bar colouring. Patch 338 puts the target range
        // itself (calorieRangeLow–heroCalorieTop) in that
        // top-right slot instead.
        return snap
    }

    /// Day entries for action paths (snapshot/save), range
    /// compare, computed on demand — not per render.
    private func entries(for meal: Meal) -> [FoodEntry] {
        entries(for: meal, on: selectedDate)
    }

    /// Patch 295: explicit-day entries for captured-date flows.
    private func entries(for meal: Meal, on day: Date) -> [FoodEntry] {
        let interval = Calendar.current.dateInterval(of: .day, for: day)
        let dayStart = interval?.start ?? Calendar.current.startOfDay(for: day)
        let dayEnd = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart
        return Self.ordered(allEntries.filter {
            $0.meal == meal && $0.date >= dayStart && $0.date < dayEnd
        })
    }

    /// Patch 267 ordering rule, stated once: entries with a
    /// manual `sortOrder` (> 0) first, ascending; never-ordered
    /// entries (0) after them, by date. A drag renumbers the
    /// whole target meal, so a meal is either fully ordered or
    /// fully date-ordered — the two never interleave wrongly.
    private static func ordered(_ entries: [FoodEntry]) -> [FoodEntry] {
        entries.sorted { a, b in
            let aOrdered = a.sortOrder > 0
            let bOrdered = b.sortOrder > 0
            if aOrdered != bOrdered { return aOrdered }
            if aOrdered, a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            return a.date < b.date
        }
    }

    /// Patch 267: drag identity for one entry. ObjectIdentifier
    /// is unique per live object and the drag never leaves the
    /// process, so its description is a safe item-provider
    /// payload; lookup compares the same formatting.
    private static func dragKey(for entry: FoodEntry) -> String {
        "\(ObjectIdentifier(entry))"
    }

    /// Patch 267: commit a long-press drag. `beforeKey` is the
    /// row dropped on (nil = append to the meal); `after` is
    /// the drop's lower-half rule. Renumbers the target meal
    /// 1...n and moves the entry; meal chips/totals follow
    /// from @Query. Checked save: failure rolls back and says
    /// so plainly, entry stays where it was.
    private func moveDraggedEntry(key: String, to meal: Meal, beforeKey: String?, after: Bool) -> Bool {
        guard let dragged = allEntries.first(where: { Self.dragKey(for: $0) == key }) else {
            return false
        }
        if beforeKey == key { return true } // dropped on itself
        var target = entries(for: meal).filter { $0 !== dragged }
        var index = target.count
        if let beforeKey,
           let rowIndex = target.firstIndex(where: { Self.dragKey(for: $0) == beforeKey }) {
            index = after ? rowIndex + 1 : rowIndex
        }
        target.insert(dragged, at: index)
        withAnimation(PlatonMotion.spring) {
            dragged.meal = meal
            for (offset, entry) in target.enumerated() {
                entry.sortOrder = Double(offset + 1)
            }
        }
        if !modelContext.platonSave() {
            showSaveFailedAlert = true
            return false
        }
        return true
    }

    /// Patch 553: release commits the meal's new order —
    /// renumber sortOrder 1...n, dates untouched (times
    /// travel). A failed save restores the old numbers
    /// and returns false so the row slides back home.
    private func commitFoodReorder(_ orderedEntries: [FoodEntry]) -> Bool {
        let oldOrders = orderedEntries.map(\.sortOrder)
        for (offset, entry) in orderedEntries.enumerated() {
            entry.sortOrder = Double(offset + 1)
        }
        guard modelContext.platonSaveChecked() else {
            for (entry, oldOrder) in zip(orderedEntries, oldOrders) {
                entry.sortOrder = oldOrder
            }
            showSaveFailedAlert = true
            return false
        }
        return true
    }

    var body: some View {
        // Patch 261: one snapshot per body pass (see DaySnapshot).
        let snap = daySnapshot
        NavigationStack(path: $path) {
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    // Patch 300 (user, Dec 17, 2026): the
                    // day pager rides the header's trailing
                    // slot and the Consumed/Remaining toggle
                    // + Full Breakdown moved INTO the macro
                    // card (toggle top, breakdown centred
                    // below Fat) — the two separate rows
                    // that pushed this tab's first card
                    // below every other tab's are gone, so
                    // the hero starts on the shared line.
                    // Patch 575: the whole-page day swipe
                    // (Patch 569) is removed — horizontal
                    // swipe switches tabs (MainTabView),
                    // dates move by chevron/day-jump. A
                    // swipe starting on a food row still
                    // belongs to the row (Copy/Delete
                    // reveal, hold-drag reorder) and a
                    // segment slide to the segment; both
                    // stand the tab swipe down
                    // (Design.swift).
                    // Patch 573: large title in the
                    // content; the day pager moved to the
                    // pinned bar (below), where it stays
                    // live scrolled, mockups B/C.
                    PlatonTabHeader(title: "Nutrition")
                    calorieHeroCard(snap)
                    mealsCard(snap)
                }
                .padding(.horizontal, PlatonLayout.margin)
                // Patch 573: large title rests under the
                // pinned bar (see `tabRootTopInset`).
                .padding(.top, PlatonLayout.tabRootTopInset)
                .padding(.bottom, PlatonLayout.margin)
                // Patch 733: margin only — the shell
                // owns the 106pt scroll clearance
                // (MainTabView, total 118pt; Patch 211's
                // per-root padding, moved to its
                // owner). While selecting, the
                // safe-area inset below reserves the
                // selection-bar stack (Patch 589), so
                // the shell margin stands down on this
                // scroll view (see below) instead of
                // double-counting it.
                // Patch 562: re-tap scroll-to-top anchor.
                .id(PlatonTabRetap.topAnchorID)
                // Patch 575: NO whole-page day swipe — a
                // horizontal swipe switches tabs now
                // (MainTabView); dates change by the day
                // pager chevrons / day-jump calendar only.
            }
            // Patch 579: the scroll freeze sits on the
            // ScrollView itself, not the whole stack —
            // it can only ever freeze this root's scroll,
            // never a pushed page's.
            .scrollDisabled(reorderDragging)
            // Patch 733: selection stack owns the
            // bottom while selecting (Patch 589
            // inset below); otherwise the shell
            // clearance, return-pill extra included.
            .contentMargins(.bottom, selectionMode ? 0 : scrollBottomClearance, for: .scrollContent)
            // Patch 589: the selection bar is a floating
            // overlay, so the scroll view thought a held
            // row under it was "visible" and scrollTo left
            // it covered (Dec 27 11:41 PM video: the bar
            // sat over the held Sola bread; Michael's
            // screenshot shows it fully above the bar).
            // A bottom safe-area inset while selecting
            // shrinks the scroll viewport to the bar's
            // top edge, so scrollTo brings the held row
            // into the clear and no row can rest under
            // the bar/tab-bar stack. Transparent and
            // hit-test-free: the bar itself is unchanged.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selectionMode {
                    Color.clear
                        .frame(height: PlatonLayout.bottomClearance
                            + PlatonLayout.selectionBarClearance)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { rootScrollProxy = scrollProxy }
            // Patch 573: pinned large-title bar; the day
            // pager rides it (see `PlatonTabHeader`).
            .platonLargeTitleBar { dayPager }
            // Patch 562 (Apple-feel #7): re-tapping the
            // Nutrition tab pops this stack to the root, or
            // scrolls the root to the top.
            .platonTabRetap(tag: 1) { reduceMotion in
                if path.isEmpty {
                    PlatonTabRetap.scrollToTop(scrollProxy, reduceMotion: reduceMotion)
                } else if !PlatonInteractivePopGuard.Center.isActive {
                    // Patch 570 (#10): never pop a guarded
                    // page by re-tap — its Back asks first.
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                        path = []
                    }
                }
            }
            }
            .background(PlatonField())
            .onChange(of: selectedDate) {
                // Patch 450: browsing to a past day stops
                // following today; landing back on today
                // resumes it.
                followingToday = selectedDate.isSameDay(as: Date())
                // Patch 540: selection belongs to one day —
                // browsing away ends it rather than carrying
                // checks onto another day's rows.
                endSelection()
                reorderDragging = false
            }
            // Patch 256: no onAppear reset. It fired on every
            // reappear — including popping back from Edit food —
            // collapsing meals the user had expanded, mid pop
            // transition (the double-image ghost on return).
            // Collapsed-first-open comes from the empty initial
            // state; toggles then persist per day (see
            // expandedMealsByDay).
            // Patch 450: NO reset on foreground return. Dec 22
            // video: Nutrition was on Friday Dec 18, Michael
            // left to the Home screen and came straight back,
            // and the pager had jumped to Today. Leaving is
            // not closing — the viewed day survives; only a
            // cold launch (fresh @State above) starts on
            // today. Supersedes Patch 100 (M33)'s reset,
            // keeping its stale-stamp protection through
            // `followingToday`: a pager left ON today follows
            // the calendar across midnight, a browsed past
            // day stays put. Open flows still carry their
            // captured day (Patch 295), so this cannot
            // retarget an in-flight log either way.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                if followingToday, !selectedDate.isSameDay(as: Date()) {
                    selectedDate = Date()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if followingToday, !selectedDate.isSameDay(as: Date()) {
                    selectedDate = Date()
                }
            }
            // Patch 295: Dashboard past-day hand-off — the
            // notification carries the day being viewed there;
            // Nutrition opens on that same day. No date payload
            // (check-in flow) leaves the pager untouched.
            .onReceive(NotificationCenter.default.publisher(for: .platonOpenNutritionTab)) { note in
                if let day = note.object as? Date {
                    selectedDate = day.isSameDay(as: Date())
                        ? Date()
                        : Calendar.current.startOfDay(for: day)
                }
            }
            .sheet(item: $searchRequest) { request in
                // Add Food is presented from inside FoodSearchView,
                // so dismissing it returns to search with the query
                // intact instead of dropping back here.
                // Patch 323: logging from search expands the
                // meal it landed in, so on return the new food
                // is visible. Cancelling out of search expands
                // nothing; toggles otherwise stick per day for
                // the session (Patch 256), collapsed on launch.
                FoodSearchView(meal: request.meal, date: request.date, onLogged: { meal in
                    expandMeal(meal, on: request.date)
                })
            }
            .platonInstantTransition(value: searchRequest?.id) // Patch 332: item identity
            .navigationDestination(for: NutritionPage.self) { page in
                nutritionDestination(page, snap: snap)
            }
            // Patch 120 (N-03): the Copy flow is a sheet with
            // the food name, brand, a set-note, and one row
            // per target meal. Same behavior: same portion,
            // other meals only; a row tap copies and
            // dismisses, swipe/back dismiss without copying.
            // Patch 568: a true detent sheet, modal.
            .overlay {
                nutritionPopDialog
            }
            // Patch 540: the bulk-action bar floats above
            // the tab bar while selecting (bottomClearance
            // is the tab bar's reserved height; one gap
            // above it). Bulk delete ends selection first,
            // so this bar and the Patch 533 undo pill never
            // stack.
            .overlay(alignment: .bottom) {
                if selectionMode {
                    PlatonSelectionActionBar(selectedCount: selectedEntryIDs.count, onDone: { endSelection() }) {
                        PlatonSelectionBarButton(
                            title: "Move", systemImage: "arrow.right.circle",
                            isEnabled: !selectedEntryIDs.isEmpty
                        ) { bulkMealAction = .move }
                        PlatonSelectionBarButton(
                            title: "Copy", systemImage: "plus.square.on.square",
                            isEnabled: !selectedEntryIDs.isEmpty
                        ) { bulkMealAction = .copy }
                        PlatonSelectionBarButton(
                            title: "Save as meal", systemImage: "square.and.arrow.down",
                            isEnabled: !selectedEntryIDs.isEmpty
                        ) { saveSelectionAsMeal() }
                        PlatonSelectionBarButton(
                            title: "Delete", systemImage: "trash",
                            isDestructive: true,
                            isEnabled: !selectedEntryIDs.isEmpty
                        ) { deleteSelectedEntries() }
                    }
                    .padding(.bottom, PlatonLayout.bottomClearance + PlatonLayout.gap)
                    // Patch 575: transition lives in the bar
                    // (opaque travel, no fade ghost).
                }
            }
            .animation(PlatonMotion.spring, value: selectionMode)
            // Patch 93.3: hide the floating tab bar on any
            // pushed page — the path signal, reported to
            // MainTabView. Also onAppear, so returning to this
            // tab with a pushed page (or at root) reports the
            // current depth, not a stale one.
            .onChange(of: path) { _, _ in pushedPage.wrappedValue = !path.isEmpty }
            .onAppear { pushedPage.wrappedValue = !path.isEmpty }
            // Patch 575: tell MainTabView when this tab is
            // selecting, so the tab swipe stands down.
            .onChange(of: selectionMode) { _, active in
                NotificationCenter.default.post(
                    name: .platonSelectionModeChanged,
                    object: 1, userInfo: ["active": active])
            }
        }
        .platonInstantTransition(value: path) // Patch 332: full path, same-count swaps cut too
    }

    // Patch 568: the meal pickers are detent sheets (true
    // pickers, modal over the tab bar); a failed save keeps
    // the sheet open for the retry, banner inside it, as
    // the old pop did. The page banner still covers the
    // no-sheet failures (bulk delete).
    private var nutritionPopDialog: some View {
        Group {
            if showSaveFailedAlert {
                // Patch 565 (Apple-feel #10): non-modal banner,
                // not a modal OK dialog — the page stays live
                // for the retry.
                PlatonFeedbackBanner(
                    message: "Couldn't save — nothing changed. Tap again to retry."
                ) { showSaveFailedAlert = false }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, PlatonLayout.gap)
            }
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: platonSheetBinding($bulkMealAction),
                    title: bulkMealAction?.title ?? "Copy to meal",
                    onClose: { bulkMealAction = nil }) {
                    if let bulkAction = bulkMealAction {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            if showSaveFailedAlert {
                                PlatonFeedbackBanner(
                                    message: "Couldn't save — nothing changed. Tap again to retry."
                                ) { showSaveFailedAlert = false }
                            }
                            Text(bulkAction == .move
                                ? "Move \(selectedEntryIDs.count) selected \(selectedEntryIDs.count == 1 ? "food" : "foods") to another meal."
                                : "Add copies of \(selectedEntryIDs.count) selected \(selectedEntryIDs.count == 1 ? "food" : "foods") — same portions — to another meal.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            VStack(spacing: PlatonLayout.gapRow) {
                                ForEach(bulkTargetMeals, id: \.self) { meal in
                                    mealPickerRow(meal) {
                                        performBulkMealAction(bulkAction, to: meal)
                                    }
                                }
                            }
                        }
                    }
                }
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: platonSheetBinding($entryToCopy),
                    title: "Copy to meal",
                    onClose: { entryToCopy = nil }) {
                    if let entry = entryToCopy {
                        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                            if showSaveFailedAlert {
                                PlatonFeedbackBanner(
                                    message: "Couldn't save — nothing changed. Tap again to retry."
                                ) { showSaveFailedAlert = false }
                            }
                            VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                                Text(entry.foodName)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.text)
                                if let brand = entry.brand, !brand.isEmpty {
                                    Text(brand)
                                        .platonFont(PlatonType.sub, weight: .medium)
                                        .foregroundStyle(PlatonColor.muted)
                                }
                            }
                            Text("Add a copy of this food — same portion — to another meal.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            VStack(spacing: PlatonLayout.gapRow) {
                                ForEach(copyTargetMeals, id: \.self) { meal in
                                    mealPickerRow(meal) {
                                        copyEntryToMeal(meal)
                                    }
                                }
                            }
                        }
                    }
                }
        }
    }

    /// Patch 568: the one meal-picker row both sheets share
    /// (the old pop dialogs each copied it).
    private func mealPickerRow(_ meal: Meal, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(meal.label)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.muted)
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(minHeight: PlatonLayout.rowCardHeight)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    // Patch 548: destination switch extracted from `body`
    // so it type-checks as its own expression (the giant
    // body timed out the compiler). Destinations identical.
    @ViewBuilder
    private func nutritionDestination(_ page: NutritionPage, snap: DaySnapshot) -> some View {
        switch page {
        case .editEntry(let id):
            if let entry = allEntries.first(where: { $0.persistentModelID == id }) {
                // Owned by Worker E (AddFoodView), a pushed
                // page: no own stack. Rebuild the FoodItem
                // from the stored entry for editing. The
                // catalog lookup (Patch 93.1, G1) recovers
                // the bundled record's verified per-unit
                // weights — the entry stores its own values
                // but no weights, so without it a re-edit
                // would lose grams<->tablespoons conversion.
                // Patch 149 (F100): the lookup returns nil
                // for "Custom food:<name>" keys (and for
                // purged/live-lookup keys), so a relogged
                // saved-meal entry falls back to the
                // saved-meal snapshot it was relogged from
                // (`savedMealItemMatching`), which carried
                // the weights — the entry recovers them
                // without depending solely on the lookup.
                AddFoodView(
                    food: FoodItem(
                        id: UUID().uuidString, name: entry.foodName, brand: entry.brand,
                        serving: entry.servingAmount, servingUnit: entry.servingUnit,
                        calories: entry.calories, protein: entry.protein,
                        carbs: entry.carbs, fat: entry.fat,
                        fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                        barcode: nil, source: "Logged food",
                        servingWeightGrams: entry.servingWeightGrams,
                        unitWeightsGrams: entry.foodKey.flatMap { FoodDatabase.lookupByFoodKey($0)?.unitWeightsGrams }
                            ?? savedMealItemMatching(entry)?.unitWeightsGrams,
                        cholesterol: entry.cholesterol, vitaminC: entry.vitaminC,
                        vitaminD: entry.vitaminD, vitaminB12: entry.vitaminB12,
                        calcium: entry.calcium, iron: entry.iron,
                        magnesium: entry.magnesium, potassium: entry.potassium,
                        zinc: entry.zinc
                    ),
                    meal: entry.meal, date: entry.date, existingEntry: entry
                )
            } else {
                PlatonEmptyState(message: "This food entry no longer exists.", systemImage: "fork.knife")
                    .platonSheetTopChrome(title: "Edit food")
            }
        case .displaySettings:
            DisplaySettingsPage(
                showCalories: $showCalChip,
                showProtein: $showProteinChip,
                showCarbs: $showCarbsChip,
                showFat: $showFatChip,
                showSmartSuggestions: $showSmartSuggestions
            )
            .platonSheetTopChrome(title: "Display settings")
        case .breakdown(let capturedDate):
            FullBreakdownPage(entries: dayEntries(on: capturedDate), date: capturedDate, calorieTop: snap.heroCalorieTop, macroTop: snap.macroTop, macroRanges: snap.macroRanges, calorieCenter: snap.calorieCenter, sex: profile?.sex, ageYears: profile?.effectiveAgeYears)
                .platonSheetTopChrome(title: "Full Breakdown")
        case .copyMeals(let capturedDate):
            CopyMealsPage(
                destinationDate: capturedDate,
                allEntries: allEntries,
                onCopy: { source, meals in copyMealsFromDate(source: source, meals: meals, to: capturedDate) }
            )
            .platonSheetTopChrome(title: "Copy meals")
        case .saveMeal(let capturedDate):
            SaveMealPage(
                meal: $saveMealMeal,
                // Patch 120 (N-16): each tuple carries the
                // day's calorie + protein sums for the
                // trailing `.lm1`/`.lm2` meta.
                // Patch 295: counted on the captured day.
                mealCounts: Meal.allCases.map { meal in
                    let mealEntries = entries(for: meal, on: capturedDate)
                    var calories: Double = 0
                    var protein: Double = 0
                    for entry in mealEntries {
                        calories += entry.calories
                        protein += entry.protein
                    }
                    return (meal, mealEntries.count, calories, protein)
                },
                onSelectMeal: { path.append(.createSavedMeal($0, capturedDate)) }
            )
            .platonSheetTopChrome(title: "Save meal")
        case .createSavedMeal(let meal, let capturedDate):
            // Patch 92 (D): the Create New Meal screen.
            // The name prefills "{Mon D} {Meal}" from the
            // day being saved (the selected Nutrition
            // day, which is the device date in the normal
            // flow — never hard-coded). Saving inserts
            // the edited snapshot and returns to the
            // Nutrition tab (the pre-existing landing:
            // the old name step dismissed to the tab).
            SavedMealEditorView(
                initialName: savedMealNamePrefill(for: meal, on: capturedDate),
                initialItems: snapshotItems(for: meal, on: capturedDate),
                otherNames: savedMeals.map(\.name),
                saveButtonTitle: "Create meal",
                title: "Create new meal",
                meal: meal,
                date: capturedDate,
                onSave: { name, items in
                    // Patch 150 (F102): the editor
                    // dismisses only on a saved insert
                    // (see `editorSaveButton`); the stack
                    // returns to the tab only then too.
                    guard insertSavedMeal(name: name, items: items) else { return false }
                    path.removeAll()
                    return true
                }
            )
        case .createSavedMealFromSelection(let capturedDate, let entryIDs):
            // Patch 540: the picked foods snapshot into
            // the same Create New Meal editor. Name
            // prefills from the one meal they all came
            // from, else the plain day + "Meal". Saving
            // returns to the tab and ends selection.
            let picked = selectedEntries(ids: Set(entryIDs), on: capturedDate) // Patch 549: route carries [PersistentIdentifier]; selectedEntries takes a Set
            SavedMealEditorView(
                initialName: selectionMealNamePrefill(entries: picked, on: capturedDate),
                initialItems: snapshotItems(entries: picked),
                otherNames: savedMeals.map(\.name),
                saveButtonTitle: "Create meal",
                title: "Create new meal",
                meal: picked.first?.meal ?? .breakfast,
                date: capturedDate,
                onSave: { name, items in
                    guard insertSavedMeal(name: name, items: items) else { return false }
                    endSelection()
                    path.removeAll()
                    return true
                }
            )
        case .savedMeals:
            SavedMealsManagePage(
                savedMeals: savedMeals,
                onDelete: { deleteSavedMeal($0) },
                onRenameRequest: { path.append(.renameMeal($0.persistentModelID)) }
            )
            .platonSheetTopChrome(title: "Saved meals")
        case .renameMeal(let id):
            if let meal = savedMeals.first(where: { $0.persistentModelID == id }) {
                RenameSavedMealPage(
                    meal: meal,
                    otherNames: savedMeals.filter { $0.persistentModelID != meal.persistentModelID }.map(\.name),
                    onRename: { name in
                        // Patch 150 (F102): pop only when
                        // the rename actually saved.
                        if renameSavedMeal(meal, to: name), !path.isEmpty { path.removeLast() }
                    }
                )
                .platonSheetTopChrome(title: "Rename saved meal")
            } else {
                PlatonEmptyState(message: "This saved meal no longer exists.", systemImage: "tray")
                    .platonSheetTopChrome(title: "Rename saved meal")
            }
        case .recipes(let capturedDate):
            RecipesPage(
                recipes: recipes,
                onSelect: { path.append(.logRecipe($0.persistentModelID, capturedDate)) }
            )
            .platonSheetTopChrome(title: "Recipes")
        case .logRecipe(let id, let capturedDate):
            if let recipe = recipes.first(where: { $0.persistentModelID == id }) {
                LogRecipePage(
                    recipe: recipe,
                    date: capturedDate,
                    onLog: { meal, servings in
                        // Patch 265: pop to the tab (meal
                        // expanded, so the new entries are
                        // visible) only when the log
                        // actually saved; on failure the
                        // page stays and says so plainly.
                        guard logRecipe(recipe, to: meal, servings: servings, on: capturedDate) else { return false }
                        expandMeal(meal, on: capturedDate)
                        path.removeAll()
                        return true
                    }
                )
                .platonSheetTopChrome(title: "Log recipe")
            } else {
                PlatonEmptyState(message: "This recipe no longer exists.", systemImage: "tray")
                    .platonSheetTopChrome(title: "Log recipe")
            }
        }
    }

    // MARK: - Body sections (SH-5, Patch 31)
    //
    // Extracted from `body` exactly as the Patch 27 DEXA
    // extraction was done: wording, gating, and state reads are
    // identical; only the expression is split so the compiler
    // type-checks each section separately.

    /// Calorie hero card (Patch 41, reference layout): huge number
    /// + small "Cal" unit, the calorie bar, and the three macro
    /// columns inside this card. Values, the bar rule, and the
    /// remaining/over math are unchanged from the pre-Patch-41
    /// hero; only placement moved — Patch 300 put the
    /// Consumed/Remaining toggle at the top of this card and
    /// Full Breakdown centred below the macro columns (they
    /// were a separate row above the card), and the macro
    /// columns moved in from the separate row.
    private func calorieHeroCard(_ snap: DaySnapshot) -> some View {
        // Patch 484: shared hero height with Hydration (see
        // `PlatonLayout.tabHeroCardHeight`) — this card's own
        // stack is what the token was measured from, so the
        // floor changes nothing here today and keeps the two
        // tabs the same height if either stack shrinks.
        PlatonCard(minHeight: PlatonLayout.tabHeroCardHeight) {
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                // Patch 300: back-to-today inside the card
                // (trailing, top) — it used to be a row
                // under the pager, pushing the hero down
                // on off-today days. Card top never moves.
                if !selectedDate.isSameDay(as: Date()) {
                    HStack {
                        Spacer()
                        PlatonBackToTodayButton { selectedDate = Date() }
                    }
                }
                // Patch 300: Consumed/Remaining toggle at
                // the top of the macro section. Patch 526
                // (Card A, user-picked mockup Dec 25, 2026):
                // the calorie range left this row's corner
                // pill (Patch 338) and now sits beside the
                // big number below — "1837 / 1750–1850 Cal"
                // — the same centre ± 50 low–high the bar,
                // Full Breakdown, and Dashboard already use.
                HStack(spacing: PlatonLayout.gap) {
                    PlatonSegmentControl(options: [true, false], selection: $showConsumed) { $0 ? "Consumed" : "Remaining" }
                    Spacer()
                }
                .padding(.bottom, PlatonLayout.space4)
                HStack(alignment: .lastTextBaseline, spacing: PlatonLayout.space4) {
                    if showConsumed {
                        Text(groupedWholeNumber(snap.calories))
                            .platonFont(PlatonType.hero, weight: .bold)
                            .tracking(PlatonType.trackingHero)
                            .monospacedDigit()
                            // Patch 100 Delta 3 (beauty #2):
                            // calories glide to the new total on
                            // the shared spring as foods are
                            // logged/removed.
                            .platonRollingNumber(value: snap.calories)
                            // Patch 592: day identity — a day
                            // change cuts, same-day logging rolls.
                            .id(Calendar.current.startOfDay(for: selectedDate))
                        // Patch 526 (Card A): the target range
                        // beside the number, muted sub size.
                        // Only for a usable positive range;
                        // no profile or an invalid target
                        // shows plain "Cal", never an
                        // invented range.
                        if let low = snap.calorieRangeLow,
                           let high = snap.heroCalorieTop,
                           low > 0, low.isFinite {
                            // Patch 735: calories of the target, in words.
                            Text("Cal · target \(groupedWholeNumber(low))–\(groupedWholeNumber(high))")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .accessibilityLabel("Target range \(low.macroWholeNumber) to \(high.macroWholeNumber) kilocalories")
                        } else {
                            Text("Cal")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    } else if let top = snap.heroCalorieTop {
                        // Remaining headline mirrors Consumed mode
                        // (Patch 99): just the number + small
                        // "Cal" — no "calories remaining"
                        // wording. Patch 120 (N-01): over the
                        // target the headline reads the OVER amount
                        // in amber. Patch 336 removed the range
                        // badge; this headline is the one place
                        // the over/remaining amount reads.
                        Text(groupedWholeNumber(snap.isOverRange ? snap.calories - top : top - snap.calories))
                            .platonFont(PlatonType.hero, weight: .bold)
                            .tracking(PlatonType.trackingHero)
                            .monospacedDigit()
                            .foregroundStyle(snap.isOverRange ? PlatonColor.amber : PlatonColor.text)
                            // Patch 554: the value passed is
                            // the remaining/over amount shown,
                            // so logging the 120 Cal bagel
                            // rolls 1,800 down to 1,680.
                            .platonRollingNumber(
                                value: snap.isOverRange
                                    ? snap.calories - top
                                    : top - snap.calories
                            )
                            .id(Calendar.current.startOfDay(for: selectedDate))
                        // Patch 526 (Card A): Remaining reads
                        // "13 Cal left in range" (mockup);
                        // over the top it reads "Cal over
                        // range" in the same muted sub size,
                        // the number itself staying amber.
                        Text(snap.isOverRange ? "Cal over range" : "Cal left in range")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    } else if snap.calorieRangeTop != nil {
                        // A target exists but is not positive:
                        // honest about it instead of showing
                        // remaining/over text against it.
                        Text("Calorie target unavailable — check your targets.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    } else if profile == nil {
                        // No profile, Remaining mode: the reference
                        // no-target explainer, in the headline slot
                        // the old "set up your profile" line occupied.
                        // In Consumed mode the same explainer sits
                        // below the macro columns instead (see below),
                        // so it is never shown twice.
                        Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    } else {
                        // Patch 374: complete profile + too few
                        // weigh-in days is not a profile problem.
                        Text(profile?.sex != nil && profile?.heightInches != nil
                            ? "Log weigh-ins on at least 3 days — your target is calculated from your 7-day weight trend."
                            : "Set up your profile to see a calorie target.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                if let top = snap.heroCalorieTop {
                    // Patch 120 (N-12): the calorie bar turns amber
                    // out of range in EITHER direction — over the
                    // top, or under the range low — not over-only
                    // (Design.swift); otherwise it keeps the
                    // calorie colour.
                    PlatonBar(
                        value: snap.calories,
                        topOfRange: top,
                        fillColor: (snap.isOverRange || snap.isUnderRange) ? PlatonColor.amber : PlatonColor.calories
                    )
                    .id(Calendar.current.startOfDay(for: selectedDate))
                    // Patch 337 (user, Dec 19, 2026): no
                    // "N Cal remaining" line under the bar in
                    // Consumed mode — that is what the
                    // Remaining segment is for. Consumed shows
                    // eaten only; Remaining shows the
                    // remaining/over headline. The macro row's
                    // top padding below gives both modes the
                    // same spacing under the bar.
                }
                // 12pt below the calorie bar (D1/D2): the hero
                // stack's 8pt gap plus 4pt here, only when the bar
                // is present.
                HStack(spacing: PlatonLayout.gap) {
                    // Patch 120 (N-01): in Remaining mode the
                    // columns show the remaining/over amount; in
                    // Consumed mode they show what was eaten.
                    MacroColumn(title: "Protein", value: snap.protein, top: positiveTargetTop(snap.macroTop?.protein), range: snap.macroRanges?.protein, softTop: true, color: PlatonColor.protein, showsNoTargetCaption: profile != nil, showsRemaining: !showConsumed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Carbs", value: snap.carbs, top: positiveTargetTop(snap.macroTop?.carbs), range: snap.macroRanges?.carbs, color: PlatonColor.carbs, showsNoTargetCaption: profile != nil, showsRemaining: !showConsumed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MacroColumn(title: "Fat", value: snap.fat, top: positiveTargetTop(snap.macroTop?.fat), range: snap.macroRanges?.fat, color: PlatonColor.fat, showsNoTargetCaption: profile != nil, showsRemaining: !showConsumed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, snap.heroCalorieTop == nil ? 0 : 4)
                // Patch 592: macro columns cut on day change.
                .id(Calendar.current.startOfDay(for: selectedDate))
                // Patch 300: Full Breakdown centred at the
                // bottom of the macro section, below Fat
                // (user, Dec 17, 2026) — same pill, same
                // pushed page as the old row above the card.
                HStack {
                    Spacer()
                    fullBreakdownButton
                    Spacer()
                }
                .padding(.top, PlatonLayout.gapRow)
                if profile == nil, showConsumed {
                    // Reference no-target explainer (Consumed mode;
                    // in Remaining mode it is the headline above).
                    // Shown only when no profile exists.
                    Text("Set up your profile (Settings → Profile) to get calorie and macro targets for the day.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
        }
    }

    /// Full Breakdown pill (Patch 300: centred below the
    /// macro columns inside the hero card; was the right
    /// half of the deleted row above the card). Same
    /// behavior: pushes the same Full Breakdown page for
    /// the viewed day.
    private var fullBreakdownButton: some View {
        Button { path.append(.breakdown(selectedDate)) } label: {
            // Patch 120 (N-28): text ink (not accent).
            // Patch 206 (F166): chevron on the glyph token.
            HStack(spacing: PlatonLayout.space6) {
                Text("Full Breakdown")
                    .platonFont(PlatonType.sub, weight: .semibold)
                Image(systemName: "chevron.down")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .padding(.horizontal, PlatonLayout.gap)
            .padding(.vertical, PlatonLayout.gapRow)
            .frame(minHeight: 44)
            .background(PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.text)
            .clipShape(Capsule())
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }

    /// Meals card header: chips toggle + copy / save actions.
    /// V-19 / Patch 67: stack spacing 0 — meal-to-meal dividers
    /// are border-tops (`.meal + .meal`, L702) with no extra gap.
    /// The header carries the reference `.card-head` 12pt bottom
    /// margin (L452) itself, since it is a custom HStack rather
    /// than the shared section header.
    private func mealsCard(_ snap: DaySnapshot) -> some View {
        // Patch 415: repeat-pill day name, computed once for
        // all four meals instead of per pill per render.
        let repeatLabel = previousDayLabel
        // Patch 536: the food-swipe tip anchors in the
        // first expanded meal that has food logged.
        let tipMeal = Meal.allCases.first {
            expandedMeals.contains($0) && !(snap.byMeal[$0] ?? []).isEmpty
        }
        return PlatonCard {
            VStack(alignment: .leading, spacing: 0) {
                // Patch 340.2: gear-to-copy spacing tightened
                // further (340.1's 5.5pt was still too wide) so
                // the gear sits right, close to the copy button
                // (user Dec 20).
                HStack(spacing: PlatonLayout.gapRow - 9) {
                    Text("Meals")
                        .platonFont(PlatonType.body, weight: .bold)
                        .tracking(PlatonType.trackingSection)
                    Spacer()
                    // Patch 576 (mockup B): no "Select"
                    // word — holding a food row still
                    // opens multi-select checked.
                    // Patch 587: Done moved into the
                    // pinned selection bar — this header
                    // scrolls away, and with it went the
                    // only exit from selecting.
                    Button {
                        path.append(.displaySettings)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(NutHeadButtonStyle())
                    .accessibilityLabel("Display settings")
                    .accessibilityHint("Choose what the Meals card shows")
                    // Patch 563 (Apple-feel #8): native Menu
                    // on the copy button — system morph and
                    // drag-through; the fixed anchored card
                    // and its frame tracking are gone. Same
                    // four rows, same destinations.
                    Menu {
                        Button {
                            path.append(.copyMeals(selectedDate))
                        } label: {
                            Label("Copy meals", systemImage: "calendar")
                        }
                        // Patch 264: the saved-meals manage
                        // page (rename/delete) existed but
                        // nothing pushed it, so a saved meal
                        // could never be removed.
                        Button {
                            path.append(.saveMeal(selectedDate))
                        } label: {
                            Label("Save meal", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            path.append(.savedMeals)
                        } label: {
                            Label("Saved meals", systemImage: "tray.full")
                        }
                        // Patch 265: recipes were a silo
                        // (stored and importable, never
                        // loggable). This row opens the
                        // recipe list; a recipe logs to a
                        // chosen meal at a chosen number of
                        // servings.
                        Button {
                            path.append(.recipes(selectedDate))
                        } label: {
                            Label("Recipes", systemImage: "text.book.closed")
                        }
                    } label: {
                        Image(systemName: "square.on.square")
                    }
                    .buttonStyle(NutHeadButtonStyle())
                    .accessibilityLabel("Copy meals or save meal")
                    .accessibilityHint("Copy meals from another day, save this meal, or open saved meals and recipes")
                }
                .padding(.bottom, PlatonLayout.gap)
                // Patch 278: no "No logged foods yet." line — an
                // empty Meals card already says it (user Dec 17).
                ForEach(Meal.allCases.indices, id: \.self) { index in
                    if index > 0 {
                        Rectangle().fill(PlatonColor.line).frame(height: 1)
                    }
                    mealCard(
                        Meal.allCases[index],
                        entries: snap.byMeal[Meal.allCases[index]] ?? [],
                        previousEntries: snap.previousByMeal[Meal.allCases[index]] ?? [],
                        previousDayLabel: repeatLabel,
                        isTipAnchorMeal: Meal.allCases[index] == tipMeal
                    )
                }
            }
        }
    }

    /// Day pager: the shared `PlatonDayPager` (Patch 206,
    /// F225) — "Today" (or the weekday name off today) above
    /// the short date, chevrons change the day, centre tap
    /// opens the day-jump calendar popover (Patch 106, F26).
    /// Patch 300: compact header-slot form; back-to-today
    /// renders inside the hero card. Future days stay
    /// reachable.
    private var dayPager: some View {
        PlatonDayPager(
            title: dayPagerTitle,
            dateText: selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
            compact: true,
            onPrev: { moveDay(by: -1) },
            onNext: { moveDay(by: 1) },
            onTitleTap: { showDayJumpCalendar = true }
        )
        .popover(isPresented: $showDayJumpCalendar) {
            DayJumpCalendarPopover(selectedDate: selectedDate, allowFutureDays: true) { day in
                showDayJumpCalendar = false
                jumpToDay(day)
            }
            .presentationCompactAdaptation(.popover)
            .presentationBackground(PlatonColor.sheetBg) // Patch 364: opaque, no ghost-through
        }
    }

    /// Pager centre line: "Today" on today, otherwise the weekday
    /// name — the short date below always names the day, so the
    /// centre never claims a non-today is today.
    private var dayPagerTitle: String {
        selectedDate.isSameDay(as: Date())
            ? "Today"
            : selectedDate.formatted(.dateTime.weekday(.wide))
    }

    /// Day pager: chevron arrows (Patch 41 reference form;
    /// the old separate "Today" button is gone) plus the
    /// shared tracking day-swipe — Patch 569 (#6) on the
    /// whole page; the gesture rejects vertical drags, so
    /// it does not fight the scroll. Future days stay
    /// reachable: nothing is invented for them — past and
    /// future days are honestly empty when nothing was
    /// logged — and "today" wording is used only for today.
    /// Patch 569: one selection tick when the day actually
    /// changes, chevron and swipe alike (the tick lives
    /// here, not in the gesture, so it can never double).
    private func moveDay(by offset: Int) {
        if let moved = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) {
            PlatonHaptics.selection()
            selectedDate = moved
        }
    }

    /// Patch 106 (F26): jump straight to a day picked in the
    /// day-jump calendar popover. Same landing as a chevron tap:
    /// normalized to start of day. Future days stay reachable,
    /// as the chevrons allow — the popover is passed
    /// `allowFutureDays: true`. The day's entries follow
    /// automatically from `selectedDate`, exactly as chevron
    /// taps do.
    private func jumpToDay(_ day: Date) {
        // Patch 569 (#6): tick on a real day change, like
        // the chevrons; re-picking the viewed day is silent.
        if !day.isSameDay(as: selectedDate) {
            PlatonHaptics.selection()
        }
        selectedDate = Calendar.current.startOfDay(for: day)
    }

    /// Patch 256: the viewed day's remembered expansion set.
    private var expandedMeals: Set<Meal> {
        expandedMealsByDay[Calendar.current.startOfDay(for: selectedDate)] ?? []
    }

    /// Patch 323: expand one meal on one day — the landing
    /// state after anything is added to it (search log, saved
    /// meal, recipe, copy), so the user returns to Nutrition
    /// seeing what was added. Other meals keep their session
    /// state; nothing here persists past app close.
    private func expandMeal(_ meal: Meal, on date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        var meals = expandedMealsByDay[day] ?? []
        meals.insert(meal)
        expandedMealsByDay[day] = meals
    }

    private func toggleMeal(_ meal: Meal) {
        let day = Calendar.current.startOfDay(for: selectedDate)
        var meals = expandedMealsByDay[day] ?? []
        if meals.contains(meal) { meals.remove(meal) } else { meals.insert(meal) }
        // Patch 569 (#12): the shared disclosure — one tick,
        // shared spring (was the same tick + spring inline).
        PlatonDisclosure.toggle { expandedMealsByDay[day] = meals }
        // Session memory stays bounded: drop days older than
        // two weeks behind the viewed day.
        if let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: day) {
            expandedMealsByDay = expandedMealsByDay.filter { $0.key >= cutoff }
        }
    }

    private func mealCard(_ meal: Meal, entries mealEntries: [FoodEntry], previousEntries: [FoodEntry], previousDayLabel: String, isTipAnchorMeal: Bool = false) -> some View {
        let isExpanded = expandedMeals.contains(meal)
        // V-19 / Patch 67: outer spacing 0 — the head→items gap is
        // exactly the expanded block's 2pt top padding (`.meal-items`
        // padding 2px 0 10px, L941), with no stack gap added.
        let card = VStack(alignment: .leading, spacing: 0) {
            // V-11 / Patch 67: `.meal-head` (L703) — gap 2px,
            // padding 5px 0 (no horizontal padding). The chevron
            // lives INSIDE `.meal-toggle` after the chips (L3244),
            // not as a sibling between the toggle and the + button.
            // The + button stays an overlay over the toggle: a + tap
            // must open search without toggling expansion.
            // Reference order is label/chips, chevron indicator,
            // then the + button; the chevron is a plain indicator,
            // and the label/chips area toggles expansion.
            // Patch 110.1 (F48): the whole meal header toggles. The toggle
            // Button's label spans the full header row and the "+" lives in
            // an overlay above it, so every tap on the header toggles except
            // taps on the "+" circle itself, which open search only.
            Button {
                toggleMeal(meal)
            } label: {
                // `.meal-toggle` gap 10px (L705); `.mt`
                // tracking −0.01em = −0.16pt at 16pt (L708),
                // nowrap.
                HStack(spacing: PlatonLayout.space10) {
                    Text(meal.label)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .lineLimit(1)
                        // Patch 106 (F29): the meal name never
                        // truncates — it holds the priority and
                        // the chips absorb the squeeze.
                        .layoutPriority(1)
                    Spacer()
                    // Empty meals show no zero chips.
                    if !mealEntries.isEmpty, showCalChip || showProteinChip || showCarbsChip || showFatChip {
                        MealChips(
                            entries: mealEntries,
                            showCalories: showCalChip,
                            showProtein: showProteinChip,
                            showCarbs: showCarbsChip,
                            showFat: showFatChip
                        )
                        // Patch 106 (F29): no priority on the
                        // chips — the meal name keeps its room.
                    }
                    Image(systemName: "chevron.down")
                        .platonDisclosureChevron(expanded: isExpanded) // Patch 569 (#12)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.faint)
                        // Patch 91.10: breathing room between the
                        // chevron and the + circle. The reference
                        // quotes exactly 2px (`.meal-head` gap,
                        // L703) and the outer HStack mirrored it,
                        // so the chevron sat 2pt from the circle.
                        // Deliberate deviation, user-directed:
                        // +8pt trailing padding on the chevron
                        // glyph only (assistant-chosen value) —
                        // 10pt chevron-to-circle. Inside the
                        // toggle button, so both tap targets are
                        // unchanged: the toggle still spans the
                        // full width, the + stays 36pt at the
                        // card inset, row height unchanged.
                        // Patch 110.1: the 2pt outer gap is gone with the
                        // sibling HStack (the + is now an overlay), so the 8pt
                        // trailing padding is dropped — the 10pt gap is now the
                        // inner 10pt spacing alone, unchanged on screen.
                    // Patch 110.1: clear spacer reserving the "+" circle's
                    // space, so the label layout is unchanged now the "+"
                    // lives in the overlay below.
                    Color.clear
                        .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Patch 110.2 (F48): hit shape INSIDE the label — the
                // Button-level contentShape did not make the Spacer gap
                // tappable on the phone; the label itself must hit-test
                // as one full rectangle.
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .padding(.vertical, PlatonLayout.space5)
            // Patch 120 (N-13): the header tap target is 54pt
            // total (5pt vertical padding included) — the
            // reference `.meal-head` height.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .overlay(alignment: .trailing) {
                Button {
                    searchRequest = NutritionSearchRequest(meal: meal, date: selectedDate)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(NutMealAddButtonStyle())
                // Patch 540: adding mid-selection would
                // change the list under the checks.
                .disabled(selectionMode)
                .accessibilityLabel("Add food to \(meal.label)")
            }
            // Patch 415: one-tap repeat — an empty meal whose
            // previous day had entries offers them back in one
            // tap, no search sheet, no confirm. The pill
            // disappears the moment the meal has anything in
            // it, so it can never stack duplicates.
            // Patch 518: the pill is section content, so it
            // only shows while the meal is expanded — a
            // collapsed empty meal (Dinner, chevron down)
            // showed the pill anyway, so the row never
            // actually collapsed. Expanding brings it back.
            if isExpanded, mealEntries.isEmpty, !previousEntries.isEmpty {
                repeatMealRow(meal, previousEntries: previousEntries, dayLabel: previousDayLabel)
                    .transition(.identity)
            }
            mealEntriesList(meal, entries: mealEntries, previousEntries: previousEntries, isExpanded: isExpanded, isTipAnchorMeal: isTipAnchorMeal)
        }
        .clipped()
        // Patch 545: section drop target gone with the
        // system drag; cross-meal moves are multi-select
        // Move (540) / VoiceOver actions.
        return AnyView(card)
    }

    // Patch 548: expanded entries extracted from mealCard
    // for the same type-check split; rows identical.
    @ViewBuilder
    private func mealEntriesList(_ meal: Meal, entries mealEntries: [FoodEntry], previousEntries: [FoodEntry], isExpanded: Bool, isTipAnchorMeal: Bool) -> some View {
        // Patch 415: expanded-but-empty with a repeat pill
        // shows the pill alone — no empty block under it.
        if isExpanded, !(mealEntries.isEmpty && !previousEntries.isEmpty) {
            // D25: expanded items padding 2 top, uniform
            // `gap` bottom, row gap `gapRow` (Patch 370);
            // the extra "N cal total" line is removed.
            VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                // Patch 278: same-surface sweep — expanded
                // empty meal drops its "Nothing logged yet."
                // line too; the empty section is obvious and
                // stays a drop target (Patch 267).
                // Patch 553: the real food rows, hold
                // and drag in place inside the meal —
                // never across meals, no mode, no Done.
                HoldDragReorderList(
                    items: mealEntries,
                    isEnabled: !selectionMode,
                    accessibilityName: { $0.foodName },
                    onDraggingChanged: { dragging in
                        reorderDragging = dragging
                        if dragging {
                            entryReorderTip.invalidate(reason: .actionPerformed)
                        }
                    },
                    onCommit: { _, _, ordered in commitFoodReorder(ordered) },
                    onLongHoldSelect: { entry in
                        entryReorderTip.invalidate(reason: .actionPerformed)
                        beginSelection(checked: entry)
                    }
                ) { entry, _, _ in
                    if selectionMode {
                        FoodRow(
                            entry: entry,
                            isSelecting: true,
                            isSelected: selectedEntryIDs.contains(entry.persistentModelID),
                            onToggleSelect: { toggleSelection(entry) }
                        ) {} onCopy: {} onDelete: {}
                        // Patch 579: scroll target so
                        // entering selection can bring the
                        // held row clear of the bars.
                        .id(entry.persistentModelID)
                    } else {
                        FoodRow(entry: entry) {
                            path.append(.editEntry(entry.persistentModelID))
                        } onCopy: {
                            foodSwipeTip.invalidate(reason: .actionPerformed)
                            entryToCopy = entry
                        } onDelete: {
                            deleteFoodEntry(entry)
                        }
                        .platonTipAnchor(
                            foodSwipeTip,
                            isActive: isTipAnchorMeal
                                && entry.persistentModelID == mealEntries.first?.persistentModelID,
                            arrowEdge: .top
                        ) {
                            foodSwipeTip.invalidate(reason: .actionPerformed)
                        }
                        .platonTipAnchor(
                            entryReorderTip,
                            isActive: isTipAnchorMeal
                                && mealEntries.count > 1
                                && entry.persistentModelID == mealEntries.last?.persistentModelID,
                            arrowEdge: .bottom
                        ) {
                            entryReorderTip.invalidate(reason: .actionPerformed)
                        }
                        .accessibilityActions {
                            ForEach(Meal.allCases.filter { $0 != meal }, id: \.self) { other in
                                Button("Move to \(other.label)") {
                                    _ = moveDraggedEntry(
                                        key: Self.dragKey(for: entry),
                                        to: other, beforeKey: nil, after: false)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, PlatonLayout.space2)
            .padding(.bottom, PlatonLayout.gap)
            .transition(.identity)
        }
    }

    /// Patch 415: the day before the viewed day, start of day.
    private var previousDay: Date {
        let start = Calendar.current.startOfDay(for: selectedDate)
        return Calendar.current.date(byAdding: .day, value: -1, to: start) ?? start
    }

    /// Patch 415: plain name for the previous day in the
    /// repeat pill — "yesterday's" in the normal case, the
    /// weekday when browsing another day.
    private var previousDayLabel: String {
        let today = Calendar.current.startOfDay(for: Date())
        if previousDay == today { return "today's" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today),
           previousDay == yesterday {
            return "yesterday's"
        }
        return previousDay.formatted(.dateTime.weekday(.wide)) + "'s"
    }

    /// Patch 415: the one-tap repeat pill under an empty
    /// meal's header. One tap logs the whole previous meal
    /// at the same portions; the meal lands expanded (Patch
    /// 323 via `copyMealsFromDate`) so what arrived is
    /// visible and swipe-deletable like any logged food.
    private func repeatMealRow(_ meal: Meal, previousEntries: [FoodEntry], dayLabel: String) -> some View {
        let calories = previousEntries.reduce(0) { $0 + $1.calories }
        let itemWord = previousEntries.count == 1 ? "item" : "items"
        return Button {
            withAnimation(PlatonMotion.spring) { repeatMeal(meal) }
        } label: {
            HStack(spacing: PlatonLayout.gapRow) {
                Image(systemName: "arrow.counterclockwise")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.volt)
                Text("Repeat \(dayLabel) \(meal.label)")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer()
                Text("\(previousEntries.count) \(itemWord) · \(calories.macroWholeNumber) Cal")
                    .platonFont(PlatonType.sub)
                    .foregroundStyle(PlatonColor.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, PlatonLayout.pillPadH)
            .frame(minHeight: 44)
            .background(
                PlatonColor.voltSoft,
                in: RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .padding(.top, PlatonLayout.space2)
        .padding(.bottom, PlatonLayout.gap)
        .accessibilityLabel(
            "Repeat \(dayLabel) \(meal.label), \(previousEntries.count) \(itemWord), \(calories.macroWholeNumber) Cal"
        )
    }

    /// Patch 415: log the previous day's meal into the viewed
    /// day, same portions, through the existing checked-save
    /// copy path — a failed save says so instead of silently
    /// logging nothing. Guarded against a fast double tap.
    private func repeatMeal(_ meal: Meal) {
        let key = "\(Calendar.current.startOfDay(for: selectedDate).timeIntervalSince1970)-\(meal.rawValue)"
        if let last = lastRepeatAt[key], Date().timeIntervalSince(last) < 1 {
            return
        }
        lastRepeatAt[key] = Date()
        if copyMealsFromDate(source: previousDay, meals: [meal], to: selectedDate) {
            PlatonHaptics.success()
        } else {
            showSaveFailedAlert = true
        }
    }

    // MARK: - Patch 540 multi-select

    /// Enter selection (Patch 582): expand nothing.
    /// The held row's meal is already open — that is
    /// how the row was reachable — and every other
    /// meal keeps the state the user left it in.
    /// Expanding all meals (540) buried the held row
    /// under sections the user never opened; a meal
    /// can still be opened by its header mid-select.
    private func beginSelection(checked entry: FoodEntry) {
        guard !selectionMode else { return }
        selectedEntryIDs = [entry.persistentModelID]
        selectionHoldGuard = entry.persistentModelID
        withAnimation(PlatonMotion.spring) { selectionMode = true }
        scrollHeldRowClear(entry.persistentModelID)
    }

    /// Patch 579/589: if the held row was trapped
    /// under the selection/tab bar stack, scroll it
    /// into the clear once the bar + bottom inset have
    /// landed. A nil anchor scrolls the minimum
    /// amount against the inset viewport, so a row
    /// already clear of the bar does not move at all,
    /// and a covered row lands fully above the bar —
    /// Michael's Dec 27 11:41 PM screenshot. Delayed
    /// past the hold finger's release so the page
    /// never slides under a still-down finger.
    private func scrollHeldRowClear(_ id: PersistentIdentifier) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard selectionMode, let rootScrollProxy else { return }
            withAnimation(PlatonMotion.spring) {
                rootScrollProxy.scrollTo(id)
            }
        }
    }

    private func endSelection() {
        selectedEntryIDs = []
        selectionHoldGuard = nil
        bulkMealAction = nil
        if selectionMode {
            withAnimation(PlatonMotion.spring) { selectionMode = false }
        }
    }

    private func toggleSelection(_ entry: FoodEntry) {
        // Patch 576/579: the finger that long-held
        // into select is still down when checks
        // render; its release must not uncheck the
        // held row, however slow the release. One
        // swallowed toggle, then the guard is spent.
        if platonHoldGuardConsumes(
            &selectionHoldGuard, toggling: entry.persistentModelID) {
            return
        }
        selectedEntryIDs = platonToggledSelection(
            selectedEntryIDs, toggling: entry.persistentModelID)
        PlatonHaptics.selection()
    }

    /// The picked entries in display order (meal order, then
    /// each meal's row order) on one day.
    private func selectedEntries(ids: Set<PersistentIdentifier>, on day: Date) -> [FoodEntry] {
        Meal.allCases.flatMap { meal in
            entries(for: meal, on: day).filter { ids.contains($0.persistentModelID) }
        }
    }

    private var pickedEntries: [FoodEntry] {
        selectedEntries(ids: selectedEntryIDs, on: selectedDate)
    }

    /// Meals the bulk dialog offers: every meal, except a
    /// meal every picked food already sits in (moving there
    /// is a no-op; copying there duplicates in place — the
    /// single-copy rule, stated for the bulk case).
    private var bulkTargetMeals: [Meal] {
        let picked = pickedEntries
        guard let firstMeal = picked.first?.meal,
              picked.allSatisfy({ $0.meal == firstMeal }) else {
            return Meal.allCases
        }
        return Meal.allCases.filter { $0 != firstMeal }
    }

    /// One exact copy of a logged food into `meal` (every
    /// field, foodKey and micros included — the copy rule
    /// `copyEntryToMeal` always used, stated once).
    private func foodEntryCopy(of entry: FoodEntry, meal: Meal) -> FoodEntry {
        FoodEntry(
            date: entry.date, meal: meal, foodName: entry.foodName, brand: entry.brand,
            calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
            fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
            servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
            servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom,
            foodKey: entry.foodKey,
            cholesterol: entry.cholesterol, vitaminC: entry.vitaminC,
            vitaminD: entry.vitaminD, vitaminB12: entry.vitaminB12,
            calcium: entry.calcium, iron: entry.iron,
            magnesium: entry.magnesium, potassium: entry.potassium,
            zinc: entry.zinc
        )
    }

    /// Bulk Move/Copy: picked foods land at the end of the
    /// target meal in display order (sortOrder continues
    /// after its current rows). One checked save for the
    /// whole batch; failure rolls everything back and says
    /// so, selection intact for a retry.
    private func performBulkMealAction(_ action: BulkMealAction, to meal: Meal) {
        let picked = pickedEntries
        guard !picked.isEmpty else { bulkMealAction = nil; return }
        var nextOrder = (entries(for: meal).map(\.sortOrder).max() ?? 0)
        withAnimation(PlatonMotion.spring) {
            for entry in picked {
                nextOrder += 1
                switch action {
                case .move:
                    entry.meal = meal
                    entry.sortOrder = nextOrder
                case .copy:
                    let copy = foodEntryCopy(of: entry, meal: meal)
                    copy.sortOrder = nextOrder
                    modelContext.insert(copy)
                }
            }
        }
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        bulkMealAction = nil
        expandMeal(meal, on: selectedDate)
        endSelection()
    }

    /// Bulk Delete: immediate, one checked save, and the
    /// Patch 533 undo pill restores the whole batch exactly
    /// (same fields, meals and sortOrders).
    private func deleteSelectedEntries() {
        let picked = pickedEntries
        guard !picked.isEmpty else { return }
        let context = modelContext
        let snapshots = picked.map { entry in
            (copy: foodEntryCopy(of: entry, meal: entry.meal),
             sortOrder: entry.sortOrder)
        }
        var saveFailed = false
        withAnimation(PlatonMotion.spring) {
            for entry in picked { modelContext.delete(entry) }
            saveFailed = !modelContext.platonSave()
        }
        guard !saveFailed else {
            showSaveFailedAlert = true
            return
        }
        let count = picked.count
        endSelection()
        PlatonUndoCenter.shared.show(
            message: count == 1 ? "Deleted 1 food" : "Deleted \(count) foods"
        ) {
            for snapshot in snapshots {
                snapshot.copy.sortOrder = snapshot.sortOrder
                context.insert(snapshot.copy)
            }
            return context.platonSaveChecked()
        }
    }

    private func saveSelectionAsMeal() {
        guard !selectedEntryIDs.isEmpty else { return }
        path.append(.createSavedMealFromSelection(
            selectedDate, Array(selectedEntryIDs)))
    }

    /// "{Mon D} {Meal}" when the pick came from one meal
    /// (the existing prefill rule), else "{Mon D} Meal".
    private func selectionMealNamePrefill(entries picked: [FoodEntry], on day: Date) -> String {
        if let firstMeal = picked.first?.meal,
           picked.allSatisfy({ $0.meal == firstMeal }) {
            return savedMealNamePrefill(for: firstMeal, on: day)
        }
        return "\(day.formatted(.dateTime.month(.abbreviated).day())) Meal"
    }

    /// Meals a copied entry may go to: every meal except the one
    /// the entry already belongs to (copying into the same meal
    /// would just duplicate it in place).
    private var copyTargetMeals: [Meal] {
        Meal.allCases.filter { $0 != entryToCopy?.meal }
    }

    private func copyEntryToMeal(_ meal: Meal) {
        guard let entry = entryToCopy else { return }
        // The copy preserves the source entry's foodKey (nil stays
        // nil — never fabricated) and its micronutrients, so the
        // copy keeps the same favorite link and the same micros.
        // Patch 540: one shared builder with bulk copy/delete.
        let copy = foodEntryCopy(of: entry, meal: meal)
        // Patch 545: copy appends at the target meal's end
        // (was sortOrder 0, sorting by source date).
        copy.sortOrder = (entries(for: meal, on: entry.date).map(\.sortOrder).max() ?? 0) + 1
        modelContext.insert(copy)
        // Patch 150 (F102): a failed save keeps the Copy dialog
        // open (entryToCopy stays set) instead of dismissing as
        // if the copy logged. Patch 206 (F153): the pending
        // copy rolls back, so retrying cannot duplicate it.
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        // Patch 323: show the copy where it landed.
        expandMeal(meal, on: entry.date)
        entryToCopy = nil
    }

    /// Copies the selected meals from the `source` day into the
    /// same meals on the `destination` day (D15 calendar model),
    /// preserving every field as in `copyEntryToMeal`. Returns
    /// whether the save succeeded (Patch 150, F102): the Copy
    /// Meals page dismisses only on success.
    private func copyMealsFromDate(source: Date, meals: Set<Meal>, to destination: Date) -> Bool {
        // Patch 261: day-interval range compare, not isSameDay
        // (a Calendar call) per history entry.
        let sourceInterval = Calendar.current.dateInterval(of: .day, for: source)
        let sourceStart = sourceInterval?.start ?? Calendar.current.startOfDay(for: source)
        let sourceEnd = sourceInterval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: sourceStart)
            ?? sourceStart
        // Patch 443: copy in the source meal's displayed order
        // and carry sequential sortOrder (after any existing
        // destination order), so a manually reordered meal does
        // not come back shuffled; zero copied is a failure, not
        // a success haptic over nothing.
        let sourceEntries = Self.ordered(allEntries.filter {
            $0.date >= sourceStart && $0.date < sourceEnd && meals.contains($0.meal)
        })
        guard !sourceEntries.isEmpty else { return false }
        var nextOrder: [Meal: Double] = [:]
        for entry in sourceEntries {
            if nextOrder[entry.meal] == nil {
                let destInterval = Calendar.current.dateInterval(of: .day, for: destination)
                let destStart = destInterval?.start ?? Calendar.current.startOfDay(for: destination)
                let destEnd = destInterval?.end
                    ?? Calendar.current.date(byAdding: .day, value: 1, to: destStart)
                    ?? destStart
                nextOrder[entry.meal] = (allEntries
                    .filter { $0.meal == entry.meal && $0.date >= destStart && $0.date < destEnd }
                    .map(\.sortOrder).max() ?? 0)
            }
            nextOrder[entry.meal, default: 0] += 1
            let copy = FoodEntry(
                date: destination, meal: entry.meal, foodName: entry.foodName, brand: entry.brand,
                calories: entry.calories, protein: entry.protein, carbs: entry.carbs,
                fat: entry.fat, fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
                servingWeightGrams: entry.servingWeightGrams, isCustom: entry.isCustom,
                foodKey: entry.foodKey,
                cholesterol: entry.cholesterol, vitaminC: entry.vitaminC,
                vitaminD: entry.vitaminD, vitaminB12: entry.vitaminB12,
                calcium: entry.calcium, iron: entry.iron,
                magnesium: entry.magnesium, potassium: entry.potassium,
                zinc: entry.zinc
            )
            copy.sortOrder = nextOrder[entry.meal, default: 1]
            modelContext.insert(copy)
        }
        // Patch 150 (F102): the result reaches the Copy Meals
        // page, which dismisses only when it is true.
        let saved = modelContext.platonSaveChecked()
        if saved {
            // Patch 323: copied meals land expanded.
            for meal in meals { expandMeal(meal, on: destination) }
        }
        return saved
    }

    /// Patch 149 definition (F99) — stated once, honored by
    /// `snapshotItems`, `scaledSavedMealItem`, and
    /// `appendPicked`: `SavedMealItem.servingWeightGrams` is
    /// the grams in `servingAmount` of `servingUnit` — the
    /// weight of the snapshot's own portion, not the weight
    /// of the catalog's listed serving. (`FoodEntry`'s
    /// `servingWeightGrams` is the other quantity — grams in
    /// the original listed serving — so the two are never
    /// copied verbatim into each other; see
    /// `portionWeightGrams(for:catalog:matched:)`.)
    /// The saved-meal snapshot item a logged entry was
    /// relogged from, if any (Patch 149, F100): the snapshot
    /// carried per-unit weights the entry itself does not
    /// store, and the catalog lookup cannot recover them
    /// when the foodKey resolves to no bundled record
    /// ("Custom food:<name>" keys, purged keys, live-lookup
    /// keys). Matched on the stored foodKey plus the food
    /// name — never on the name alone, and never when the
    /// entry stored no foodKey — preferring the item at the
    /// entry's own portion, which is the snapshot generation
    /// the entry was copied from. No weight is ever invented:
    /// no match means nil, and the caller falls back to the
    /// catalog (or to nothing) exactly as before.
    private func savedMealItemMatching(_ entry: FoodEntry) -> SavedMealItem? {
        guard let foodKey = entry.foodKey, !foodKey.isEmpty else { return nil }
        var firstMatch: SavedMealItem?
        for meal in savedMeals {
            for item in meal.snapshotEntries where item.foodKey.map({ foodKeysAreEquivalent($0, foodKey) }) == true && item.name == entry.foodName {
                if firstMatch == nil { firstMatch = item }
                if item.servingAmount == entry.servingAmount && item.servingUnit == entry.servingUnit {
                    return item
                }
            }
        }
        return firstMatch
    }

    /// Grams in a logged entry's own portion, under the Patch
    /// 149 definition above, from stored data only — never
    /// guessed, never defaulted. When the catalog record
    /// resolves, the portion weight is derived from its
    /// listed serving (scale of the logged portion × grams
    /// in one listed serving); the entry's stored weight is
    /// NOT used as the listed-serving weight, because a
    /// relogged entry's stored weight is already portion
    /// grams and feeding it in as the listed weight would
    /// inflate/deflate the result by the portion/catalog
    /// ratio. When the catalog does not resolve but the
    /// entry matches a saved-meal snapshot at the same
    /// portion, the snapshot's per-unit bridge gives the
    /// portion weight (correct for snapshots written under
    /// either the old or the new definition). Otherwise the
    /// entry's stored weight is carried verbatim, as before
    /// — the honest legacy fallback when no derivation is
    /// available.
    private func portionWeightGrams(for entry: FoodEntry, catalog: FoodItem?, matched: SavedMealItem?) -> Double? {
        if let catalog,
           // Patch 197: the effective map, so an entry logged in
           // a custom unit ("slice") re-weighs exactly instead
           // of falling back to the stored portion weight.
           // Patch 206 (F182): derivation no longer requires a
           // non-nil map — a food with a serving weight but no
           // unit map still derives portion grams through the
           // mass/serving branches, where before it fell back
           // to the entry's listed-serving grams verbatim.
           let scale = scaleForAmount(
               amount: entry.servingAmount,
               selectedUnit: entry.servingUnit,
               serving: catalog.serving, servingUnit: catalog.servingUnit,
               servingWeightGrams: catalog.servingWeightGrams,
               gramsPerUnit: gramsPerMassUnit(entry.servingUnit),
               unitWeightsGrams: effectiveUnitWeights(base: catalog.unitWeightsGrams, foodKey: catalog.foodKey)
           ),
           let listedGrams = gramsPerListedServing(
               serving: catalog.serving, servingUnit: catalog.servingUnit,
               servingWeightGrams: catalog.servingWeightGrams,
               unitWeightsGrams: effectiveUnitWeights(base: catalog.unitWeightsGrams, foodKey: catalog.foodKey)
           ) {
            let grams = scale * listedGrams
            if grams > 0, grams.isFinite { return grams }
        }
        if let matched, matched.servingAmount == entry.servingAmount, matched.servingUnit == entry.servingUnit,
           let bridge = matched.weightPerServingUnit, bridge > 0, bridge.isFinite {
            let grams = matched.servingAmount * bridge
            if grams > 0, grams.isFinite { return grams }
        }
        return entry.servingWeightGrams
    }

    /// Snapshots one meal's logged entries as saved-meal
    /// items, including brand, foodKey, micros and serving
    /// weight — the same snapshot the old save path took.
    /// Patch 295: one day's entries by range compare.
    private func dayEntries(on day: Date) -> [FoodEntry] {
        let interval = Calendar.current.dateInterval(of: .day, for: day)
        let dayStart = interval?.start ?? Calendar.current.startOfDay(for: day)
        let dayEnd = interval?.end
            ?? Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart
        return Self.ordered(allEntries.filter { $0.date >= dayStart && $0.date < dayEnd })
    }

    private func snapshotItems(for meal: Meal, on day: Date) -> [SavedMealItem] {
        snapshotItems(entries: entries(for: meal, on: day))
    }

    /// Patch 540: the same snapshot over an explicit entry
    /// list (a multi-select pick spanning meals).
    private func snapshotItems(entries picked: [FoodEntry]) -> [SavedMealItem] {
        picked.map { entry in
            // Recover the catalog record the foodKey points at
            // (Patch 93.1, G1): entries store no weights, so a
            // snapshot without this would lose conversion. The
            // same record resolves the per-unit weight (Patch
            // 93.4): grams in one unit of the LOGGED unit, from
            // the listed serving — the bridge the editor's
            // rescale uses instead of a wrong divisor. The
            // listed-serving weight passed in is the catalog's
            // own (Patch 149): the entry's stored weight must
            // never stand in for it, since a relogged entry's
            // stored weight is portion grams under the Patch
            // 149 definition. Per-unit weights fall back to the
            // matched saved-meal snapshot (Patch 149, F100)
            // when the catalog carries none.
            let catalog = entry.foodKey.flatMap { FoodDatabase.lookupByFoodKey($0) }
            let matched = savedMealItemMatching(entry)
            // Patch 206 (F182): the snapshot stores the
            // EFFECTIVE map (catalog/matched merged with the
            // user's stored custom units) and the bridge is
            // computed from it — before, both used the raw
            // catalog map, so a slice-logged entry snapshotted
            // with no slice weight and converted only while
            // UserDefaults survived under the exact key.
            let effectiveWeights = effectiveUnitWeights(
                base: catalog?.unitWeightsGrams ?? matched?.unitWeightsGrams,
                foodKey: entry.foodKey ?? catalog?.foodKey
            )
            return SavedMealItem(
                name: entry.foodName, calories: entry.calories, protein: entry.protein,
                carbs: entry.carbs, fat: entry.fat,
                servingAmount: entry.servingAmount, servingUnit: entry.servingUnit,
                fiber: entry.fiber, sugar: entry.sugar, sodium: entry.sodium,
                brand: entry.brand, foodKey: entry.foodKey,
                servingWeightGrams: portionWeightGrams(for: entry, catalog: catalog, matched: matched),
                weightPerServingUnit: catalog.flatMap {
                    gramsInOneUnit(
                        unit: entry.servingUnit,
                        serving: $0.serving, servingUnit: $0.servingUnit,
                        servingWeightGrams: $0.servingWeightGrams,
                        unitWeightsGrams: effectiveWeights
                    )
                } ?? matched?.weightPerServingUnit ?? gramsPerMassUnit(entry.servingUnit),
                unitWeightsGrams: effectiveWeights,
                cholesterol: entry.cholesterol, vitaminC: entry.vitaminC,
                vitaminD: entry.vitaminD, vitaminB12: entry.vitaminB12,
                calcium: entry.calcium, iron: entry.iron,
                magnesium: entry.magnesium, potassium: entry.potassium,
                zinc: entry.zinc
            )
        }
    }

    /// Inserts a saved meal from an (already edited) snapshot.
    /// Duplicate names are rejected (SN-3c): the editor shows
    /// the rejection inline; this guard keeps a duplicate from
    /// ever being inserted if the check is bypassed. Returns
    /// whether a meal was inserted and saved (Patch 150, F102):
    /// a rejection or a failed save is not a success, and the
    /// editor stays open.
    private func insertSavedMeal(name: String, items: [SavedMealItem]) -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !items.isEmpty else { return false }
        guard !isDuplicateSavedMealName(trimmedName, existingNames: savedMeals.map(\.name)) else { return false }
        modelContext.insert(SavedMeal(name: trimmedName, snapshotEntries: items))
        // Patch 206 (F153): a failed save rolls the insert back,
        // so retrying cannot duplicate the meal.
        return modelContext.platonSaveChecked()
    }

    /// Patch 533: deletes one logged food immediately (Patch
    /// 91.8, no confirmation) and offers Undo on the shared
    /// pill for five seconds. The snapshot is every stored
    /// field, captured BEFORE the delete; Undo re-inserts
    /// those exact values — same date, meal, portion, macros,
    /// micros, foodKey and sortOrder, so the row returns to
    /// the same slot in the meal and the day totals, hero and
    /// Dashboard checklist (all @Query-derived) recompute on
    /// both delete and undo. The restored row is a new
    /// SwiftData record (new persistent id; the model has no
    /// app-level UUID to preserve) — nothing references a
    /// food entry by id across a delete, and the favorite
    /// link rides `foodKey`, which is preserved. Patch 520:
    /// rows glide on the shared spring both ways. A failed
    /// delete save rolls back (Patch 206, F153), the row
    /// glides back, the plain alert shows, and NO pill is
    /// offered — there is nothing to undo.
    private func deleteFoodEntry(_ entry: FoodEntry) {
        // Patch 536: the swipe was used — retire its tip.
        foodSwipeTip.invalidate(reason: .actionPerformed)
        let context = modelContext
        let name = entry.foodName
        let date = entry.date
        let meal = entry.meal
        let brand = entry.brand
        let calories = entry.calories
        let protein = entry.protein
        let carbs = entry.carbs
        let fat = entry.fat
        let fiber = entry.fiber
        let sugar = entry.sugar
        let sodium = entry.sodium
        let servingAmount = entry.servingAmount
        let servingUnit = entry.servingUnit
        let servingWeightGrams = entry.servingWeightGrams
        let isCustom = entry.isCustom
        let foodKey = entry.foodKey
        let cholesterol = entry.cholesterol
        let vitaminC = entry.vitaminC
        let vitaminD = entry.vitaminD
        let vitaminB12 = entry.vitaminB12
        let calcium = entry.calcium
        let iron = entry.iron
        let magnesium = entry.magnesium
        let potassium = entry.potassium
        let zinc = entry.zinc
        let sortOrder = entry.sortOrder
        var saveFailed = false
        withAnimation(PlatonMotion.spring) {
            modelContext.delete(entry)
            saveFailed = !modelContext.platonSave()
        }
        if saveFailed {
            showSaveFailedAlert = true
            return
        }
        PlatonUndoCenter.shared.show(message: "Deleted \(name)") {
            let restored = FoodEntry(
                date: date, meal: meal, foodName: name, brand: brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: fiber, sugar: sugar, sodium: sodium,
                servingAmount: servingAmount, servingUnit: servingUnit,
                servingWeightGrams: servingWeightGrams, isCustom: isCustom,
                foodKey: foodKey,
                cholesterol: cholesterol, vitaminC: vitaminC,
                vitaminD: vitaminD, vitaminB12: vitaminB12,
                calcium: calcium, iron: iron,
                magnesium: magnesium, potassium: potassium,
                zinc: zinc
            )
            restored.sortOrder = sortOrder
            context.insert(restored)
            return context.platonSaveChecked()
        }
    }

    /// Deletes a saved meal template. Entries already logged from it
    /// are separate FoodEntry rows and are kept. Patch 533:
    /// immediate, no confirmation dialog (the manage page's
    /// dialog is gone); Undo re-inserts the exact name,
    /// createdAt (so the newest-first list order is
    /// unchanged) and snapshot bytes. A failed save rolls
    /// back (Patch 206, F153), restoring the card, and no
    /// pill is offered.
    private func deleteSavedMeal(_ meal: SavedMeal) {
        let context = modelContext
        let name = meal.name
        let createdAt = meal.createdAt
        let snapshotData = meal.snapshotData
        var saved = false
        // Patch 520: remaining saved-meal cards glide up on
        // the shared spring (stable identity, plain VStack).
        withAnimation(PlatonMotion.spring) {
            modelContext.delete(meal)
            saved = modelContext.platonSaveChecked()
        }
        guard saved else { return }
        PlatonUndoCenter.shared.show(message: "Deleted \(name)") {
            let restored = SavedMeal(name: name, snapshotEntries: [], createdAt: createdAt)
            // Exact stored bytes, not a decode/re-encode round
            // trip; the decode cache validates by data, so the
            // empty prime from init can never serve stale items.
            restored.snapshotData = snapshotData
            context.insert(restored)
            return context.platonSaveChecked()
        }
    }

    /// Renames a saved meal. A trimmed-empty name is rejected by the
    /// rename sheet and never reaches this function, as is a name
    /// already used by another saved meal (SN-3c). Returns whether
    /// the rename was saved (Patch 150, F102): a rejection or a
    /// failed save is not a success, and the caller does not pop.
    private func renameSavedMeal(_ meal: SavedMeal, to name: String) -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }
        let otherNames = savedMeals.filter { $0.persistentModelID != meal.persistentModelID }.map(\.name)
        guard !isDuplicateSavedMealName(trimmedName, existingNames: otherNames) else { return false }
        meal.name = trimmedName
        // Patch 206 (F153): a failed save rolls the rename back.
        return modelContext.platonSaveChecked()
    }

    /// Logs a recipe to a meal (Patch 265; one recipe row
    /// since Patch 350 — see `platonLogRecipe`).
    private func logRecipe(_ recipe: Recipe, to meal: Meal, servings: Double, on date: Date) -> Bool {
        platonLogRecipe(recipe, to: meal, servings: servings, on: date, context: modelContext)
    }
}

/// Patch 345: shared by the Nutrition Recipes page and the
/// Add Food Recipes tab — one log path, one scaling rule.
/// Patch 350: logging a recipe adds ONE row named for the
/// recipe (the reference flow), not one row per ingredient.
/// The row carries the scaled totals — macros plus every
/// listed fiber/sugar/sodium/micronutrient summed over the
/// ingredients that list it (nil stays nil, "not listed",
/// never zero) — at the picked number of servings, so the
/// meal list reads "Banana Bread · 1 serving" and editing
/// the row rescales the totals like any other food. Zinc
/// goes through `listedZinc`, so the shifted-file gram
/// weights stored as zinc never reach the day.
func platonLogRecipe(_ recipe: Recipe, to meal: Meal, servings: Double, on date: Date, context modelContext: ModelContext) -> Bool {
    // Patch 351: missing micros retrieved from the bundled
    // database, so the logged row carries them even for
    // recipes stored before import-time enrichment.
    let items = recipe.ingredientItems.fillingMissingNutrientsFromDatabase()
    guard servings > 0, servings.isFinite, recipe.servings >= 1, !items.isEmpty else { return false }
    let scale = servings / Double(recipe.servings)
    guard scale.isFinite, scale > 0 else { return false }
    // Validate before inserting anything: a non-finite stored
    // value must fail the whole log plainly, not half-log.
    for item in items {
        let scaled = [item.calories, item.protein, item.carbs, item.fat, item.servingAmount]
            .map { $0 * scale }
        guard scaled.allSatisfy({ $0.isFinite }) else { return false }
    }
    func total(_ keyPath: KeyPath<SavedMealItem, Double>) -> Double {
        items.reduce(0) { $0 + $1[keyPath: keyPath] } * scale
    }
    func listedTotal(_ keyPath: KeyPath<SavedMealItem, Double?>) -> Double? {
        let listed = items.compactMap { $0[keyPath: keyPath] }
        guard !listed.isEmpty else { return nil }
        return listed.reduce(0, +) * scale
    }
    let listedZinc = items.compactMap(\.listedZinc)
    modelContext.insert(FoodEntry(
        date: date, meal: meal, foodName: recipe.name, brand: nil,
        calories: total(\.calories), protein: total(\.protein),
        carbs: total(\.carbs), fat: total(\.fat),
        fiber: listedTotal(\.fiber),
        sugar: listedTotal(\.sugar),
        sodium: listedTotal(\.sodium),
        servingAmount: servings, servingUnit: "serving",
        servingWeightGrams: recipe.totalWeightGrams.map { $0 * scale },
        foodKey: nil,
        cholesterol: listedTotal(\.cholesterol),
        vitaminC: listedTotal(\.vitaminC),
        vitaminD: listedTotal(\.vitaminD),
        vitaminB12: listedTotal(\.vitaminB12),
        calcium: listedTotal(\.calcium),
        iron: listedTotal(\.iron),
        magnesium: listedTotal(\.magnesium),
        potassium: listedTotal(\.potassium),
        zinc: listedZinc.isEmpty ? nil : listedZinc.reduce(0, +) * scale
    ))
    // Patch 295: plain save — the Log recipe page shows
    // its own failure dialog; the checked variant would
    // stack the global alert on top of it.
    return modelContext.platonSave()
}

/// The `.cm-banner` icon (static HTML, L4249): the 17×17 SVG
/// `M6 6l12 12M18 12v6h-6`, drawn at its 24-unit viewBox scale
/// and stroked by the call site (2.2pt, round caps/joins).
private struct CmBannerIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * s, y: rect.minY + y * s)
        }
        var path = Path()
        path.move(to: p(6, 6))
        path.addLine(to: p(18, 18))
        path.move(to: p(18, 12))
        path.addLine(to: p(18, 18))
        path.addLine(to: p(12, 18))
        return path
    }
}

/// Copy Meals (pushed, D15 rebuild): calendar-based copy.
/// Destination is the currently selected Nutrition day; the
/// source defaults to the day before it. Copying appends each
/// selected source meal's entries into the SAME meal on the
/// destination day. Same-day and empty-day notes and Copy
/// gating follow the quoted reference rules; nothing beyond
/// them is invented. Rebuilt per the `.cm-*` rules (L2742–2796)
/// and the `renderCopyMeals` / `renderCopyCalendar` JS
/// (L33960–34100) — Patch 67 / V-14.
/// Copy Meals day-cell pressed state (Patch 120, N-32): the
/// reference `.cm-day:active` rule fills surface-2 while pressed.
/// The fill paints behind the label, so on the selected day the
/// gradient covers it and on unselected days it reads as the
/// press feedback.
private struct CmDayButtonStyle: ButtonStyle {
    // Patch 565: disabled dims, no press fill.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed && isEnabled ? PlatonColor.surfaceSecondary : Color.clear)
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

private struct CopyMealsPage: View {
    var destinationDate: Date
    var allEntries: [FoodEntry]
    /// Patch 516: entries grouped by day ONCE. Every
    /// calendar cell, the source-day note, Copy gating
    /// and each meal row used to rescan the full food
    /// history (~42 scans per render); they now read
    /// this grouping. Grouping preserves each day's
    /// entry order, so the rows are identical.
    private let entriesByDay: [Date: [FoodEntry]]
    var onCopy: (_ sourceDate: Date, _ meals: Set<Meal>) -> Bool
    @Environment(\.dismiss) private var dismiss

    @State private var sourceDate: Date
    @State private var viewedMonth: Date
    @State private var selectedMeals: Set<Meal> = []
    /// Per-meal expand state (`cmExpanded` in JS): any number of
    /// meals may be expanded at once — not one global selection.
    @State private var expandedMeals: Set<Meal> = []

    init(destinationDate: Date, allEntries: [FoodEntry], onCopy: @escaping (_ sourceDate: Date, _ meals: Set<Meal>) -> Bool) {
        self.destinationDate = destinationDate
        self.allEntries = allEntries
        self.entriesByDay = Dictionary(grouping: allEntries) { $0.date.dayStart }
        self.onCopy = onCopy
        _sourceDate = State(initialValue: Calendar.current.date(byAdding: .day, value: -1, to: destinationDate) ?? destinationDate)
        _viewedMonth = State(initialValue: Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: destinationDate)) ?? destinationDate)
    }

    /// Sunday-first calendar: lead blanks = `first.getDay()`.
    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 1
        return cal
    }

    private func entries(on day: Date) -> [FoodEntry] {
        entriesByDay[day.dayStart] ?? []
    }

    private func entries(for meal: Meal, on day: Date) -> [FoodEntry] {
        entries(on: day).filter { $0.meal == meal }
    }

    private var isSameDay: Bool { sourceDate.isSameDay(as: destinationDate) }
    private var sourceHasEntries: Bool { !entries(on: sourceDate).isEmpty }
    private var canCopy: Bool {
        !isSameDay && selectedMeals.contains { !entries(for: $0, on: sourceDate).isEmpty }
    }

    /// `shortDate` (L6381): "Mon, Nov 30" — short weekday +
    /// short month + day.
    private func shortDate(_ day: Date) -> String {
        day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func monthDay(_ day: Date) -> String {
        day.formatted(.dateTime.month(.abbreviated).day())
    }

    /// `dayLabelFor` (L33879): "Today, Nov 30" / "Yesterday,
    /// Nov 29" / "Mon, Nov 30" — the banner date.
    private func dayLabel(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today, \(monthDay(day))" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday, \(monthDay(day))" }
        return shortDate(day)
    }

    /// `dayShortFor` (L33884): "Today" / "Yesterday" /
    /// "Mon, Nov 30" — the section-title date.
    private func dayShortLabel(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return shortDate(day)
    }

    /// Calendar cells for the viewed month: LEAD blanks for the
    /// Sunday-first offset, then the month's days ONLY. The JS
    /// appends no trailing blanks (L33977–33984) — the old
    /// trailing-blank padding is removed.
    private var dayCells: [Date?] {
        let comps = calendar.dateComponents([.year, .month], from: viewedMonth)
        guard let first = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: viewedMonth) else { return [] }
        var cells: [Date?] = Array(repeating: nil, count: calendar.component(.weekday, from: first) - 1)
        for day in range {
            cells.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        return cells
    }

    /// `.cm-grid` gap 4 (L2757).
    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: PlatonLayout.space4), count: 7)
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Cancel toolbar item (UM-22): pushed page, back
        // chevron discards without copying.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // `.cm-banner` (L2742–2746): 16/600 link, link-soft
            // fill, 13/15 padding, gap 9, 17px icon. Patch 370:
            // no top padding of its own (first child — the pushed
            // page's top padding stands in for the sheet-top row
            // above it); the root stack's uniform `gap` separates
            // everything below.
            HStack(spacing: PlatonLayout.space9) {
                CmBannerIconShape()
                    .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 17, height: 17)
                Text("Copying to \(dayLabel(destinationDate))")
                    .platonFont(PlatonType.body, weight: .semibold)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.space11)
            .background(PlatonColor.linkSoft)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            // `.cm-monthnav` (L2747): Patch 370 — separated by
            // the root stack's uniform `gap` only. Month label
            // `.cm-mlabel`
            // (L2748): 18/700, −0.015em = −0.27pt at 18pt, full
            // month + year ("November 2026"). Nav buttons
            // `.cm-navbtn` (L2749): 36px circles, glass-line,
            // surface-2, text, 17px glyphs.
            HStack {
                Button {
                    viewedMonth = calendar.date(byAdding: .month, value: -1, to: viewedMonth) ?? viewedMonth
                } label: {
                    Image(systemName: "chevron.left")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                }
                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                .background(PlatonColor.surfaceSecondary)
                .foregroundStyle(PlatonColor.text)
                .clipShape(Circle())
                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                .contentShape(Rectangle())
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Previous month")
                Spacer()
                Text(viewedMonth.formatted(.dateTime.month(.wide).year()))
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingCardTitle)
                Spacer()
                Button {
                    viewedMonth = calendar.date(byAdding: .month, value: 1, to: viewedMonth) ?? viewedMonth
                } label: {
                    Image(systemName: "chevron.right")
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                }
                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                .background(PlatonColor.surfaceSecondary)
                .foregroundStyle(PlatonColor.text)
                .clipShape(Circle())
                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                .contentShape(Rectangle())
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Next month")
            }
            // Weekday header + grid, one spacing-0 block:
            // Patch 370 — separated by the root stack's uniform
            // `gap` only; spans carry 4pt vertical padding
            // (L2756). `.cm-grid` margin-top 4 (L2757) stays as
            // the grid's top padding inside this block.
            VStack(spacing: 0) {
                LazyVGrid(columns: gridColumns, spacing: PlatonLayout.space4) {
                    // Patch 295: enumerated identity — "T"/"S"
                    // repeat, so id: \.self collided.
                    ForEach(Array(["S", "M", "T", "W", "T", "F", "S"].enumerated()), id: \.offset) { _, dow in
                        Text(dow)
                            .platonFont(PlatonType.footnote, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, PlatonLayout.space4)
                    }
                }
                LazyVGrid(columns: gridColumns, spacing: PlatonLayout.space4) {
                    ForEach(dayCells.indices, id: \.self) { index in
                        dayCell(dayCells[index])
                    }
                }
                .padding(.top, PlatonLayout.space4)
            }
            // `.cm-legend` (L2770–2773): 2 items, 14/500 muted,
            // gap 20/7, 7px volt dot, 15×15 r5 dashed box, dynamic
            // destination label ("destination (Nov 30)"). Patch
            // 370: separated by the root stack's uniform `gap`
            // only.
            HStack(spacing: PlatonLayout.space11) {
                HStack(spacing: PlatonLayout.space7) {
                    Circle().fill(PlatonColor.volt).frame(width: 7, height: 7)
                    Text("Has logged meals")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                HStack(spacing: PlatonLayout.space7) {
                    RoundedRectangle(cornerRadius: PlatonLayout.radius5, style: .continuous)
                        .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: 15, height: 15)
                    Text("Destination (\(monthDay(destinationDate)))")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
            }
            // `.cm-sec-title` (L2774): 16/700 −0.24pt. Patch 370:
            // the root stack's uniform `gap` separates it above
            // and below. Title date via `dayShortFor` (L33884).
            Text("Select Meals from \(dayShortLabel(sourceDate))")
                .platonFont(PlatonType.body, weight: .bold)
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
            // Meal rows render ONLY when applicable: on same-day
            // or empty days the JS returns early with only a
            // `.cm-note` (L34013–34029) — no meal cards at all.
            if isSameDay {
                cmNote("You can't copy meals to the same day — pick a different day above to copy from.")
            } else if !sourceHasEntries {
                cmNote("No logged meals on this day")
            } else {
                VStack(spacing: PlatonLayout.gapRow) {
                    ForEach(Meal.allCases, id: \.self) { meal in
                        mealRow(meal)
                    }
                }
            }
        }
        .platonPushedPage()
        // Patch 733: sticky Copy footer below owns
        // the bottom; no shell margin in the scroll
        // content as well.
        .platonFooterOwnedBottomClearance()
        // Patch 120 (N-32): the Copy button is sticky at the
        // bottom (`.logwrap`), not in the scroll flow. The
        // scroll content's 96pt bottom clearance (shared
        // pushed-page geometry) already reserves room for it.
        .safeAreaInset(edge: .bottom) {
            Button("Copy") {
                // Patch 150 (F102): dismiss only when the copy
                // actually saved — a failed save stays on this
                // page instead of reading as a copied day.
                if onCopy(sourceDate, selectedMeals) { dismiss() }
            }
                .platonPrimary()
                .disabled(!canCopy)
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, PlatonLayout.space15)
                .padding(.bottom, PlatonLayout.space12)
                // Patch 600: this pushed page's footer
                // pads itself clear of the floating
                // tab bar (reserve from environment).
                .platonPushedFooterClearance()
        }
    }

    /// One `.cm-note` card (L2796): surface, radius 18, 16/500
    /// muted, centred, 16pt padding. Verbatim JS copy in both
    /// call sites above. Patch 120 (N-32): line-height 1.5 —
    /// 16pt text needs ≈+5pt over SwiftUI's default leading, so
    /// 4pt of line spacing (the SH-09 double-count caveat was
    /// checked: the default leading already carries ~1pt, and
    /// the 4pt choice is the closest whole-point step).
    private func cmNote(_ text: String) -> some View {
        Text(text)
            .platonFont(PlatonType.body, weight: .medium)
            .foregroundStyle(PlatonColor.muted)
            .lineSpacing(4)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(PlatonLayout.space13)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    @ViewBuilder
    private func dayCell(_ day: Date?) -> some View {
        if let day {
            let isDest = day.isSameDay(as: destinationDate)
            let isSel = day.isSameDay(as: sourceDate)
            let hasEntries = !entries(on: day).isEmpty
            Button {
                sourceDate = day
                selectedMeals = []
                expandedMeals = []
            } label: {
                // `.cm-day` (L2758–2762): background NONE by
                // default, min-height 46, radius 12, padding
                // 6/0/4, gap 3, 16/500 tabular numerals. (SOURCE
                // WINS over the brief's "600": the CSS says 500.)
                // Destination: 1.5px DASHED link outline, NO fill,
                // link + 700 (L2766). `.sel`: link-bg gradient +
                // link-ink + 700 (L2767). Dot: volt, 6px; on the
                // selected day, link-ink (L2764–2768); no dot
                // when the day has no logged meals.
                VStack(spacing: PlatonLayout.space3) {
                    Text("\(calendar.component(.day, from: day))")
                        .platonFont(PlatonType.body, weight: (isSel || isDest) ? .bold : .medium)
                        .monospacedDigit()
                    Circle()
                        .fill(hasEntries ? (isSel ? PlatonColor.buttonInk : PlatonColor.volt) : Color.clear)
                        .frame(width: 6, height: 6)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, PlatonLayout.space6)
                .padding(.bottom, PlatonLayout.space4)
                .frame(minHeight: 44)
                .background(
                    Group {
                        if isSel { PlatonGradient.primaryButton }
                        else { Color.clear }
                    }
                )
                .foregroundStyle(isSel ? PlatonColor.buttonInk : (isDest ? PlatonColor.accent : PlatonColor.text))
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .stroke(PlatonColor.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .opacity(isDest ? 1 : 0)
                )
            }
            // Patch 120 (N-32): day cells carry the pressed
            // surface-2 fill (the reference `.cm-day:active`
            // rule); on the selected day the gradient covers it.
            .buttonStyle(CmDayButtonStyle())
            .accessibilityLabel(dayLabel(day))
        } else {
            Color.clear.frame(minHeight: 44)
        }
    }

    private func mealRow(_ meal: Meal) -> some View {
        let items = entries(for: meal, on: sourceDate)
        let isSelected = selectedMeals.contains(meal)
        let isExpanded = expandedMeals.contains(meal)
        // `.cm-meal` (L2775): surface card, radius 18, padding
        // 4/16; cards stack with an 8pt gap (L2776). Head order
        // is chevron / main / radio (JS L34037–34070).
        return VStack(alignment: .leading, spacing: 0) {
            // `.cm-meal-head` (L2777): gap 8, min-height 52.
            HStack(spacing: PlatonLayout.gapRow) {
                // 32px chevron button (`.cm-chev-btn`, L2778).
                Button {
                    toggleExpanded(meal)
                } label: {
                    Image(systemName: "chevron.down")
                        .platonDisclosureChevron(expanded: isExpanded) // Patch 569 (#12)
                        .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: 32, height: 32)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel((isExpanded ? "Collapse " : "Expand ") + meal.label)
                // `.cm-meal-main` (L2781): name 16/600 + count
                // `.mc` (L2783): faint 14/500 tabular, 8pt after
                // the name; padding 8/0, min-height 44.
                Button {
                    toggleExpanded(meal)
                } label: {
                    HStack(spacing: PlatonLayout.gapRow) {
                        Text(meal.label)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                        Text(verbatim: PlatonItemCount.label(items.count))
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .monospacedDigit()
                        Spacer()
                    }
                    .padding(.vertical, PlatonLayout.space8)
                    .frame(minHeight: 44)
                    // Patch 110.2 (F48): same inside-label hit shape as the
                    // main meal header — the Spacer gap must toggle too.
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                // `.cm-radio` (L2786–2794): 27px ring + 13px link
                // dot when on; disabled on the opacity token (Patch 206).
                Button {
                    if isSelected { selectedMeals.remove(meal) } else { selectedMeals.insert(meal) }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(isSelected ? PlatonColor.accent : PlatonColor.faint, lineWidth: 2)
                            .frame(width: 27, height: 27)
                        if isSelected {
                            Circle()
                                .fill(PlatonColor.accent)
                                .frame(width: 13, height: 13)
                        }
                    }
                    .frame(width: 27, height: 27)
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel(isSelected ? "Deselect \(meal.label)" : "Select \(meal.label)")
                // Patch 565: press style owns the disabled dim.
                .disabled(items.isEmpty)
            }
            .frame(minHeight: 44)
            if isExpanded {
                // `.cm-items` (L2795): padding 2/0/12/40.
                VStack(alignment: .leading, spacing: 0) {
                    if items.isEmpty {
                        cmItemRow(name: "No items", meta: nil)
                    } else {
                        ForEach(items) { item in
                            cmItemRow(
                                name: item.foodName,
                                meta: "\(item.servingAmount.cleanNumber) \(item.servingUnit) · \(item.calories.macroWholeNumber) Cal"
                            )
                        }
                    }
                }
                .padding(.top, PlatonLayout.space2)
                .padding(.bottom, PlatonLayout.space12)
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.space4)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    private func toggleExpanded(_ meal: Meal) {
        // Patch 569 (#12): shared disclosure — this copy-meals
        // expansion ticked but cut; now it springs too.
        PlatonDisclosure.toggle {
            if expandedMeals.contains(meal) {
                expandedMeals.remove(meal)
            } else {
                expandedMeals.insert(meal)
            }
        }
    }

    /// One `.cm-item` row (L2795): 14px rows, 7px vertical
    /// padding, a top divider on EVERY row (including the first),
    /// name 500, meta faint 500 tabular (nowrap).
    private func cmItemRow(name: String, meta: String?) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            Text(name)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            if let meta {
                Text(meta)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.vertical, PlatonLayout.space7)
        .overlay(alignment: .top) {
            Rectangle().fill(PlatonColor.line).frame(height: 1)
        }
    }
}

/// Save Meal page (pushed, D32 rebuild): selectable meal rows
/// (38pt icon tile, 2pt link selection outline) + centred amber
/// 14/600 note. Selecting a non-empty meal proceeds to the name
/// step; an empty row shows "This meal is empty" and does not
/// select. The name step (field + duplicate-name alert) is the
/// native equivalent of the reference name step and is kept.
/// Row meta values (`.lm1`/`.lm2`) ARE shown (Patch 120, N-16):
/// trailing right-aligned "N cal" (14/600) + "Ng protein"
/// (12/500 muted), summed from the day's entries for the meal.
/// Meal picker for Save Meal (Patch 92, D, step 1): choose
/// which meal to save. Tapping a non-empty meal opens the
/// Create New Meal screen (`.createSavedMeal`); the old
/// inline name step is gone — naming, totals, item removal,
/// and saving all live on that screen. An empty meal still
/// shows the "This meal is empty" note and goes nowhere.
private struct SaveMealPage: View {
    @Binding var meal: Meal
    /// Per meal: (meal, item count, calories, protein) for the
    /// selected day — the sums feed the trailing meta.
    var mealCounts: [(Meal, Int, Double, Double)]
    /// Opens the Create New Meal screen for the tapped meal.
    var onSelectMeal: (Meal) -> Void
    @State private var showEmptyNote = false

    private func count(for meal: Meal) -> Int {
        mealCounts.first { $0.0 == meal }?.1 ?? 0
    }

    private func calories(for meal: Meal) -> Double {
        mealCounts.first { $0.0 == meal }?.2 ?? 0
    }

    private func protein(for meal: Meal) -> Double {
        mealCounts.first { $0.0 == meal }?.3 ?? 0
    }

    /// Meal icons, SF Symbols standing in for the reference
    /// `.sv-ic` SVGs (sunrise / sun / moon / star, 21x21) —
    /// no SVG paths are invented; glyph rendering is
    /// device-only.
    private var mealIcon: [Meal: String] {
        [.breakfast: "sunrise", .lunch: "sun.max", .dinner: "moon", .snacks: "star"]
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Cancel toolbar item (UM-22): pushed page, back
        // chevron discards. V-23 / Patch 67: stack spacing 0 —
        // every gap below is an explicit reference margin:
        // intro `.disp-sub` margin-top 18 (inline HTML L4279),
        // `#sv-meals` margin-top 20 (L4280), `.librow + .librow`
        // margin-top 10 (L846), `.sv-note` margin-top 14 (L2801).
        VStack(alignment: .leading, spacing: 0) {
            Text("Select the meal you'd like to save to use again in the future.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, PlatonLayout.space15)
            ForEach(Array(Meal.allCases.enumerated()), id: \.offset) { pair in
                saveMealRow(pair.element)
                    .padding(.top, pair.offset == 0 ? 20 : 10)
            }
            if showEmptyNote {
                Text("This meal is empty")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.amber)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, PlatonLayout.space11)
            }
        }
        .platonPushedPage()
    }

    private func saveMealRow(_ rowMeal: Meal) -> some View {
        Button {
            if count(for: rowMeal) == 0 {
                showEmptyNote = true
            } else {
                meal = rowMeal
                showEmptyNote = false
                onSelectMeal(rowMeal)
            }
        } label: {
            HStack(spacing: PlatonLayout.gap) {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                        .fill(PlatonColor.surfaceSecondary)
                        .frame(width: PlatonLayout.tileStandard, height: PlatonLayout.tileStandard)
                    Image(systemName: mealIcon[rowMeal] ?? "fork.knife")
                        .platonFont(PlatonLayout.tileStandardGlyph, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.accent)
                }
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(rowMeal.label)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    // `.ls` singular/plural (L34160 JS): "1 item" /
                    // "N items" — never "item(s)".
                    Text(verbatim: PlatonItemCount.label(count(for: rowMeal)))
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                // Patch 120 (N-16): trailing `.lm1`/`.lm2` meta —
                // calories + protein for the meal, right-aligned.
                VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                    Text("\(calories(for: rowMeal).macroWholeNumber) Cal")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                    Text("\(protein(for: rowMeal).macroWholeNumber)g protein")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
        .buttonStyle(PlatonPressOpacityStyle())
    }
}

/// The "Meal name" prefill for the Create New Meal screen
/// (Patch 92, D): "{Mon D} {Meal}" from the day being saved
/// and the selected meal — computed, never hard-coded.
func savedMealNamePrefill(for meal: Meal, on day: Date) -> String {
    "\(day.formatted(.dateTime.month(.abbreviated).day())) \(meal.label)"
}

/// The 4-column totals row shared by the Item Log summary,
/// the Create/Edit Meal screens, and the Add Meal screen
/// (Patch 92, C/D/E): Calories / Protein / Carbs / Fat in the
/// app's macro tokens — calories blue (`accent`, as in Add
/// Food's stat grid), protein purple, carbs TEAL, fat PINK.
/// The reference images show green carbs and yellow fat;
/// those are the OTHER app's colours, not Platón's — flagged,
/// do not "correct" the tokens to match the pictures. A nil
/// value reads "—" (honest unscaled state).
struct NutritionTotalsRow: View {
    var calories: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?

    var body: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            totalsColumn(label: "Calories", value: calories, color: PlatonColor.accent, showsGrams: false)
            totalsColumn(label: "Protein", value: protein, color: PlatonColor.protein, showsGrams: true)
            totalsColumn(label: "Carbs", value: carbs, color: PlatonColor.carbs, showsGrams: true)
            totalsColumn(label: "Fat", value: fat, color: PlatonColor.fat, showsGrams: true)
        }
    }

    private func totalsColumn(label: String, value: Double?, color: Color, showsGrams: Bool) -> some View {
        VStack(spacing: PlatonLayout.space2) {
            if let value {
                // Patch 560: baseline HStack, not Text
                // concatenation — each run carries its own
                // scaled font (platonFont is a View modifier).
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(cappedInt(value).formatted())")
                        .platonFont(PlatonType.title3, weight: .bold)
                        .monospacedDigit()
                    if showsGrams {
                        Text("g")
                            .platonFont(PlatonType.body, weight: .bold)
                    }
                }
                .foregroundStyle(color)
                    .lineLimit(1)
            } else {
                Text("—")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .foregroundStyle(PlatonColor.muted)
            }
            Text(label)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Patch 234 (user, Dec 14, 2026): little food icons on food
/// rows, like the reference app's category icons — generic
/// emoji glyphs only, none of their artwork. Keyword match on
/// the food name, most specific first (peanut butter before
/// butter, ice cream before cream, eggplant before egg);
/// 🍽️ when nothing matches. Shared by search rows and
/// meal-item tiles so every food row reads the same.
private let foodIconRules: [([String], String)] = [
        (["peanut butter", "almond butter", "nut butter", "cookie butter", "biscoff"], "🥜"),
        (["ice cream", "gelato", "sorbet", "froyo", "frozen yogurt"], "🍨"),
        (["eggplant", "aubergine"], "🍆"),
        (["hamburger", "burger", "cheeseburger"], "🍔"),
        (["hot dog", "hotdog", "frankfurter"], "🌭"),
        (["french fries", "fries", "tater tot", "hash brown"], "🍟"),
        (["pizza"], "🍕"),
        (["taco"], "🌮"),
        (["burrito", "quesadilla", "enchilada"], "🌯"),
        (["tortilla", "wrap", "arepa", "pita", "flatbread", "naan"], "🫓"),
        (["sushi", "sashimi", "maki", "nigiri"], "🍣"),
        (["ramen", "noodle", "pho", "udon"], "🍜"),
        (["spaghetti", "pasta", "penne", "macaroni", "mac and cheese", "lasagna", "fettuccine", "linguine", "ravioli"], "🍝"),
        (["popcorn"], "🍿"),
        (["pancake", "waffle"], "🥞"),
        (["croissant"], "🥐"),
        (["bagel", "donut", "doughnut"], "🍩"),
        (["pretzel"], "🥨"),
        (["bread", "toast", "bun", "roll", "muffin", "biscuit", "scone"], "🍞"),
        (["cheesecake", "cake", "brownie", "cupcake"], "🍰"),
        (["cookie", "oreo"], "🍪"),
        (["chocolate", "cocoa", "nutella"], "🍫"),
        (["candy", "gummy", "lollipop", "marshmallow"], "🍬"),
        ([" pie ", "pie,", "apple pie", "pumpkin pie"], "🥧"),
        (["cereal", "oatmeal", "oats", "granola", "porridge"], "🥣"),
        (["soup", "stew", "chili", "broth"], "🍲"),
        (["salad", "lettuce", "spinach", "kale", "arugula"], "🥗"),
        (["sandwich", "sub ", "hoagie", "panini"], "🥪"),
        (["bacon"], "🥓"),
        (["sausage", "salami", "pepperoni", "chorizo"], "🌭"),
        ([" ham ", "ham,", "pork", "prosciutto"], "🍖"),
        (["steak", "beef", "ribeye", "sirloin", "brisket", "meatball", "ground beef"], "🥩"),
        (["chicken", "turkey", "duck", "poultry"], "🍗"),
        (["shrimp", "prawn"], "🍤"),
        (["salmon", "tuna", "fish", "cod", "tilapia", "trout", "sardine", "anchovy", "crab", "lobster"], "🐟"),
        (["egg", "omelette", "omelet", "scrambled"], "🥚"),
        (["cheese", "mozzarella", "cheddar", "parmesan", "feta", "brie", "gouda"], "🧀"),
        (["yogurt", "yoghurt", "kefir", "skyr"], "🍦"),
        (["butter", "margarine", "spread"], "🧈"),
        (["milk", "cream", "half and half"], "🥛"),
        (["rice", "quinoa", "couscous", "bulgur", "barley", "farro"], "🍚"),
        (["potato", "yam", "sweet potato"], "🥔"),
        (["corn"], "🌽"),
        (["carrot"], "🥕"),
        (["broccoli", "cauliflower", "asparagus", "zucchini", "cucumber", "celery", "green bean", "peas", "vegetable", "veggie"], "🥦"),
        (["tomato"], "🍅"),
        (["avocado", "guacamole"], "🥑"),
        (["mushroom"], "🍄"),
        (["onion", "garlic"], "🧅"),
        (["pepper", "jalapeno", "jalapeño"], "🫑"),
        (["strawberry", "strawberries"], "🍓"),
        (["blueberry", "blueberries", "raspberry", "blackberry", "berry", "berries"], "🫐"),
        (["apple"], "🍎"),
        (["banana"], "🍌"),
        (["orange", "tangerine", "clementine", "grapefruit", "lemon", "lime", "citrus"], "🍊"),
        (["grape"], "🍇"),
        (["watermelon", "melon", "cantaloupe"], "🍉"),
        (["pineapple"], "🍍"),
        (["mango"], "🥭"),
        (["peach", "nectarine", "plum", "apricot"], "🍑"),
        (["pear"], "🍐"),
        (["cherry", "cherries"], "🍒"),
        (["kiwi"], "🥝"),
        (["coconut"], "🥥"),
        (["peanut", "almond", "walnut", "cashew", "pecan", "pistachio", "hazelnut", "nut", "trail mix"], "🥜"),
        (["honey", "syrup", "jam", "jelly", "marmalade"], "🍯"),
        (["coffee", "espresso", "latte", "cappuccino", "mocha", "americano"], "☕"),
        ([" tea ", "tea,", "matcha", "iced tea"], "🍵"),
        (["juice", "lemonade", "smoothie"], "🧃"),
        (["soda", "cola", "coke", "pepsi", "sprite", "fanta", "root beer", "energy drink"], "🥤"),
        (["beer", "ale", "lager"], "🍺"),
        (["wine", "champagne"], "🍷"),
        (["water"], "💧"),
        (["protein powder", "whey", "protein shake", "protein bar"], "💪"),
        (["tofu", "tempeh", "edamame", "soy"], "🫘"),
        (["bean", "lentil", "chickpea", "hummus"], "🫘"),
        (["olive oil", "oil", "vinegar", "dressing", "sauce", "ketchup", "mayonnaise", "mayo", "mustard", "salsa"], "🧂"),
        (["fruit"], "🍎"),
    ]

/// Patch 236: memoized — rows re-render constantly while
/// scrolling; the rule table is built once, results cached
/// by name.
private var foodIconCache: [String: String] = [:]

func foodIconEmoji(forName name: String) -> String {
    if let cached = foodIconCache[name] { return cached }
    let n = " " + name.lowercased() + " "
    var result = "🍽️"
    for (keywords, emoji) in foodIconRules where keywords.contains(where: { n.contains($0) }) {
        result = emoji
        break
    }
    if foodIconCache.count > 2000 { foodIconCache.removeAll() }
    foodIconCache[name] = result
    return result
}

/// The food tile used by saved-meal item rows (Patch 92,
/// D/E): the same large-tile construction as search rows
/// (Patch 206, F221: tileLarge / radiusS / tileLargeGlyph),
/// without the star. Patch 234: the glyph is the food's
/// category emoji (see `foodIconEmoji`), generic glyphs
/// only — no reference artwork.
struct MealItemTile: View {
    var name: String = ""
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .fill(PlatonColor.bg)
                .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
            Text(foodIconEmoji(forName: name))
                .platonFont(PlatonType.title)
        }
        .accessibilityHidden(true)
    }
}

/// The unit options for a portion editor (Patch 92, C/D;
/// filtered in Patch 92.1, F3): ONLY units this food can
/// actually convert to — a unit that yields "—" must never
/// be offered. Convertibility is exactly `scaleForAmount`'s
/// rule: the serving unit itself always converts; a mass
/// unit converts only when the food carries a serving
/// weight; a volume unit converts only when the serving
/// unit is itself a volume unit. Any other unit converts
/// only when it IS the serving unit. With no serving
/// weight and a non-volume serving unit, the list is just
/// the serving unit alone — that is honest, not a gap:
/// offering grams there 0'd the entry (checks 14/17).
/// Patch 93.1, G1: grams-per-listed-serving is now known
/// more often — an explicit serving weight, a serving
/// expressed in a mass unit (pure unit math), or a serving
/// expressed in a weighted household unit — and weighted
/// household units are offered when the food carries a
/// verified per-unit weight for them (`unitWeightsGrams`).
/// Patch 93.3 (full conversion engine): the volume family
/// gains litres ("l"), and a weighted household unit is
/// offered ONLY when grams-per-listed-serving is known —
/// the weight alone is not enough, because the scale pivots
/// through grams-per-serving, so a weighted unit on a food
/// whose serving itself has no known weight would offer a
/// unit the scale cannot honour. The picker still never
/// offers a unit the scale cannot honour: the offered set
/// is exactly the derivable set — the serving unit's family
/// (mass or volume, pure arithmetic) plus the other family
/// only when the serving pairs with a verified gram weight
/// (the density bridge), plus weighted household units only
/// when both their own weight and grams-per-serving are
/// known. The "serving" unit joins whenever the serving
/// weight is known (Patch 197): one serving is one listed
/// serving, the label's own fact. Cross-family conversion
/// without a verified weight is never offered and never guessed.
func portionUnitOptions(
    servingUnit: String,
    servingWeightGrams: Double?,
    unitWeightsGrams: [String: Double]? = nil,
    includeServingUnit: Bool = true
) -> [String] {
    // Patch 206 (F179): `includeServingUnit` is false wherever
    // the scale context is per-one-logged-unit (entry edit,
    // saved-meal editor): there "serving" would mean one logged
    // unit, not one listed serving — three meanings for one
    // word. Only a fresh add / queue portion, priced against
    // the listed serving, offers it.
    var list = [servingUnit]
    let gramsPerServingKnown = (servingWeightGrams ?? 0) > 0
        || gramsPerMassUnit(servingUnit) != nil
        || gramsPerHouseholdUnit(servingUnit, unitWeightsGrams: unitWeightsGrams) != nil
    if gramsPerServingKnown {
        for unit in ["g", "oz", "lb", "kg"] where !list.contains(unit) {
            list.append(unit)
        }
    }
    // "Serving" unit (Patch 197): offered whenever the serving
    // weight is known, because one serving IS the listed
    // serving — the label's own fact, never a guess. It sits
    // after the mass units and before the household units, and
    // never duplicates a serving unit that already is
    // "serving". Conversion runs through the scale engine's
    // "serving" branch, gated on a verified
    // grams-per-listed-serving. Not offered when the serving
    // weight is unknown (the banana class): the scale then
    // cannot pivot servings to grams.
    if includeServingUnit,
       let servingWeightGrams, servingWeightGrams > 0, servingWeightGrams.isFinite,
       !list.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "serving" }) {
        list.append("serving")
    }
    // Weighted household units in canonical order, then any
    // remaining weighted keys sorted. Gated on
    // grams-per-serving (Patch 93.3): without it the scale's
    // grams pivot has no divisor and the unit cannot convert.
    let weightedOrder = ["tbsp", "tsp", "cup", "fl oz", "slice", "slices",
                         "piece", "pieces", "cookie", "cookies", "bar", "bars",
                         "packet", "scoop", "patty", "stick", "can", "bottle",
                         "container", "pouch", "tortilla", "serving"]
    for unit in weightedOrder where !list.contains(unit) {
        if unit == "serving", !includeServingUnit { continue }
        if gramsPerServingKnown,
           gramsPerHouseholdUnit(unit, unitWeightsGrams: unitWeightsGrams) != nil {
            list.append(unit)
        }
    }
    if gramsPerServingKnown, let unitWeightsGrams {
        let canonical = Set(weightedOrder)
        let extras = Set(
            unitWeightsGrams.keys
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && !canonical.contains($0) && $0 != servingUnit.lowercased() }
        )
        for unit in extras.sorted() where !list.contains(unit) {
            if gramsPerHouseholdUnit(unit, unitWeightsGrams: unitWeightsGrams) != nil {
                list.append(unit)
            }
        }
    }
    if mlPerVolumeUnit(servingUnit) != nil {
        for unit in ["ml", "fl oz", "cup", "tbsp", "tsp", "l"] where !list.contains(unit) {
            list.append(unit)
        }
    }
    return list
}

/// One `.prow` Portion editor (Patch 92, C/D): "Portion"
/// label, the 84pt centred amount field, and the unit chip
/// menu — the Add Food `.prow` construction, shared so the
/// Item Log summary and the meal editor cannot drift.
struct PortionEditorRow: View {
    @Binding var amountText: String
    @Binding var unit: String
    var units: [String]
    /// Scale context for Patch 120 (Q4) Hydration-style
    /// reconversion: when all four are set, switching units
    /// reconverts the amount through the scale engine instead
    /// of reinterpreting the number. Nil (the default) keeps
    /// the old assign-only behavior. Callers pass the SAME
    /// context their scale computation uses: the Item Log
    /// summary passes the food's listed serving; the meal
    /// editor passes serving 1 with the snapshot's per-unit
    /// weight, mirroring `scaledSavedMealItem`.
    var scaleServing: Double? = nil
    var scaleServingUnit: String? = nil
    var scaleServingWeightGrams: Double? = nil
    var scaleUnitWeightsGrams: [String: Double]? = nil
    /// Patch 567 (#3): row-label focus (see body).
    @FocusState private var amountFocused: Bool

    var body: some View {
        // Patch 318.3: label left, spacer, amount and
        // unit together on the right, as Add Food.
        // Patch 349: inter-box gap = card padding, even
        // with the unit box's right inset, as Add Food.
        HStack(spacing: PlatonLayout.cardPadH) {
            Button {
                amountFocused = true
            } label: {
                Text("Portion")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            PlatonPInput(text: $amountText, accessibilityName: "Portion amount")
                .focused($amountFocused)
            Menu {
                // Patch 567 (#7): checkmark on the current
                // unit; picking runs the same reconversion.
                Picker("Unit", selection: Binding(
                    get: { unit },
                    set: { unitOption in
                        if let serving = scaleServing,
                           let servingUnit = scaleServingUnit,
                           let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)),
                           let converted = reconvertedAmount(
                               amount: amount,
                               fromUnit: unit,
                               toUnit: unitOption,
                               serving: serving,
                               servingUnit: servingUnit,
                               servingWeightGrams: scaleServingWeightGrams,
                               unitWeightsGrams: scaleUnitWeightsGrams
                           ) {
                            amountText = trim2String(converted)
                        }
                        unit = unitOption
                    }
                )) {
                    ForEach(units, id: \.self) { unitOption in
                        Text(unitOption).tag(unitOption)
                    }
                }
            } label: {
                // Patch 318.4: unit box is the same
                // 84pt width as the amount box; long
                // custom units scale/truncate inside it.
                PlatonUnitPill(text: unit, minWidth: 84)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 84)
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

/// A saved-meal item rescaled to an edited portion (Patch 92,
/// D): the stored totals are per `servingAmount` of
/// `servingUnit`, so per-one-unit values are totals ÷
/// servingAmount and the scale comes from `scaleForAmount`
/// with serving 1 — the Add Food edit normalisation
/// (`effectiveFood`), applied to a snapshot item. Nil when
/// the portion cannot convert (weight unit with no serving
/// weight, volume/mass mismatch): the caller shows "—" and
/// blocks saving instead of guessing.
///
/// Serving-weight write-back rule (Patch 149): the stored
/// weight is always the grams in the NEW portion, under the
/// Patch 149 definition stated at `snapshotItems` — a mass
/// unit stores the exact grams in the new portion; any other
/// unit stores the new portion's grams derived from the
/// per-unit bridge (`weightPerServingUnit`), or by
/// proportional rescale of the stored portion weight when
/// no bridge is known; it drops to nil only when neither
/// derivation is available (unknown, never guessed). The
/// old "unchanged unit keeps the stored weight" rule mixed
/// the two definitions: keeping the old portion's grams
/// beside a new amount corrupted the next round-trip.
/// Rescales a saved-meal snapshot item to an edited portion
/// (Patch 93.4 fix for the weight divisor): snapshot nutrients
/// are TOTALS for `servingAmount` in `servingUnit`, so the
/// per-one-servingUnit values are totals ÷ servingAmount, and
/// the scale is computed against serving 1 with the snapshot's
/// resolved grams-per-one-servingUnit
/// (`weightPerServingUnit`) as the weight bridge — never
/// `servingWeightGrams ÷ servingAmount`, which mixed the
/// listed-serving weight with the logged amount and corrupted
/// unit changes (1 tbsp of 2-tbsp/36 g Jif changed to ounces
/// read ~75 cal instead of ~150). When no per-unit weight is
/// known (older snapshots), cross-family conversions honestly
/// return nil while same-family rescaling still works.
func scaledSavedMealItem(_ item: SavedMealItem, amount: Double, unit: String) -> SavedMealItem? {
    // Patch 295: bounded amount, like every amount entry.
    guard amount > 0, amount.isFinite, amount <= 1_000_000,
          item.servingAmount > 0, item.servingAmount.isFinite else { return nil }
    // Patch 197: the effective map (snapshot map merged with the
    // user's stored custom units for the item's food), so a
    // custom unit rescaled here prices exactly as in Add Food.
    let mergedWeights = effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
    guard let scale = scaleForAmount(
        amount: amount,
        selectedUnit: unit,
        serving: 1,
        servingUnit: item.servingUnit,
        servingWeightGrams: item.weightPerServingUnit,
        gramsPerUnit: gramsPerMassUnit(unit),
        unitWeightsGrams: mergedWeights
    ) else { return nil }
    let divide = item.servingAmount
    var scaled = item
    scaled.calories = (item.calories / divide) * scale
    scaled.protein = (item.protein / divide) * scale
    scaled.carbs = (item.carbs / divide) * scale
    scaled.fat = (item.fat / divide) * scale
    scaled.fiber = item.fiber.map { ($0 / divide) * scale }
    scaled.sugar = item.sugar.map { ($0 / divide) * scale }
    scaled.sodium = item.sodium.map { ($0 / divide) * scale }
    scaled.cholesterol = item.cholesterol.map { ($0 / divide) * scale }
    scaled.vitaminC = item.vitaminC.map { ($0 / divide) * scale }
    scaled.vitaminD = item.vitaminD.map { ($0 / divide) * scale }
    scaled.vitaminB12 = item.vitaminB12.map { ($0 / divide) * scale }
    scaled.calcium = item.calcium.map { ($0 / divide) * scale }
    scaled.iron = item.iron.map { ($0 / divide) * scale }
    scaled.magnesium = item.magnesium.map { ($0 / divide) * scale }
    scaled.potassium = item.potassium.map { ($0 / divide) * scale }
    scaled.zinc = item.zinc.map { ($0 / divide) * scale }
    guard scaled.calories.isFinite, scaled.protein.isFinite else { return nil }
    scaled.servingAmount = amount
    scaled.servingUnit = unit
    // Grams in one unit of the NEW unit, for the next rescale:
    // the new portion weighs scale × grams-per-old-unit, spread
    // over the new amount. Falls back to direct mass/household
    // weights when no per-unit weight is known.
    let directWeight = gramsPerMassUnit(unit)
        ?? gramsPerHouseholdUnit(unit, unitWeightsGrams: mergedWeights)
    // Patch 206 (F182): the rescaled snapshot stores the
    // EFFECTIVE map (source merged with stored custom units),
    // so the meal stays convertible even if the UserDefaults
    // unit is later lost — before, a rescale silently dropped
    // back to the source-only map.
    scaled.unitWeightsGrams = mergedWeights
    if let perUnitWeight = item.weightPerServingUnit, perUnitWeight > 0, perUnitWeight.isFinite {
        let perNewUnit = (scale * perUnitWeight) / amount
        scaled.weightPerServingUnit = (perNewUnit > 0 && perNewUnit.isFinite) ? perNewUnit : directWeight
    } else {
        scaled.weightPerServingUnit = directWeight
    }
    if let grams = gramsPerMassUnit(unit) {
        scaled.servingWeightGrams = amount * grams
    } else if let perUnitWeight = item.weightPerServingUnit, perUnitWeight > 0, perUnitWeight.isFinite {
        // Grams in the new portion via the bridge: `scale` is
        // the number of per-one-old-unit equivalents in the
        // new portion, each weighing `weightPerServingUnit`
        // grams. This holds for the unchanged unit (scale is
        // the new amount) and for household/volume changes
        // alike, so the stored weight always describes the
        // portion it sits beside.
        let portionGrams = scale * perUnitWeight
        scaled.servingWeightGrams = (portionGrams > 0 && portionGrams.isFinite) ? portionGrams : nil
    } else if let stored = item.servingWeightGrams, stored > 0, stored.isFinite {
        // No bridge: rescale the stored portion weight
        // proportionally, exactly as the nutrients rescale
        // above (stored grams ÷ old amount × scale). The
        // stored weight is grams in `item.servingAmount`,
        // never grams in a listed serving, so no other
        // divisor is ever applied to it.
        let portionGrams = (stored / item.servingAmount) * scale
        scaled.servingWeightGrams = (portionGrams > 0 && portionGrams.isFinite) ? portionGrams : nil
    } else {
        scaled.servingWeightGrams = nil
    }
    return scaled
}

/// The Create New Meal / Edit Meal editor (Patch 92, D + E
/// pencil): name field, totals row, item rows with ×
/// removal, and the floating save pill. One component serves
/// both callers: the Nutrition stack's Create flow (prefilled
/// "{Mon D} {Meal}" + the selected meal's snapshot) and the
/// sheet stack's pencil edit (the stored meal's name +
/// snapshot). The caller owns persistence + post-save
/// navigation via `onSave`; this view pops itself after
/// saving (Back discards).
///
/// Portion editors + "Add foods" (Patch 92.1, F4, reworked
/// Patch 93.1, G2): the "+ Add foods" link above the list is
/// ALWAYS visible and ALWAYS opens food search in pick mode
/// (the queue flow: circles queue, the summary's final button
/// appends the picked portions to THIS meal) — in both the
/// pencil edit and the Create flow, with the editors expanded
/// or collapsed. There is no separate "Done" link: the
/// top-left BACK button performs Done's function while the
/// editors are expanded (first back press collapses them,
/// keeping every edit — the portion texts/units live in
/// state and the displayed values derive from them), and a
/// further back press with the editors collapsed pops
/// normally (discarding, as before). The pencil opens the
/// editor with the editors already expanded
/// (`initialEditingItems`); the Create flow opens collapsed.
/// Tapping an item row expands the editors, so portion
/// editing stays reachable in the Create flow. The × removes
/// in either mode.
/// FLAGGED, two-stage back: back collapses first, pops
/// second. A swipe-back gesture bypasses the chrome's
/// `onBack` and pops at once, discarding edits — the
/// pre-existing discard behaviour, unchanged.
///
/// The name field is the app's standard field with a "Meal
/// name" label above it: no outlined/floating-label field
/// component exists in the app, and none is invented for
/// this screen (flagged — the reference image's outlined
/// box is the other app's chrome).
struct SavedMealEditorView: View {
    var initialName: String
    var initialItems: [SavedMealItem]
    var otherNames: [String]
    var saveButtonTitle: String
    /// The chrome title ("Create new meal" / "Edit meal"),
    /// owned by the editor (Patch 93.1, G2) so its back
    /// button can be the two-stage back-as-Done below.
    var title: String
    /// Whether the chrome paints the field background: true
    /// for the Nutrition stack, false inside the sheet stack.
    var paintsField: Bool
    /// Whether the portion editors start expanded (Patch
    /// 92.1, F4): true for the pencil edit, false for Create.
    var initialEditingItems: Bool
    /// The meal + day the food picker opens for (Patch 92.1,
    /// F4): the meal being saved/edited, and the day it
    /// belongs to. Only used to present the picker sheet.
    var meal: Meal
    var date: Date
    /// Returns whether the save succeeded (Patch 150, F102):
    /// the editor dismisses only on success, so a failed save
    /// never reads as a saved meal.
    var onSave: (_ name: String, _ items: [SavedMealItem]) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var items: [SavedMealItem]
    @State private var editingItems: Bool
    @State private var amountTexts: [UUID: String]
    @State private var units: [UUID: String]
    /// The food picker (Patch 92.1, F4): food search in
    /// pick mode, appending to this meal under construction.
    /// Patch 570 (#15): pushed inside the host stack
    /// (Nutrition tab or food-search sheet) instead of a
    /// sheet over it.
    @State private var showingFoodPicker = false

    /// Patch 105: keyboard lift state, mirroring Patch 104.3's
    /// `AddFoodView` wiring — the shared
    /// `KeyboardOverlapReader` reports the overlap and whether
    /// the keyboard is up; visibility is driven by keyboard-up,
    /// never by the lift (the container shrinks to the
    /// keyboard's top edge in sheet flows, so the steady-state
    /// overlap reads zero).
    @State private var editorKeyboardHeight: CGFloat = 0
    @State private var isEditorKeyboardUp = false

    /// The floating action pill's lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104.3 uses.
    private var editorKeyboardLift: CGFloat {
        editorKeyboardHeight > 0.5 ? editorKeyboardHeight : 0
    }

    init(initialName: String, initialItems: [SavedMealItem], otherNames: [String], saveButtonTitle: String, title: String, paintsField: Bool = true, initialEditingItems: Bool = false, meal: Meal, date: Date, onSave: @escaping (_ name: String, _ items: [SavedMealItem]) -> Bool) {
        self.initialName = initialName
        self.initialItems = initialItems
        self.otherNames = otherNames
        self.saveButtonTitle = saveButtonTitle
        self.title = title
        self.paintsField = paintsField
        self.initialEditingItems = initialEditingItems
        self.meal = meal
        self.date = date
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _items = State(initialValue: initialItems)
        _editingItems = State(initialValue: initialEditingItems)
        // Uniquing (first wins): a snapshot with two items sharing
        // an id must never trap this init — `uniqueKeysWithValues`
        // would. Duplicate ids are not expected; the dicts are
        // keyed by id only for the portion editors.
        _amountTexts = State(initialValue: Dictionary(initialItems.map { ($0.id, exactNumberText($0.servingAmount)) }, uniquingKeysWith: { first, _ in first }))
        _units = State(initialValue: Dictionary(initialItems.map { ($0.id, $0.servingUnit) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Appends foods picked in the picker sheet (Patch 92.1,
    /// F4): each queued portion becomes a snapshot item at
    /// its edited portion, scaled exactly as the queue log
    /// scales it. Patch 149 (F99): the stored serving weight
    /// is the grams in the PICKED portion (Patch 149
    /// definition, stated at `snapshotItems`) — the
    /// catalog's per-listed-serving weight is never stored
    /// beside a different portion. The per-unit weight is
    /// resolved once and used for both the bridge and the
    /// portion weight, so the two can never disagree.
    /// Unconvertible portions cannot arrive (the pick
    /// summary blocks them) and are skipped defensively.
    private func appendPicked(_ picked: [QueuedFood]) {
        for queued in picked {
            guard let amount = queued.parsedAmount,
                  let scale = queued.scale else { continue }
            let item = queued.item
            // Grams in one unit of the picked unit, from the
            // food's own listed serving — the picked portion's
            // bridge, resolved while the catalog record is in
            // hand (Patch 93.4), with the exact mass-unit
            // fallback for picked mass units.
            // Patch 206 (F182): one effective map for the
            // bridge AND the stored snapshot map.
            let effectiveWeights = effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
            let perUnitWeight = gramsInOneUnit(
                unit: queued.unit,
                serving: item.serving, servingUnit: item.servingUnit,
                servingWeightGrams: item.servingWeightGrams,
                unitWeightsGrams: effectiveWeights
            ) ?? gramsPerMassUnit(queued.unit)
            // Grams in the picked portion itself: never
            // guessed — nil when no per-unit weight is known.
            let portionWeightGrams: Double? = {
                guard let perUnitWeight, perUnitWeight > 0, perUnitWeight.isFinite else { return nil }
                let grams = amount * perUnitWeight
                guard grams > 0, grams.isFinite else { return nil }
                return grams
            }()
            let entry = SavedMealItem(
                name: item.name,
                calories: scale * item.calories,
                protein: scale * item.protein,
                carbs: scale * (item.carbs ?? 0),
                fat: scale * (item.fat ?? 0),
                servingAmount: amount,
                servingUnit: queued.unit,
                fiber: item.fiber.map { scale * $0 },
                sugar: item.sugar.map { scale * $0 },
                sodium: item.sodium.map { scale * $0 },
                brand: item.brand,
                foodKey: item.foodKey,
                servingWeightGrams: portionWeightGrams,
                // Per-unit weight for the editor's rescale (Patch
                // 93.4): grams in one unit of the picked unit —
                // the same resolved value the portion weight
                // above is derived from.
                weightPerServingUnit: perUnitWeight,
                unitWeightsGrams: effectiveWeights,
                cholesterol: item.cholesterol.map { scale * $0 },
                vitaminC: item.vitaminC.map { scale * $0 },
                vitaminD: item.vitaminD.map { scale * $0 },
                vitaminB12: item.vitaminB12.map { scale * $0 },
                calcium: item.calcium.map { scale * $0 },
                iron: item.iron.map { scale * $0 },
                magnesium: item.magnesium.map { scale * $0 },
                potassium: item.potassium.map { scale * $0 },
                zinc: item.zinc.map { scale * $0 }
            )
            items.append(entry)
            amountTexts[entry.id] = exactNumberText(amount)
            units[entry.id] = queued.unit
        }
    }

    /// Each item at its edited portion, or nil for an item
    /// whose portion cannot convert (invalid amount text or
    /// an unconvertible unit).
    private var displayedItems: [SavedMealItem?] {
        items.map { item in
            guard let text = amountTexts[item.id],
                  let amount = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let unit = units[item.id] else { return nil }
            return scaledSavedMealItem(item, amount: amount, unit: unit)
        }
    }

    private var hasUnconvertible: Bool {
        displayedItems.contains { $0 == nil }
    }

    private var totals: (calories: Double?, protein: Double?, carbs: Double?, fat: Double?) {
        guard !items.isEmpty, !hasUnconvertible else { return (nil, nil, nil, nil) }
        let shown = displayedItems.compactMap { $0 }
        return (
            shown.reduce(0) { $0 + $1.calories },
            shown.reduce(0) { $0 + $1.protein },
            shown.reduce(0) { $0 + $1.carbs },
            shown.reduce(0) { $0 + $1.fat }
        )
    }

    private var isDuplicateName: Bool {
        isDuplicateSavedMealName(name, existingNames: otherNames)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isDuplicateName && !items.isEmpty && !hasUnconvertible
    }

    /// Patch 567 (#9): unsaved edits vs what the editor
    /// opened with — name, item set/order, portion texts,
    /// units. Drives the swipe-back guard below.
    private var hasUnsavedEdits: Bool {
        if name != initialName { return true }
        if items.map(\.id) != initialItems.map(\.id) { return true }
        for item in initialItems {
            if amountTexts[item.id] != exactNumberText(item.servingAmount) { return true }
            if units[item.id] != item.servingUnit { return true }
        }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                VStack(alignment: .leading, spacing: PlatonLayout.space6) {
                    Text("Meal name")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                    PlatonTextInput(placeholder: "Meal name", text: $name)
                }
                NutritionTotalsRow(
                    calories: totals.calories,
                    protein: totals.protein,
                    carbs: totals.carbs,
                    fat: totals.fat
                )
                Rectangle().fill(PlatonColor.line).frame(height: 1)
                // Patch 93.1 (G2): "+ Add foods" is always
                // visible and always opens the picker sheet,
                // expanded or collapsed. The separate "Done"
                // link is gone: back performs its function
                // (see `handleBack`).
                Button {
                    showingFoodPicker = true
                } label: {
                    HStack(spacing: PlatonLayout.space7) {
                        Image(systemName: "plus")
                            .platonFont(PlatonType.body, weight: .semibold)
                        Text("Add foods")
                            .platonFont(PlatonType.body, weight: .semibold)
                    }
                    .foregroundStyle(PlatonColor.accent)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Add foods to this meal")
                if items.isEmpty {
                    Text("This meal has no items.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(items.indices, id: \.self) { index in
                    editorRow(item: items[index], displayed: displayedItems[index])
                }
                if hasUnconvertible {
                    Text("One portion can't be converted for its food. Choose a different unit to save.")
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                if isDuplicateName {
                    Text("A saved meal with that name already exists. Choose a different name so saved meals stay distinguishable in the list.")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.danger)
                }
                // Patch 93.1 (G3): the save pill lives INSIDE
                // the scroll content, as its last row — NOT in
                // a bottom safe-area inset. The inset form
                // rendered behind the floating tab bar on a
                // real iPhone (the "Create meal" pill was
                // completely hidden, check 14), while
                // in-scroll buttons demonstrably render and
                // the content already carries 96pt of bottom
                // clearance over the tab bar (the Hydration
                // picker pattern, Patch 85). Same button,
                // same save semantics, visible in both hosts
                // (Nutrition stack + sheet stack).
                editorSaveButton
                    // Patch 105: one combined disabled call (a
                    // second `.disabled` would be shadowed) — the
                    // button stays in the layout, invisible and
                    // untappable, while the keyboard is up, so the
                    // content size never jumps; the floating copy
                    // above the keyboard is the live one.
                    .disabled(!canSave || isEditorKeyboardUp)
                    .opacity(isEditorKeyboardUp ? 0 : 1)
                    .accessibilityHidden(isEditorKeyboardUp)
            }
            .padding(PlatonLayout.margin)
        }
        // Patch 734: state interactive dismissal on the
        // editor's own scroll view (meal name + portion
        // fields). This page lives in two hosts — the
        // Nutrition stack and the food-search sheet stack —
        // and neither host's statement is this container's;
        // hold-drag reorder and the floating save pill are
        // untouched.
        .scrollDismissesKeyboard(.interactively)
        // Patch 570 (#15): push, don't sheet — one stack,
        // back chevron returns to this editor with its
        // draft intact; picking appends and pops back here
        // through the explicit one-level exit (Patch 402).
        .navigationDestination(isPresented: $showingFoodPicker) {
            FoodSearchView(meal: meal, date: date, onPickItems: appendPicked, isPushed: true, onExit: { showingFoodPicker = false })
        }
        // The chrome lives here, not at the call sites (Patch
        // 93.1, G2): only the editor owns `editingItems`, so
        // only it can make back collapse-first.
        .platonSheetTopChrome(title: title, onBack: handleBack, paintsField: paintsField) {
            EmptyView()
        }
        // Patch 105: the keyboard's overlap with this page and
        // whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (AddFoodView.swift) from
        // UIKit's keyboard layout guide — no frame measurement,
        // no coordinate-space assumption. Visibility is driven
        // by keyboard-up (see `isEditorKeyboardUp`): the
        // container shrinks to the keyboard's top edge, so the
        // overlap alone reads zero once the keyboard settles.
        // Dual-host like AddFoodView (Nutrition stack + sheet
        // stack, see the G3 note above): the guide reads
        // per-view, so the same values hold in both hosts with
        // no double-lift concern.
        .background(KeyboardOverlapReader(overlap: $editorKeyboardHeight, isKeyboardUp: $isEditorKeyboardUp))
        // Patch 567 (#9): edge-swipe cannot bypass the
        // two-stage back (collapse editors first) or drop
        // unsaved edits silently.
        .background(PlatonInteractivePopGuard(disabled: editingItems || hasUnsavedEdits))
        // Patch 105: the floating copy of the Save button
        // offset to sit directly above the keyboard — the
        // reported overlap plus a 12pt gap — with the page
        // margin on the sides. Patch 602: no Done pill
        // beside it (Apple way). It exists only while the
        // keyboard is up; with the keyboard down the
        // in-flow button is the only one. `.offset` (not
        // padding) carries the lift, so only the buttons' own
        // rects are tappable. No toolbar of any kind — the
        // Patch 91.7 ban stands.
        .overlay(alignment: .bottom) {
            if isEditorKeyboardUp {
                HStack(alignment: .bottom, spacing: PlatonLayout.space10) {
                    editorSaveButton
                        .disabled(!canSave)
                }
                .padding(.horizontal, PlatonLayout.margin)
                .offset(y: -(editorKeyboardLift + 12))
                .transition(.identity) // Patch 364: no cross-fade ghost
                // Patch 557: no lift animation — the pill tracks
                // the keyboard layout guide 1:1 (Patch 257).
            }
        }
    }

    /// The Save button (Patch 105): the save action and
    /// styling, shared verbatim between the in-flow copy (the
    /// scroll content's last row) and the floating copy. The
    /// disabled state is applied per copy (the in-flow copy
    /// also hides while the keyboard is up).
    private var editorSaveButton: some View {
        Button(saveButtonTitle) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            // Patch 150 (F102): dismiss only when the save
            // succeeded — a failed save stays in the editor
            // with its edits intact.
            if onSave(trimmed, displayedItems.compactMap { $0 }) {
                dismiss()
            }
        }
        .platonPrimary()
    }

    /// Two-stage back (Patch 93.1, G2): while the portion
    /// editors are expanded, back collapses them and keeps
    /// every edit — exactly what the removed "Done" link did
    /// (the portion texts/units are state; `displayedItems`
    /// derives from them, so collapsing loses nothing). With
    /// the editors collapsed, back pops normally (discarding
    /// unsaved edits, as before).
    private func handleBack() {
        if editingItems {
            editingItems = false
        } else {
            dismiss()
        }
    }

    /// One item row: thumbnail, name, brand, right-aligned
    /// two-line meta ("N cal" / "amount unit"), × remove at
    /// the right edge (removes + recomputes totals live), and
    /// — in edit-items mode — the Portion editor beneath it.
    /// The meta shows the EDITED portion's values; an
    /// unconvertible portion shows "—". Tapping the row
    /// (not the ×) expands the editors when collapsed
    /// (Patch 92.1, F4): the gesture sits on the row's
    /// content only, so the × button keeps its own tap.
    private func editorRow(item: SavedMealItem, displayed: SavedMealItem?) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space10) {
            HStack(spacing: PlatonLayout.gap) {
                HStack(spacing: PlatonLayout.gap) {
                    MealItemTile(name: item.name)
                    VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                        Text(item.name)
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .lineLimit(2)
                        if let brand = item.brand, !brand.isEmpty {
                            Text(brand)
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                        if let displayed {
                            Text("\(cappedInt(displayed.calories).formatted()) Cal")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(PlatonColor.text)
                                .lineLimit(1)
                            Text("\(displayed.servingAmount.cleanNumber) \(displayed.servingUnit)")
                                .platonFont(PlatonType.footnote, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .lineLimit(1)
                        } else {
                            Text("—")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    if !editingItems { editingItems = true }
                }
                Button {
                    items.removeAll { $0.id == item.id }
                } label: {
                    Image(systemName: "xmark")
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        // Patch 295: 44pt hit target.
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Remove \(item.name)")
            }
            if editingItems {
                PortionEditorRow(
                    amountText: Binding(
                        get: { amountTexts[item.id] ?? exactNumberText(item.servingAmount) },
                        set: { amountTexts[item.id] = $0 }
                    ),
                    unit: Binding(
                        get: { units[item.id] ?? item.servingUnit },
                        set: { units[item.id] = $0 }
                    ),
                    // Patch 206 (F179): units the scale can
                    // actually price — gated on the per-unit
                    // bridge (`weightPerServingUnit`), not the
                    // portion grams, and no "serving" row (it
                    // would mean one snapshot unit). Before, a
                    // portion weight with no bridge offered
                    // g/oz/serving that blocked saving.
                    units: portionUnitOptions(servingUnit: item.servingUnit, servingWeightGrams: item.weightPerServingUnit, unitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey), includeServingUnit: false),
                    // Patch 120 (Q4): the same scale context
                    // `scaledSavedMealItem` prices with — serving
                    // 1, the snapshot's per-unit weight bridge.
                    // Patch 197: the map is the effective map, so
                    // custom units reconvert here exactly as in
                    // Add Food.
                    scaleServing: 1,
                    scaleServingUnit: item.servingUnit,
                    scaleServingWeightGrams: item.weightPerServingUnit,
                    scaleUnitWeightsGrams: effectiveUnitWeights(base: item.unitWeightsGrams, foodKey: item.foodKey)
                )
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

/// Saved-meals management (pushed page): delete (Patch 533:
/// immediate, with the shared Undo pill — no confirmation) and rename
/// (trimmed, non-empty name required) saved meal templates. Deleting
/// a template never deletes entries already logged from it.
private struct SavedMealsManagePage: View {
    var savedMeals: [SavedMeal]
    var onDelete: (SavedMeal) -> Void
    var onRenameRequest: (SavedMeal) -> Void

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field),
        // whether the list is empty or not.
            VStack(spacing: PlatonLayout.gap) {
                if savedMeals.isEmpty {
                    // Patch 535: proper empty state.
                    PlatonEmptyState(
                        icon: "bookmark",
                        title: "No saved meals yet",
                        message: "Save a meal from the Nutrition tab and it will show up here, ready to log."
                    )
                } else {
                    // PATCH28: card rows (the one card-row style
                    // used across Nutrition/food search) instead
                    // of a plain List. Patch 533: Delete is
                    // immediate with an Undo pill (no dialog);
                    // Rename is unchanged.
                    ForEach(savedMeals) { meal in
                        // Patch 534: swipe right Rename, swipe
                        // left Delete (full swipe fires either).
                        // Patch 685: visible pair removed;
                        // press-and-hold/kebab carry the same.
                        SavedMealRow(
                            meal: meal,
                            onDelete: { onDelete(meal) },
                            onRenameRequest: { onRenameRequest(meal) }
                        )
                    }
                }
            }
        .platonPushedPage()
    }
}

/// Patch 534: one saved-meal row with the shared swipe
/// language (right = Rename, the row's existing positive
/// action; left = Delete, immediate with the Patch 533
/// Undo pill via the caller's `deleteSavedMeal`). Owns the
/// open states per row, like every other swipe row. The
/// content fill is the opaque `surface` token, so the
/// action blocks never ghost through mid-swipe.
private struct SavedMealRow: View {
    var meal: SavedMeal
    var onDelete: () -> Void
    var onRenameRequest: () -> Void

    @State private var isOpen = false
    @State private var isLeadingOpen = false

    var body: some View {
        SwipeRowHost(
            actionsWidth: PlatonLayout.swipeActionWidth,
            cornerRadius: PlatonLayout.radiusS,
            isOpen: $isOpen,
            leadingActionsWidth: PlatonLayout.swipeActionWidth,
            isLeadingOpen: $isLeadingOpen,
            leadingActions: AnyView(
                PlatonSwipeActionButton(
                    title: "Rename",
                    systemImage: "pencil",
                    width: PlatonLayout.swipeActionWidth
                ) {
                    isLeadingOpen = false
                    onRenameRequest()
                }
                .disabled(!isLeadingOpen)
                .accessibilityLabel("Rename \(meal.name)")
            ),
            onFullSwipeLeading: onRenameRequest,
            onFullSwipeTrailing: onDelete
        ) {
            rowContent
                .contentShape(Rectangle())
                .onTapGesture {
                    // Tap-when-open closes; a closed row has
                    // no tap action of its own (the Rename /
                    // Delete buttons keep theirs).
                    if isOpen || isLeadingOpen {
                        withAnimation(PlatonMotion.spring) {
                            isOpen = false
                            isLeadingOpen = false
                        }
                    }
                }
                .accessibilityActions {
                    Button("Rename \(meal.name)") { onRenameRequest() }
                    Button("Delete \(meal.name)", role: .destructive) { onDelete() }
                }
                // Patch 685: Apple press-and-hold — menu
                // anchored to this card, same Rename/Delete
                // as swipe/VO. Tap unchanged.
                .contextMenu { savedMealMenuItems }
        } actions: {
            PlatonSwipeDeleteButton(width: PlatonLayout.swipeActionWidth) {
                isOpen = false
                onDelete()
            }
            .disabled(!isOpen)
            .accessibilityLabel("Delete \(meal.name)")
        }
    }

    private var rowContent: some View {
        // D30: `.librow` geometry — surface fill,
        // radius 18, padding 14/16, subtitle
        // 12/500 faint. Patch 120 (N-16): trailing
        // `.lm1`/`.lm2` meta, summed from the
        // snapshot entries.
        // Patch 685: one compact row — Rename/Delete
        // moved to press-and-hold + kebab (same menu),
        // swipe and VoiceOver actions unchanged.
        HStack(alignment: .top, spacing: PlatonLayout.space4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(meal.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Text(verbatim: PlatonItemCount.label(meal.snapshotEntries.count))
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                    Text("\(meal.snapshotEntries.reduce(0) { $0 + $1.calories }.macroWholeNumber) Cal")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                    Text("\(meal.snapshotEntries.reduce(0) { $0 + $1.protein }.macroWholeNumber)g protein")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                }
            }
            Menu { savedMealMenuItems } label: { PlatonKebabGlyph() }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Saved meal options")
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    /// Patch 685: one builder for kebab + press-and-hold.
    @ViewBuilder
    private var savedMealMenuItems: some View {
        Button {
            isOpen = false; isLeadingOpen = false
            onRenameRequest()
        } label: { Label("Rename", systemImage: "pencil") }
        Button(role: .destructive) {
            isOpen = false; isLeadingOpen = false
            onDelete()
        } label: { Label("Delete", systemImage: "trash") }
        .tint(PlatonColor.danger)
    }
}

/// Rename form for a saved meal, pushed from
/// SavedMealsManagePage in the same stack (was a sheet stacked
/// over the manage sheet). Back discards; Rename calls onRename
/// and the caller saves and pops. A name already used by another
/// saved meal is rejected with an alert (SN-3c).
private struct RenameSavedMealPage: View {
    var meal: SavedMeal
    /// Names of the OTHER saved meals, for the duplicate check.
    var otherNames: [String]
    var onRename: (String) -> Void

    @State private var renameText: String
    @State private var showDuplicateNameAlert = false

    init(meal: SavedMeal, otherNames: [String], onRename: @escaping (String) -> Void) {
        self.meal = meal
        self.otherNames = otherNames
        self.onRename = onRename
        _renameText = State(initialValue: meal.name)
    }

    var body: some View {
        // Pushed-page chrome: shared `platonPushedPage()` (UH-1/UH-9)
        // (ScrollView + margin + 96pt clearance over the glass field).
            VStack(spacing: PlatonLayout.gap) {
                PlatonTextInput(placeholder: "Saved meal name", text: $renameText)
                if renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    PlatonInlineError(message: "Enter a name.")
                }
                // Patch 572: a duplicate name is an inline
                // error at the field, not a modal OK.
                if showDuplicateNameAlert {
                    PlatonInlineError(message: "A saved meal with that name already exists. Choose a different name so saved meals stay distinguishable in the list.")
                }
                Button("Rename") {
                    if isDuplicateSavedMealName(renameText, existingNames: otherNames) {
                        showDuplicateNameAlert = true
                        PlatonFeedback.announce("A saved meal with that name already exists. Choose a different name.")
                    } else {
                        onRename(renameText)
                    }
                }
                .platonPrimary()
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityHint(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Enter a name to rename." : "")
            }
        .platonPushedPage()
        .onChange(of: renameText) { _, _ in
            showDuplicateNameAlert = false
        }
    }
}

/// Recipes list (Patch 265, pushed page): every stored recipe,
/// tap to log it. Same card-row geometry as the saved-meals
/// manage page (gold rule — one row style across Nutrition);
/// trailing meta is per-serving calories/protein (whole-recipe
/// totals ÷ servings it makes). Recipes arrive via import today;
/// creating/editing them is not part of this page.
struct RecipesPage: View {
    var recipes: [Recipe]
    var onSelect: (Recipe) -> Void

    var body: some View {
        VStack(spacing: PlatonLayout.gap) {
            if recipes.isEmpty {
                // Patch 535: proper empty state.
                PlatonEmptyState(
                    icon: "book",
                    title: "No recipes yet",
                    message: "Recipes arrive by CSV import (Settings → Import/Export) and will show up here, ready to log to a meal. Recipes cannot be created in the app yet."
                )
            } else {
                ForEach(recipes) { recipe in
                    recipeRow(recipe)
                }
            }
        }
        .platonPushedPage()
    }

    private func recipeRow(_ recipe: Recipe) -> some View {
        let servings = max(recipe.servings, 1)
        let items = recipe.ingredientItems
        let perServingCalories = items.reduce(0) { $0 + $1.calories } / Double(servings)
        let perServingProtein = items.reduce(0) { $0 + $1.protein } / Double(servings)
        return Button {
            onSelect(recipe)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(recipe.name)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                    Text(verbatim: "Makes \(servings) " + (servings == 1 ? "serving" : "servings") + " · \(items.count) " + (items.count == 1 ? "ingredient" : "ingredients"))
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                    Text("\(perServingCalories.macroWholeNumber) Cal")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                    Text("\(perServingProtein.macroWholeNumber)g protein")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("\(recipe.name), makes \(servings) serving\(servings == 1 ? "" : "s"). Tap to log.")
    }
}

/// Log one recipe (Patch 265, pushed page): pick how many
/// servings, see the scaled totals and ingredients, then log.
/// Patch 350: no Meal section (user call, reference flow) —
/// the recipe logs to the meal the page was opened from
/// (`initialMeal`: the Add Food origin meal; Breakfast from
/// the Nutrition menu's Recipes page, which has no origin
/// meal), and the Log button names that meal. The caller owns
/// persistence + navigation via `onLog` (true = saved and
/// popped); a false return keeps this page open with a plain
/// failure message — never a silent no-op or a dismiss that
/// looks like success.
struct LogRecipePage: View {
    var recipe: Recipe
    /// The viewed Nutrition day the entries land on.
    var date: Date
    var onLog: (_ meal: Meal, _ servings: Double) -> Bool
    /// Patch 345/350: the meal the Add Food sheet was opened
    /// for — the meal the recipe logs to, with no picker.
    var initialMeal: Meal = .breakfast

    @Environment(\.modelContext) private var modelContext

    @State private var servings: Double = 1
    @State private var showSaveFailed = false
    /// Patch 351: instruction steps are editable/deletable by
    /// swipe (user call), so the page holds them in state and
    /// writes every change straight back to the recipe.
    @State private var steps: [String]
    /// Patch 351: ingredients with missing micros retrieved
    /// from the bundled database, resolved once when the page
    /// opens (not per render — these are database lookups).
    @State private var enrichedItems: [SavedMealItem]
    @State private var editingStepIndex: Int?
    /// Patch 351.1 (user call): adding a step reuses the
    /// same editor as editing one; this flag is what tells
    /// Save to append instead of replace.
    @State private var isAddingStep = false
    @State private var editingStepText = ""
    @State private var showStepSaveFailed = false

    init(recipe: Recipe, date: Date,
         onLog: @escaping (_ meal: Meal, _ servings: Double) -> Bool,
         initialMeal: Meal = .breakfast) {
        self.recipe = recipe
        self.date = date
        self.onLog = onLog
        self.initialMeal = initialMeal
        _steps = State(initialValue: recipe.instructionSteps)
        _enrichedItems = State(
            initialValue: recipe.ingredientItems
                .fillingMissingNutrientsFromDatabase())
    }

    private var recipeServings: Int { max(recipe.servings, 1) }
    private var scale: Double { servings / Double(recipeServings) }
    private var items: [SavedMealItem] { enrichedItems }

    private func scaledTotal(_ keyPath: KeyPath<SavedMealItem, Double>) -> Double {
        items.reduce(0) { $0 + $1[keyPath: keyPath] } * scale
    }

    /// Sum of the values ingredients actually list (nil =
    /// not listed, never zero), scaled to the portion.
    /// Nil when no ingredient lists the nutrient, so the
    /// nutrition-facts row is omitted rather than showing
    /// a false 0.
    private func scaledListedTotal(
        _ keyPath: KeyPath<SavedMealItem, Double?>
    ) -> Double? {
        let listed = items.compactMap { $0[keyPath: keyPath] }
        guard !listed.isEmpty else { return nil }
        return listed.reduce(0, +) * scale
    }

    var body: some View {
        // Patch 347: recipe detail in sections, like the
        // reference — macros, portion, ingredients,
        // instructions, nutrition facts (Meal section
        // removed in Patch 350). Everything below the
        // portion scales with the servings picked.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            header
            if items.isEmpty {
                // Patch 535: proper empty state (compact —
                // it sits under the recipe header).
                PlatonEmptyState(
                    icon: "book",
                    title: "No ingredients",
                    message: "This recipe has no ingredients, so there's nothing to log.",
                    compact: true
                )
            } else {
                PlatonSectionHeader(title: "Macros")
                totalsRow
                PlatonSectionHeader(title: "Portion")
                servingsRow
                PlatonSectionHeader(
                    title: "Ingredients",
                    trailing: "\(items.count) " + (items.count == 1 ? "ingredient" : "ingredients"))
                ingredientRows
                // Patch 351.1: the section always shows, even
                // with no steps yet — the Add step row is how
                // the first step gets in.
                PlatonSectionHeader(title: "Instructions")
                instructionsCard
                if !nutritionFactRows.isEmpty {
                    PlatonSectionHeader(title: "Nutrition facts")
                    nutritionFactsCard
                }
            }
            Button("Log to \(initialMeal.label)") {
                if !onLog(initialMeal, servings) {
                    showSaveFailed = true
                }
            }
            .platonPrimary()
            .disabled(items.isEmpty)
        }
        .platonPushedPage()
        .overlay { stepEditorOverlay }
        // Patch 565: non-modal banner, page stays live.
        .overlay(alignment: .top) {
            if showSaveFailed {
                PlatonFeedbackBanner(
                    message: "Couldn't log this recipe — nothing was added to your day. Tap again to retry."
                ) { showSaveFailed = false }
                .padding(.top, PlatonLayout.gap)
            }
        }
    }

    /// Patch 351: swipe Edit on an instruction step opens
    /// this editor; Save writes the step back to the recipe
    /// immediately (auto-save rule, no second confirmation).
    /// Patch 351.1: the Add step row opens the same editor
    /// empty, and Save appends the new step instead.
    private var stepEditorOverlay: some View {
        Group {
            // Patch 568: the instruction editor is a detent
            // sheet (rich text editing); swipe/back closes
            // without saving, exactly as X/scrim did.
            Color.clear.platonDialogHost()
                .platonPickerSheet(
                    isPresented: Binding(
                        get: { editingStepIndex != nil || isAddingStep },
                        set: { presented in
                            if !presented {
                                editingStepIndex = nil
                                isAddingStep = false
                            }
                        }),
                    title: isAddingStep ? "Add instruction" : "Edit instruction",
                    onClose: {
                        editingStepIndex = nil
                        isAddingStep = false
                    }) {
                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    TextEditor(text: $editingStepText)
                        .platonFont(PlatonType.body)
                        .foregroundStyle(PlatonColor.text)
                        .scrollContentBackground(.hidden)
                        .padding(PlatonLayout.gapRow)
                        .frame(minHeight: 140)
                        .background(PlatonColor.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                .stroke(PlatonColor.line, lineWidth: 1)
                        )
                        .accessibilityLabel("Instruction text")
                    Button(isAddingStep ? "Add step" : "Save changes") {
                        saveStepEditor()
                    }
                        .platonPopStart()
                        .disabled(editingStepText
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty)
                }
            }
            if showStepSaveFailed {
            // Patch 565: non-modal banner, page stays live.
            PlatonFeedbackBanner(
                message: "Couldn't save that change — the instructions are unchanged. Tap again to retry."
            ) { showStepSaveFailed = false }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, PlatonLayout.gap)
            }
        }
    }

    private func saveStepEditor() {
        let text = editingStepText
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var updated = steps
        if isAddingStep {
            // Patch 351.1: a new step lands at the end,
            // numbered after the existing steps.
            updated.append(text)
        } else if let index = editingStepIndex,
                  steps.indices.contains(index) {
            updated[index] = text
        } else {
            editingStepIndex = nil
            isAddingStep = false
            return
        }
        if persistSteps(updated) {
            editingStepIndex = nil
            isAddingStep = false
        }
    }

    private func deleteStep(at index: Int) {
        guard steps.indices.contains(index) else { return }
        var updated = steps
        updated.remove(at: index)
        persistSteps(updated)
    }

    /// Writes the steps to the stored recipe and saves at
    /// once. On failure the stored steps are restored and a
    /// plain dialog says so — never a silent no-op.
    @discardableResult
    private func persistSteps(_ updated: [String]) -> Bool {
        let previous = steps
        recipe.instructionSteps = updated
        if modelContext.platonSave() {
            steps = updated
            return true
        }
        recipe.instructionSteps = previous
        // Patch 454: result deliberately unused — the first
        // save already failed and rolled back, and the dialog
        // below is the failure surface either way. Explicit
        // discard silences the unused-result warning without
        // a second alert (platonSaveChecked would double it).
        _ = modelContext.platonSave()
        showStepSaveFailed = true
        return false
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space2) {
            Text(recipe.name)
                .platonFont(PlatonType.title2, weight: .bold)
                .foregroundStyle(PlatonColor.text)
        }
    }

    /// Patch 347: numbered instruction steps (Patch 275
    /// first showed them, in the header). Patch 351 (user
    /// call): each step is its own swipe row — swipe left
    /// for Edit and Delete, same motion and blocks as the
    /// Nutrition food rows; tapping a closed step edits it
    /// too. Patch 351.1 (user call): an Add step row under
    /// the steps appends a new one through the same editor,
    /// and the section shows even when a recipe has no
    /// steps yet, so the first step can be added.
    private var instructionsCard: some View {
        VStack(spacing: PlatonLayout.gapRow) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                RecipeInstructionRow(
                    number: index + 1,
                    step: step,
                    onEdit: {
                        editingStepText = step
                        isAddingStep = false
                        editingStepIndex = index
                    },
                    onDelete: { deleteStep(at: index) }
                )
            }
            addStepRow
        }
    }

    /// Patch 351.1: "+ Add step" card row, same card style
    /// as the step rows above it. Opens the step editor
    /// empty; the new step appends at the end.
    private var addStepRow: some View {
        Button {
            editingStepText = ""
            editingStepIndex = nil
            isAddingStep = true
        } label: {
            HStack(spacing: PlatonLayout.space7) {
                Image(systemName: "plus")
                    .platonFont(PlatonType.body, weight: .semibold)
                Text("Add step")
                    .platonFont(PlatonType.body, weight: .semibold)
            }
            .foregroundStyle(PlatonColor.accent)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(minHeight: PlatonLayout.hitTarget)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel("Add instruction step")
    }

    /// Patch 347: nutrition facts for the picked portion —
    /// fiber, sugar, sodium, and every listed micronutrient,
    /// summed over the ingredients that list them.
    private var nutritionFactRows: [(name: String, value: String)] {
        let facts: [(String, KeyPath<SavedMealItem, Double?>, String)] = [
            ("Fiber", \.fiber, "g"),
            ("Sugar", \.sugar, "g"),
            ("Sodium", \.sodium, "mg"),
            ("Cholesterol", \.cholesterol, "mg"),
            ("Vitamin C", \.vitaminC, "mg"),
            ("Vitamin D", \.vitaminD, "mcg"),
            ("Vitamin B12", \.vitaminB12, "mcg"),
            ("Calcium", \.calcium, "mg"),
            ("Iron", \.iron, "mg"),
            ("Magnesium", \.magnesium, "mg"),
            ("Potassium", \.potassium, "mg"),
        ]
        var rows = facts.compactMap { name, keyPath, unit in
            scaledListedTotal(keyPath).map {
                (name: name, value: "\($0.cleanNumber) \(unit)")
            }
        }
        // Patch 350: zinc through listedZinc — the shifted
        // recipes file stored gram weights as zinc (540 mg
        // on Banana Bread); those read as not listed.
        let zincValues = items.compactMap(\.listedZinc)
        if !zincValues.isEmpty {
            rows.append((name: "Zinc",
                         value: "\((zincValues.reduce(0, +) * scale).cleanNumber) mg"))
        }
        return rows
    }

    private var nutritionFactsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(nutritionFactRows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    Rectangle().fill(PlatonColor.line).frame(height: 1)
                }
                HStack {
                    Text(row.name)
                        .platonFont(PlatonType.body, weight: .medium)
                        .foregroundStyle(PlatonColor.text)
                    Spacer()
                    Text(row.value)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                        .monospacedDigit()
                }
                .padding(.vertical, PlatonLayout.gapRow)
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    private var servingsRow: some View {
        HStack(spacing: PlatonLayout.gap) {
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text("Servings to log")
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                // Patch 347: the portion in grams when the
                // finished weight is known; blank total weight
                // shows nothing, never a made-up gram figure.
                if let totalWeight = recipe.totalWeightGrams, totalWeight > 0 {
                    Text("\((totalWeight * scale).cleanNumber) g of \(totalWeight.cleanNumber) g total")
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .monospacedDigit()
                }
            }
            Spacer()
            Stepper(
                value: $servings,
                in: 0.5...max(20, Double(recipeServings)),
                step: 0.5
            ) {
                Text(trim2String(servings))
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .monospacedDigit()
            }
            .fixedSize()
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    /// Scaled totals for the picked servings, in the card-row
    /// style; values update as servings change.
    private var totalsRow: some View {
        HStack {
            totalCell(label: "Cal", value: scaledTotal(\.calories).macroWholeNumber)
            Spacer()
            totalCell(label: "Protein", value: "\(scaledTotal(\.protein).macroWholeNumber)g")
            Spacer()
            totalCell(label: "Carbs", value: "\(scaledTotal(\.carbs).macroWholeNumber)g")
            Spacer()
            totalCell(label: "Fat", value: "\(scaledTotal(\.fat).macroWholeNumber)g")
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }

    private func totalCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space1) {
            Text(value)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .monospacedDigit()
            Text(label)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
    }

    private var ingredientRows: some View {
        VStack(spacing: PlatonLayout.gapRow) {
            ForEach(items) { item in
                ingredientRow(item)
            }
        }
    }

    private func ingredientRow(_ item: SavedMealItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text(item.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Text("\(trim2String(item.servingAmount * scale)) \(item.servingUnit)")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                Text("\((item.calories * scale).macroWholeNumber) Cal")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .monospacedDigit()
                Text("\((item.protein * scale).macroWholeNumber)g protein")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .padding(.vertical, PlatonLayout.cardPadV)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

/// Patch 351: one instruction step as a swipe row — Edit
/// (accent, pencil) and Delete (the shared block), built on
/// the same `SwipeRowHost` translate-content motion as the
/// Nutrition food rows, so the swipe feels identical
/// everywhere. Tap-when-open closes; tap-when-closed edits.
/// Patch 534: the shared swipe language — Edit moved to
/// swipe RIGHT (the positive side), Delete alone on swipe
/// LEFT; a full swipe either way fires that action.
private struct RecipeInstructionRow: View {
    var number: Int
    var step: String
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var isOpen = false
    @State private var isLeadingOpen = false
    private let actionsWidth: CGFloat = PlatonLayout.swipeActionWidth

    var body: some View {
        SwipeRowHost(
            actionsWidth: actionsWidth,
            cornerRadius: PlatonLayout.radiusS,
            isOpen: $isOpen,
            leadingActionsWidth: actionsWidth,
            isLeadingOpen: $isLeadingOpen,
            leadingActions: AnyView(
                PlatonSwipeActionButton(
                    title: "Edit",
                    systemImage: "pencil",
                    width: actionsWidth
                ) {
                    isLeadingOpen = false
                    onEdit()
                }
                .disabled(!isLeadingOpen)
            ),
            onFullSwipeLeading: onEdit,
            onFullSwipeTrailing: onDelete
        ) {
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                Text("\(number)")
                    .platonFont(PlatonType.sub, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .monospacedDigit()
                    .frame(minWidth: 18, alignment: .trailing)
                Text(step)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Opaque fill: a translucent one would let the
            // actions ghost through the content (FoodRow rule).
            .background(PlatonColor.surfaceSolid)
            // Patch 352: clip to the card radius — the host
            // clip only binds at host height, and a tall step's
            // content is shorter than its host, so square
            // corners showed (Dec 20 video).
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                if isOpen || isLeadingOpen {
                    withAnimation(PlatonMotion.spring) {
                        isOpen = false
                        isLeadingOpen = false
                    }
                } else {
                    onEdit()
                }
            }
            .accessibilityLabel("Instruction \(number). \(step)")
            .accessibilityActions {
                Button("Edit instruction \(number)") { onEdit() }
                Button("Delete instruction \(number)", role: .destructive) { onDelete() }
            }
            // Patch 686: Apple press-and-hold anchored to
            // this step; tap still edits, swipe unchanged.
            .contextMenu {
                Button {
                    isOpen = false; isLeadingOpen = false
                    onEdit()
                } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) {
                    isOpen = false; isLeadingOpen = false
                    onDelete()
                } label: { Label("Delete", systemImage: "trash") }
                .tint(PlatonColor.danger)
            }
        } actions: {
            PlatonSwipeDeleteButton(width: actionsWidth) {
                isOpen = false
                onDelete()
            }
            .disabled(!isOpen)
        }
    }
}

/// `.nut-head-btn` (D7/D8): 36pt circle, glass-line border,
/// surface-2 fill, link glyph — the meals-header gear and copy
/// buttons (glyph on the `glyphIconButton` token, Patch 206). File-local: the shared button styles are the 52pt
/// primary/secondary capsules, not this control.
/// Frame is the shared `PlatonLayout.iconButtonSize` (Patch
/// 91.9; `--icon-btn: 36px`, v.126 L2580/L2691). Glyph is
/// 19pt semibold (Patch 91.9): the reference gear/copy SVGs
/// are 19×19 (L3230/L3233) — the old 16pt body glyph is what
/// made these circles read smaller than the 19pt plus glyph
/// in the same 36pt circle.
private struct NutHeadButtonStyle: ButtonStyle {
    // Patch 565: disabled dims, no press fill.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
            // Patch 120 (N-26): pressed state is the linkSoft2
            // fill, mirroring `NutMealAddButtonStyle` — the old
            // opacity dim is gone. Glyph size (19pt) was already
            // correct (Patch 67).
            .background(configuration.isPressed && isEnabled ? PlatonColor.linkSoft2 : PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(Circle())
            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            // Patch 295: 44pt hit target, same 30pt visual.
            .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

/// `.meal-add` (D7): governing LATER unified rule L2619–2628
/// (Patch 67, V-10) — bordered surface-2 circle, link colour;
/// pressed (`:active`) link-soft-2 fill, link colour. The early
/// L716 transparency rule is superseded. The plus glyph is 19pt
/// semibold (the 19x19, stroke 2.4 reference glyph, rendered
/// with the SF plus symbol — device-only check). Frame is the
/// shared `PlatonLayout.iconButtonSize` (Patch 91.9).
private struct NutMealAddButtonStyle: ButtonStyle {
    // Patch 565: disabled dims, no press fill.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
            .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
            .background(configuration.isPressed && isEnabled ? PlatonColor.linkSoft2 : PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(Circle())
            .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
            // Patch 295: 44pt hit target, same 30pt visual.
            .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

/// One macro column inside the hero card (Patch 59, D1/D2/D22/
/// D3/D23): colored dot + name, value, mini bar. Value 16/700
/// tabular with a 12/600 muted unit small; bar height 10
/// (Patch 206, F232: one bar height across Nutrition, matching
/// Hydration and PlatonBar's default). A non-positive macro top
/// is treated as no target, never "of -12g".
///
/// Patch 526 (Card A, user-picked mockup Dec 25, 2026): when a
/// macro RANGE exists, the range reads under the bar —
/// "98–166g+" for protein (soft top, more is fine), "127–244g"
/// / "48–70g" for carbs/fat — and the bar fills toward the
/// range top, so fat 41g against a 48–70g range no longer
/// looks almost done. Remaining mode flips to the mockup's
/// room/needed reading: protein at its point reads "0g / ✓ hit"
/// (Patch 644: floor-to-point reads "14g / ✓ in range"), carbs
/// in range read "0–33g / of room", fat below its floor reads
/// just "7–29g" (Patch 598: the "still needed" caption is
/// gone — the numeral already says it), and over a hard top
/// reads the over
/// amount in amber. With no range (user-picked own tops) the
/// column keeps the pre-526 point-target reading exactly.
private struct MacroColumn: View {
    var title: String
    var value: Double
    var top: Double?
    /// Patch 526: the macro's target range. Patch 526.1:
    /// present with user-picked tops too; nil only when no
    /// centre/trend weight can compute one.
    var range: ClosedRange<Int>? = nil
    /// Patch 526: protein's top is soft ("166g+") — going over
    /// is never "over". Patch 644: reaching the FLOOR is
    /// "✓ in range"; "✓ hit" waits for the point target.
    var softTop: Bool = false
    var color: Color
    /// Show the "No target yet" caption when there is no usable
    /// target. False when no profile exists at all: the hero's
    /// reference explainer already covers that state, so the
    /// caption would duplicate it.
    var showsNoTargetCaption: Bool = false
    /// Patch 120 (N-01): in Remaining mode the column shows the
    /// remaining amount ("g remaining") or, when over the top,
    /// the over amount ("g over", amber numeral). The bar keeps
    /// the consumed fill in both modes. Falls back to the
    /// consumed value when there is no target. Patch 526: with
    /// a range, Remaining shows room/needed against the range
    /// instead (see the type doc).
    var showsRemaining: Bool = false

    /// The bar's fill target: the range top when a range
    /// exists (Patch 526 mockup widths), else the point top.
    private var barTop: Double? {
        if let range { return Double(range.upperBound) }
        return top
    }

    /// Patch 526 Remaining-mode range reading, or nil when
    /// Consumed mode / no range (the point reading applies).
    /// `numeral` is the big value text, `unit` the small text
    /// after it, `caption` the line under the bar.
    private var remainingRangeReading: (numeral: String, unit: String, caption: String?, isOver: Bool)? {
        guard showsRemaining, let range else { return nil }
        let low = Double(range.lowerBound)
        let high = Double(range.upperBound)
        if softTop {
            // Patch 644: floor-to-point is "✓ in range" with
            // the grams still to the point (132g vs the 146g
            // point reads "14g / ✓ in range", not "0g ✓ hit"
            // at the 102g floor); at/above the point, "✓ hit".
            // `top` is the point in use (saved split or
            // recommendation). Pure Logic decides.
            if let reading = proteinRemainingReading(
                value: value, rangeFloor: range.lowerBound,
                pointTarget: top) {
                return (reading.numeral, "g", reading.caption, false)
            }
            // Patch 598: no caption below the floor.
            return ("\(Int((low - value).rounded()))–\(Int((high - value).rounded()))",
                    "g", nil, false)
        }
        if value > high {
            return (Int((value - high).rounded()).description,
                    "g over", "over range", true)
        }
        if value >= low {
            return ("0–\(Int((high - value).rounded()))",
                    "g", "of room", false)
        }
        // Patch 598: no caption below the floor.
        return ("\(Int((low - value).rounded()))–\(Int((high - value).rounded()))",
                "g", nil, false)
    }

    /// The displayed value: remaining/over in Remaining mode
    /// (absolute distance from the top), consumed otherwise.
    /// Patch 526: unused when a Remaining range reading shows.
    private var shownValue: Double {
        guard showsRemaining, let top else { return value }
        return abs(top - value)
    }

    private var isOver: Bool {
        if let reading = remainingRangeReading { return reading.isOver }
        guard showsRemaining, let top else { return false }
        return value > top
    }

    /// Patch 526: the line under the bar. Consumed mode shows
    /// the range itself ("98–166g+"); Remaining mode shows the
    /// reading's caption ("✓ in range" / "✓ hit" / "of room" / "over
    /// range"; below the floor, Patch 598 removed the
    /// caption). Nil with no range or below the floor.
    private var rangeCaption: String? {
        if let reading = remainingRangeReading { return reading.caption }
        // Patch 735: Consumed reads against the one target in
        // full words under the value ("Protein / 118g / of
        // 147 g", "Fat / 58g / of 55 g · 3 over") instead of
        // the bare range. Protein's top stays soft: over it
        // is never called "over" (Patch 526). Same caption
        // line, same card height; Remaining is unchanged.
        if !showsRemaining, let top {
            if !softTop, value > top {
                let over = Int((value - top).rounded())
                return over > 0
                    ? "of \(top.macroWholeNumber) g · \(over) over"
                    : "of \(top.macroWholeNumber) g · over"
            }
            return "of \(top.macroWholeNumber) g"
        }
        guard let range else { return nil }
        return "\(range.lowerBound)–\(range.upperBound)g\(softTop ? "+" : "")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PlatonLayout.space6) {
                Circle()
                    .fill(color)
                    // Patch 120 (N-27): 9px dot.
                    .frame(width: 9, height: 9)
                Text(title).platonFont(PlatonType.sub, weight: .semibold)
            }
            // Value + unit small: the unit is a 12/600 muted
            // `small`, not part of the 16/700 value. Single-line
            // text, so the 1.15 line-height has no visible
            // effect; nowrap is the lineLimit below. Patch 120
            // (N-01): the small reads "g remaining" / "g over"
            // in Remaining mode. Patch 526: a Remaining range
            // reading replaces the numeral/unit pair ("0–33g").
            // Patch 560: baseline HStack (see statColumn).
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(remainingRangeReading?.numeral ?? shownValue.macroWholeNumber)
                    .platonFont(PlatonType.body, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(isOver ? PlatonColor.amber : PlatonColor.text)
                Text(remainingRangeReading?.unit ?? (showsRemaining && top != nil ? (isOver ? "g over" : "g remaining") : "g"))
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            }
                .lineLimit(1)
                // Patch 295: "123g remaining" scales instead
                // of truncating in a third-width column.
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                // Patch 100 Delta 3 (beauty #2): macro values
                // glide with the hero on the shared spring.
                .platonRollingNumber(value: shownValue)
                // Patch 120 (N-27): name→value gap 3pt.
                .padding(.top, PlatonLayout.space3)
            if let barTop {
                PlatonBar(value: value, topOfRange: barTop, fillColor: color, height: 10)
                    .padding(.top, PlatonLayout.space6)
                // Patch 526 (Card A): range / room caption
                // under the bar, muted sub size like the
                // mockup. Patch 526.1: shown with
                // user-picked tops too.
                if range != nil || top != nil {
                    // Patch 598: below the floor the caption
                    // is gone; a blank line keeps the card
                    // height steady across states/modes.
                    Text(rangeCaption ?? " ")
                        .accessibilityHidden(rangeCaption == nil)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, PlatonLayout.space6)
                }
            } else if showsNoTargetCaption {
                Text("No target yet")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.top, PlatonLayout.space6)
            }
        }
    }
}

private struct MealChips: View {
    var entries: [FoodEntry]
    var showCalories: Bool = true
    var showProtein: Bool = true
    var showCarbs: Bool = true
    var showFat: Bool = true

    // Patch 261: one pass for all four sums (was four reduces
    // per meal header per render). Patch 261.1: the loop lives
    // in this computed property, not in `body` — a `for` loop
    // inside the ViewBuilder body is a compile error ("Closure
    // containing control flow statement cannot be used with
    // result builder 'ViewBuilder'").
    private var mealTotals: (calories: Double, protein: Double, carbs: Double, fat: Double) {
        var calories: Double = 0
        var protein: Double = 0
        var carbs: Double = 0
        var fat: Double = 0
        for entry in entries {
            calories += entry.calories
            protein += entry.protein
            carbs += entry.carbs
            fat += entry.fat
        }
        return (calories, protein, carbs, fat)
    }

    var body: some View {
        let totals = mealTotals
        let calories = totals.calories
        let protein = totals.protein
        let carbs = totals.carbs
        let fat = totals.fat
        // Patch 216 (user, Dec 13, 2026): fixed columns — every
        // Cal pill one width, every macro pill one width,
        // tighter padding — so pills align across meal rows
        // instead of sizing to their text and truncating beside
        // a long meal name ("110 Cal" read "110…" on Breakfast).
        // Patch 295: narrower fixed columns so name + chips +
        // chevron + add fit 375pt without squeeze.
        HStack(spacing: PlatonLayout.space2) {
            // V-18 / Patch 67: `.mchip` pairings (L711–715) via the
            // shared PlatonChip's fill/ink API — no tracking, no
            // uppercase, tabular numerals (shared component, fixed
            // by the Design worker). Cal is link-soft + link-light;
            // P/C/F are their macro-soft fills + macro inks. The
            // shared chip's default (ink at 0.15 opacity) is NOT
            // the reference pairing for any of these four.
            if showCalories {
                PlatonChip(text: "\(calories.macroWholeNumber) Cal", color: PlatonColor.linkLight, uppercase: false, background: PlatonColor.linkSoft, minWidth: 52, horizontalPadding: 5)
            }
            if showProtein {
                PlatonChip(text: "\(protein.macroWholeNumber) P", color: PlatonColor.protein, uppercase: false, background: PlatonColor.macroProteinSoft, minWidth: 38, horizontalPadding: 5)
            }
            if showCarbs {
                PlatonChip(text: "\(carbs.macroWholeNumber) C", color: PlatonColor.carbs, uppercase: false, background: PlatonColor.macroCarbsSoft, minWidth: 38, horizontalPadding: 5)
            }
            if showFat {
                PlatonChip(text: "\(fat.macroWholeNumber) F", color: PlatonColor.fat, uppercase: false, background: PlatonColor.macroFatSoft, minWidth: 38, horizontalPadding: 5)
            }
        }
    }
}

private struct FoodRow: View {
    var entry: FoodEntry
    /// Patch 540: multi-select rendering — check circle in
    /// the content, tap toggles, no swipe host at all.
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var onToggleSelect: () -> Void = {}
    var onTap: () -> Void
    var onCopy: () -> Void
    var onDelete: () -> Void

    /// D27: content-translate swipe, built on the shared
    /// `SwipeRowHost` (Patch 110, F21 — the row's own
    /// `DragGesture` is gone; see `SwipeRowHost` for why).
    /// The shared `SwipeableRow` keeps its overlay motion (its
    /// sole other consumer relies on it), so this row does not
    /// use it; the host's one layout (Patch 559) reproduces
    /// this row's motion: the content translates left on the
    /// shared spring to reveal the actions beneath it, the reference
    /// `.swipe` motion. Actions total 152pt (2× the shared
    /// 76pt swipe-action width, Patch 91.4 — was a 148pt
    /// literal, 74pt buttons); labels 12/600. Copy uses the
    /// SOLID link colour (V-20 / Patch 67: `.swipe-act.copy`
    /// L988, `background: var(--link)`, link-ink text — NOT
    /// the `--link-bg` gradient); Delete is the shared
    /// `PlatonSwipeDeleteButton` (Patch 91.7), mirroring
    /// Hydration's icon-over-label block exactly. N-01: this
    /// row translates the content exactly once and does not
    /// use the shared SwipeableRow, so the shared translate
    /// fix cannot double-translate it.
    @State private var isOpen = false
    @State private var isLeadingOpen = false

    /// Swipe width per side (Patch 91.4, split Patch 534):
    /// the shared `PlatonLayout.swipeActionWidth` — Copy on
    /// the leading (swipe-right) side, Delete on the
    /// trailing (swipe-left) side, one block each.
    private let actionsWidth: CGFloat = PlatonLayout.swipeActionWidth

    var body: some View {
        if isSelecting {
            // Patch 540: selection row — same content card,
            // tap anywhere toggles the check. No SwipeRowHost,
            // so swipe copy/delete cannot fire while selecting.
            // Patch 575: a real Button (Apple's selectable
            // row), not a tap gesture competing with the
            // press-highlight drag and the hold-drag
            // long-press — that stack ate deliberate taps
            // and the check never toggled. The highlight
            // wash is the shared row style; the whole row
            // is the target.
            Button { onToggleSelect() } label: {
                content.contentShape(Rectangle())
            }
            .buttonStyle(PlatonRowHighlightStyle())
            .accessibilityLabel("\(entry.foodName), \(isSelected ? "selected" : "not selected")")
        } else {
            swipeBody
        }
    }

    private var swipeBody: some View {
        // Patch 110 (F21): the swipe engine is the shared
        // hand-built UIKit `SwipeRowHost` (Design.swift). The
        // actions below are the same SwiftUI views as before
        // (Copy button + shared Delete block, same widths,
        // colors, and callbacks); the content is the same
        // `content` view. Tap-when-open closes, tap-when-closed
        // opens the editor, exactly as before; the tap handler
        // reads the settled `isOpen` state the host reports.
        // No SwiftUI state is written during a drag. The
        // 0.22s settle keeps no delay; the tap-close keeps no
        // delay.
        // Patch 534: the shared swipe language — Copy (the
        // row's existing positive action, Patch 120 N-25
        // icon-over-label on solid accent) moved to swipe
        // RIGHT via the shared `PlatonSwipeActionButton`;
        // Delete alone on swipe LEFT. A full swipe either
        // way fires that action; Delete keeps the Patch 533
        // Undo pill from the caller's `deleteFoodEntry`.
        SwipeRowHost(
            actionsWidth: actionsWidth,
            cornerRadius: PlatonLayout.radiusS,
            isOpen: $isOpen,
            leadingActionsWidth: actionsWidth,
            isLeadingOpen: $isLeadingOpen,
            leadingActions: AnyView(
                PlatonSwipeActionButton(
                    title: "Copy",
                    systemImage: "plus",
                    width: actionsWidth
                ) {
                    isLeadingOpen = false
                    onCopy()
                }
                .disabled(!isLeadingOpen)
                .accessibilityLabel("Copy \(entry.foodName)")
            ),
            onFullSwipeLeading: onCopy,
            onFullSwipeTrailing: onDelete
        ) {
            content
                .onTapGesture {
                    if isOpen || isLeadingOpen {
                        withAnimation(PlatonMotion.spring) {
                            isOpen = false
                            isLeadingOpen = false
                        }
                    } else {
                        onTap()
                    }
                }
                .accessibilityActions {
                    Button("Copy \(entry.foodName)") { onCopy() }
                    Button("Delete \(entry.foodName)", role: .destructive) { onDelete() }
                }
        } actions: {
            // Delete sits BENEATH the content; the content
            // translates away to reveal it. The host sets
            // this view's frame at the trailing edge. The one
            // Delete block (Patch 91.7): trash icon over the
            // label, navy `deleteInk` in both themes
            // (Patch 561), `deleteFill`
            // fill. Disabled while closed: the content covers
            // it at every other moment.
            PlatonSwipeDeleteButton(width: actionsWidth) {
                isOpen = false
                onDelete()
            }
            .disabled(!isOpen)
            .accessibilityLabel("Delete \(entry.foodName)")
        }
    }

    /// D4/D5/D6: padding 13/14, radius 14. Name 16/500;
    /// subline 12/500 faint — `food.brand` ONLY (V-09: the
    /// `makeFoodRow` `.fs`, empty when unbranded, never a
    /// source fallback; no fallback exists in this row).
    /// Right column: calories 14/600 tabular, portion 12/500
    /// faint below it. The fill is surface-SOLID, not
    /// surface-2: the reference `.swipe.food` background is
    /// surface-solid, and a translucent fill would let the
    /// actions ghost through the content (flagged — the task
    /// paraphrase said surface-2).
    /// V-09 / Patch 67: `.food` gap 12, align flex-start (L942).
    private var content: some View {
        HStack(alignment: .top, spacing: PlatonLayout.gap) {
            if isSelecting {
                PlatonSelectionCircle(isSelected: isSelected)
                    .frame(minHeight: PlatonLayout.hitTarget)
            }
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                // Patch 470: fixedSize vertical so a long
                // name wraps to the height the swipe host
                // measured instead of truncating to one line
                // inside a taller host (the double gap in
                // the Dec 22 screenshot). Same for the brand.
                Text(entry.foodName)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let brand = entry.brand, !brand.isEmpty {
                    Text(brand)
                        .platonFont(PlatonType.footnote, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: PlatonLayout.space1) {
                Text("\(entry.calories.macroWholeNumber) Cal")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.text)
                Text("\(entry.servingAmount.cleanNumber) \(entry.servingUnit)")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .padding(.vertical, PlatonLayout.space11)
        .padding(.horizontal, PlatonLayout.pillPadH)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

private struct DisplaySettingsPage: View {
    @Binding var showCalories: Bool
    @Binding var showProtein: Bool
    @Binding var showCarbs: Bool
    @Binding var showFat: Bool
    /// Patch 120 (N-08): the Smart Suggestions switch — the
    /// reference sheet's fifth row, backed by the persisted
    /// setting that gates the Often-logged section in search.
    @Binding var showSmartSuggestions: Bool

    var body: some View {
        // D18: divider-separated rows with live chip previews,
        // labels, and explainer text — the reference
        // `#nutdisplay-sheet` composition. Switches are
        // `.pg-switch` (52x32). Pushed-page chrome: shared
        // `platonPushedPage()`.
        VStack(alignment: .leading, spacing: 0) {
            // V-15 / Patch 67: `.dname` (L900) — 20/700,
            // tracking −0.02em = −0.4pt at 20pt.
            Text("Nutrition display settings")
                .platonFont(PlatonType.title2, weight: .bold)
                .tracking(PlatonType.trackingValue)
                .foregroundStyle(PlatonColor.text)
            // `.disp-sub` margin-top 10 (L2725).
            Text("Choose which nutrition values to display beside your meal logs")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .padding(.top, PlatonLayout.space10)
            // Rows container margin-top 14 (static HTML L4211).
            displayRow(preview: DisplayChipPreview(text: "Cal", fill: PlatonColor.linkSoft, ink: PlatonColor.linkLight), label: "Calories", isOn: $showCalories)
                .padding(.top, PlatonLayout.space11)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "P", fill: PlatonColor.macroProteinSoft, ink: PlatonColor.protein), label: "Protein", isOn: $showProtein)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "C", fill: PlatonColor.macroCarbsSoft, ink: PlatonColor.carbs), label: "Carbs", isOn: $showCarbs)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            displayRow(preview: DisplayChipPreview(text: "F", fill: PlatonColor.macroFatSoft, ink: PlatonColor.fat), label: "Fat", isOn: $showFat)
            Rectangle().fill(PlatonColor.line).frame(height: 1)
            // Patch 120 (N-08): the Smart Suggestions row — the
            // only row with an explainer line under its label
            // (the reference `.disp-lbl` + small), and no chip
            // preview (the reference row has none). OFF hides the
            // Often-logged section in food search entirely.
            HStack(spacing: PlatonLayout.gap) {
                Button {
                    showSmartSuggestions.toggle()
                } label: {
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text("Smart suggestions")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                        Text("See personal food suggestions based on your logging history")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                Toggle(isOn: $showSmartSuggestions) { EmptyView() }
                    .labelsHidden()
                    .accessibilityLabel("Smart suggestions")
                    .platonMesoSwitch()
            }
            .padding(.vertical, PlatonLayout.space11)
            // V-15: the trailing explainer ("These control the
            // chips...") is REMOVED — no counterpart in the
            // reference sheet. Patch 728: the content Done
            // is removed too — it ran the identical
            // dismiss() as the pushed page's back chevron.
            // Switches save on change; back is the way out.
        }
        .platonPushedPage()
    }

    /// One display row: chip preview + label + `.pg-switch`.
    /// `.disp-row` vertical padding 13 (L2726).
    private func displayRow(preview: DisplayChipPreview, label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            // Patch 567 (#3): chip + label flip the switch.
            Button {
                isOn.wrappedValue.toggle()
            } label: {
                HStack(spacing: PlatonLayout.gap) {
                    preview
                    Text(label)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            // Patch 106 (F30): label-less toggle — the custom
            // switch style renders Toggle's label, duplicating
            // the row's own label. EmptyView label + an
            // accessibility label keeps VoiceOver intact.
            Toggle(isOn: isOn) { EmptyView() }
                .labelsHidden()
                .accessibilityLabel(label)
                .platonMesoSwitch()
        }
        .padding(.vertical, PlatonLayout.space11)
    }
}

/// `.disp-chip` preview (D18): 11/700, 5/10 padding, min-width
/// 46, soft fill + ink pairing, tabular numerals, NO
/// letter-spacing (V-15 / Patch 67: `.disp-chip` L2728–2731
/// declares none). Built locally because the shared PlatonChip
/// pads 9/4 with no min-width and carries one color, not a
/// fill/ink pair. The preview shows the label stem only — this
/// page receives no day totals, so no invented sample numbers
/// are shown.
private struct DisplayChipPreview: View {
    var text: String
    var fill: Color
    var ink: Color

    var body: some View {
        Text(text)
            .platonFont(PlatonType.caption, weight: .bold)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, PlatonLayout.compactPadH)
            .padding(.vertical, PlatonLayout.space5)
            .frame(minWidth: 46)
            .background(fill)
            .foregroundStyle(ink)
            .clipShape(Capsule())
    }
}

/// Full Breakdown (pushed page, D14 rebuild, Patch 67 / V-13;
/// micronutrient sections + range display, Patch 99): Calories
/// + Macronutrients + Other Nutrients + Vitamins + Minerals.
/// Date line, section rhythm, row padding and value colours
/// follow `.bd-*` (L1019–1032); bar fills/heights and the
/// top-based warn rules stay. Status icons: only the warn
/// rules are drawn (calories and carbs over the range top,
/// limit nutrients over their limit); no OK icons, rather
/// than inventing a threshold — flagged. Fat has no icon in
/// the reference. Consumed micro totals sum only the values
/// foods listed (nil = "not listed", never zero); rows with
/// no listed value show "Not tracked yet" with the target,
/// never a false 0.
private struct FullBreakdownPage: View {
    var entries: [FoodEntry]
    var date: Date
    var calorieTop: Double?
    var macroTop: (protein: Double, carbs: Double, fat: Double)?
    /// Patch 99: full macro ranges for the low–high display
    /// (Patch 526.1: shown under a custom override too), the
    /// effective calorie centre for the fiber target, and the
    /// sex/age the DRI targets branch on.
    var macroRanges: (protein: ClosedRange<Int>, carbs: ClosedRange<Int>, fat: ClosedRange<Int>)?
    var calorieCenter: Double?
    var sex: Sex?
    var ageYears: Int?

    /// Patch 261: macro sums, micro sums, and targets
    /// computed ONCE per body pass. Before: four reduces,
    /// `dayMicros` re-mapped per row, `targets` rebuilt
    /// per row. Patch 292 dropped the per-nutrient listed
    /// counts with the partial-total wording.
    private struct BreakdownSnapshot {
        var calories: Double = 0
        var protein: Double = 0
        var carbs: Double = 0
        var fat: Double = 0
        var dayMicros: [MicroKey: Double?] = [:]
        var targets: [MicroTarget] = []
    }

    private var breakdownSnapshot: BreakdownSnapshot {
        var snap = BreakdownSnapshot()
        for entry in entries {
            snap.calories += entry.calories
            snap.protein += entry.protein
            snap.carbs += entry.carbs
            snap.fat += entry.fat
        }
        snap.dayMicros = microDaySums(entries: entries.map {
            (fiber: $0.fiber, sugar: $0.sugar, sodium: $0.sodium,
             cholesterol: $0.cholesterol, vitaminC: $0.vitaminC,
             vitaminD: $0.vitaminD, vitaminB12: $0.vitaminB12,
             calcium: $0.calcium, iron: $0.iron,
             magnesium: $0.magnesium, potassium: $0.potassium,
             zinc: $0.zinc)
        })
        snap.targets = microTargets(sex: sex, ageYears: ageYears, calorieCenter: calorieCenter)
        return snap
    }

    /// Date line per `renderBreakdown` (L32508): Today/Yesterday +
    /// short date, otherwise the SHORT weekday ("Mon, Nov 30").
    private var dateLine: String {
        let short = date.formatted(.dateTime.month(.abbreviated).day())
        if Calendar.current.isDateInToday(date) { return "Today, \(short)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday, \(short)" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    var body: some View {
        let snap = breakdownSnapshot
        // Pushed-page chrome: shared `platonPushedPage()`.
        // No Done toolbar item (UM-22): read-only pushed page;
        // the back chevron is the exit.
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // `.bd-date` (L1019): centred, muted, 16/600,
            // margin-top 10 (first child — the pushed page's
            // 20pt top padding stands in for the sheet-top row
            // above it in the reference).
            Text(dateLine)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, PlatonLayout.space10)
            // Patch 120 (N-22): no empty-days branch — the
            // sections render unconditionally with zeros, as in
            // the reference.
            breakdownSection(title: "Calories") {
                breakdownMetricRow(
                    // Patch 295: the value already shows
                    // consumed / target; "Daily Target" as the
                    // row name read as the value's meaning.
                    name: calorieTop == nil ? "Calories eaten" : "Calories",
                    consumed: snap.calories,
                    top: calorieTop,
                    // Patch 120 (N-05): the range display when the
                    // calorie centre is known (centre ± 50); the
                    // top-only form is kept when it is not.
                    rangeLow: calorieCenter.map { $0 - 50 },
                    unit: "Cal",
                    fill: PlatonColor.calories,
                    showWarn: calorieTop.map { snap.calories > $0 } ?? false
                )
            }
            breakdownSection(title: "Macronutrients") {
                if let ranges = macroRanges {
                    // Patch 120 (N-05): "Carbohydrates" (not
                    // "Carbs"); the protein range reads "g+", and
                    // protein at or above its range low carries
                    // the OK icon (the metric/override branch has
                    // no range low, so it has no OK icon).
                    breakdownRangeRow(name: "Protein", consumed: snap.protein, range: ranges.protein, unit: "g", fill: PlatonColor.protein, showWarn: false, showOK: snap.protein >= Double(ranges.protein.lowerBound), plusSuffix: true)
                    bdDivider
                    breakdownRangeRow(name: "Fat", consumed: snap.fat, range: ranges.fat, unit: "g", fill: PlatonColor.fat, showWarn: false)
                    bdDivider
                    breakdownRangeRow(name: "Carbohydrates", consumed: snap.carbs, range: ranges.carbs, unit: "g", fill: PlatonColor.carbs, showWarn: snap.carbs > Double(ranges.carbs.upperBound))
                } else {
                    breakdownMetricRow(name: "Protein", consumed: snap.protein, top: positiveTargetTop(macroTop?.protein), unit: "g", fill: PlatonColor.protein, showWarn: false, overWording: false)
                    bdDivider
                    breakdownMetricRow(name: "Fat", consumed: snap.fat, top: positiveTargetTop(macroTop?.fat), unit: "g", fill: PlatonColor.fat, showWarn: false)
                    bdDivider
                    breakdownMetricRow(name: "Carbohydrates", consumed: snap.carbs, top: positiveTargetTop(macroTop?.carbs), unit: "g", fill: PlatonColor.carbs, showWarn: positiveTargetTop(macroTop?.carbs).map { snap.carbs > $0 } ?? false)
                }
            }
            // Patch 481 (mockup 8A): a nutrient with no
            // listed data that day (nil or a listed 0)
            // shows no row at all — no false "B12 0".
            // A section with nothing listed is omitted.
            if hasMicroData([.fiber, .cholesterol, .sugar], snap: snap) {
                breakdownSection(title: "Other nutrients") {
                    microRows(for: [.fiber, .cholesterol, .sugar], snap: snap)
                }
            }
            if hasMicroData([.vitaminC, .vitaminD, .vitaminB12], snap: snap) {
                breakdownSection(
                    title: "Vitamins",
                    infoMessage: "Vitamin D is shown in IU (International Units), the unit on most supplement labels. 1 mcg of vitamin D is 40 IU, so a 15 mcg target reads 600 IU.\n\nVitamin C is in mg and vitamin B12 in mcg (micrograms — a thousandth of a milligram).") {
                    microRows(for: [.vitaminC, .vitaminD, .vitaminB12], snap: snap)
                }
            }
            if hasMicroData([.calcium, .iron, .magnesium, .potassium, .sodium, .zinc], snap: snap) {
                breakdownSection(title: "Minerals") {
                    microRows(for: [.calcium, .iron, .magnesium, .potassium, .sodium, .zinc], snap: snap)
                }
            }
        }
        .platonPushedPage()
    }

    /// One `.bd-card`: the heading sits OUTSIDE the flat card.
    /// `.bd-sec` (L1020): the 10pt below the heading is the
    /// heading's bottom padding (internal, kept); Patch 370 —
    /// above the section is the root stack's uniform `gap`
    /// only, no top padding of its own (every section,
    /// including the first, which follows the date line). The
    /// card is surface, radius 18, padding 6/16.
    private func breakdownSection<Content: View>(
        title: String,
        infoMessage: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: PlatonLayout.space6) {
                Text(title)
                    .platonFont(PlatonType.body, weight: .bold)
                    .tracking(PlatonType.trackingSection)
                    .foregroundStyle(PlatonColor.text)
                // Patch 730: technical units (IU) explained
                // behind the circle, Dec 28 rule.
                if let infoMessage {
                    PlatonInfoButton(
                        title: title,
                        message: infoMessage,
                        accessibilityLabel: "About \(title.lowercased()) units")
                        .frame(height: PlatonLayout.space15)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, PlatonLayout.space10)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.space6)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
    }

    private var bdDivider: some View {
        Rectangle().fill(PlatonColor.line).frame(height: 1)
    }

    /// Warn status icon: 17pt circle, 10pt glyph.
    private var breakdownWarnIcon: some View {
        ZStack {
            Circle().fill(PlatonColor.effortMax).frame(width: 17, height: 17)
            Image(systemName: "exclamationmark")
                .platonFont(PlatonType.micro, weight: .bold)
                .foregroundStyle(PlatonColor.onMax)
        }
        .accessibilityLabel("Over target")
    }

    /// OK status icon (Patch 120, N-05): the same 17pt/10pt
    /// geometry as the warn icon, volt-filled with a volt-ink
    /// check — shown on the protein row when protein is at or
    /// above its range low. The glyph is assistant-chosen (the
    /// finding names the icon's presence, not its glyph).
    private var breakdownOKIcon: some View {
        ZStack {
            Circle().fill(PlatonColor.volt).frame(width: 17, height: 17)
            Image(systemName: "checkmark")
                .platonFont(PlatonType.micro, weight: .bold)
                .foregroundStyle(PlatonColor.voltInk)
        }
        .accessibilityLabel("In range")
    }

    /// One calories/macros row: name/value + 10pt bar (Patch 206, F232: one bar height app-wide, matching Hydration) (margin-top
    /// 8, the VStack spacing below). `.bd-row` padding 14 (L1023);
    /// `.bd-row-top` gap 12 (L1025) is the flexible gap between
    /// the name and the value group (the Spacer); `.bd-val` gap 6
    /// (L1026) is the icon↔value gap, i.e. this HStack's spacing.
    /// Value: muted 14/600 tabular, with the consumed part in
    /// TEXT-coloured 700 (`.bd-val b`, L1027). With no target the
    /// bar uses the reference no-target rule: 4% fill when
    /// anything was consumed, else 0. Patch 120 (N-05): when
    /// `rangeLow` is set, the value reads "LOW–HIGH <unit>"
    /// instead of the top-only form.
    private func breakdownMetricRow(name: String, consumed: Double, top: Double?, rangeLow: Double? = nil, unit: String, fill: Color, showWarn: Bool, overWording: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.space6) {
                Text(name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                if showWarn { breakdownWarnIcon }
                // Patch 560: baseline HStack (see statColumn).
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(consumed.macroWholeNumber)
                        .platonFont(PlatonType.sub, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.text)
                    Text(metricValueSuffix(consumed: consumed, top: top, rangeLow: rangeLow, unit: unit, overWording: overWording))
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                    .lineLimit(1)
                    // Patch 295: value scales instead of
                    // squeezing the row name.
                    .minimumScaleFactor(0.8)
                    .allowsTightening(true)
            }
            PlatonBar(value: consumed, topOfRange: top ?? max(consumed * 25, 1), fillColor: fill, height: 10)
        }
        .padding(.vertical, PlatonLayout.cardPadV)
    }

    /// The muted half of a metric row's value: "LOW–HIGH <unit>"
    /// when a range low is known, otherwise the top-only form
    /// (" / TOP <unit>") or the bare unit with no target.
    private func metricValueSuffix(consumed: Double, top: Double?, rangeLow: Double?, unit: String, overWording: Bool) -> String {
        // Patch 735: "1,450 of 1,850–1,950 Cal" / "118 of
        // 147 g" — the word "of" replaces the slash, and
        // over the top is said in words, not icon only.
        let over = overWording ? (top.map { consumed > $0 ? " · \(max(1, Int((consumed - $0).rounded())).formatted()) over" : "" } ?? "") : ""
        if let low = rangeLow, let high = top {
            return " of \(low.macroWholeNumber)–\(high.macroWholeNumber) \(unit)\(over)"
        }
        return top.map { " of \($0.macroWholeNumber) \(unit)\(over)" } ?? " \(unit)"
    }

    /// One macro row with the low–high range display (Patch 99).
    /// Bar top is the range high; the warn rule is the caller's
    /// (carbs only, as before). Patch 120 (N-05): the range
    /// reads "LOW–HIGHg" (no space before the unit), "LOW–HIGHg+"
    /// for protein (`plusSuffix`), and `showOK` adds the volt OK
    /// icon (protein at/above its range low).
    private func breakdownRangeRow(name: String, consumed: Double, range: ClosedRange<Int>, unit: String, fill: Color, showWarn: Bool, showOK: Bool = false, plusSuffix: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.space6) {
                Text(name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                if showWarn { breakdownWarnIcon }
                if showOK { breakdownOKIcon }
                // Patch 560: baseline HStack (see statColumn).
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(consumed.macroWholeNumber)
                        .platonFont(PlatonType.sub, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.text)
                    // Patch 735: "of" in words, and over the
                    // range top said in words too (protein's
                    // soft top excepted), not colour/icon only.
                    Text(" of \(range.lowerBound.formatted())–\(range.upperBound.formatted()) \(unit)\(plusSuffix ? "+" : "")\(!plusSuffix && consumed > Double(range.upperBound) ? " · \(max(1, Int((consumed - Double(range.upperBound)).rounded())).formatted()) over" : "")")
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                }
                    .lineLimit(1)
                    // Patch 295: value scales instead of
                    // squeezing the row name.
                    .minimumScaleFactor(0.8)
                    .allowsTightening(true)
            }
            PlatonBar(value: consumed, topOfRange: max(Double(range.upperBound), 1), fillColor: fill, height: 10)
        }
        .padding(.vertical, PlatonLayout.cardPadV)
    }

    /// Patch 481: listed data means a positive summed
    /// value; nil (never listed) and 0 (listed as zero
    /// everywhere) both read as no data.
    private func hasMicroData(_ keys: [MicroKey], snap: BreakdownSnapshot) -> Bool {
        keys.contains { (snap.dayMicros[$0].flatMap { $0 } ?? 0) > 0 }
    }

    /// The rows of one micronutrient section, dividers between.
    /// Patch 483.1: @ViewBuilder belongs here — Patch 481
    /// inserted hasMicroData between the attribute and this
    /// function, so the builder landed on the Bool helper
    /// and this body lost its implicit return.
    @ViewBuilder
    private func microRows(for keys: [MicroKey], snap: BreakdownSnapshot) -> some View {
        let visible = keys.filter { (snap.dayMicros[$0].flatMap { $0 } ?? 0) > 0 }
        ForEach(visible, id: \.self) { key in
            if key != visible.first { bdDivider }
            if let target = snap.targets.first(where: { $0.key == key }) {
                breakdownMicroRow(target: target, consumed: snap.dayMicros[key].flatMap { $0 })
            }
        }
    }

    /// One micronutrient row (Patch 99): kind-aware value text
    /// and bar. Untracked (consumed nil) shows "Not tracked
    /// yet" with the target, never a false 0; sugar and
    /// target-less rows show consumed only, with no bar.
    /// Micro bars use the accent fill (assistant-chosen: no
    /// per-nutrient token exists for these rows).
    @ViewBuilder
    private func breakdownMicroRow(target: MicroTarget, consumed: Double?) -> some View {
        // Patch 292 (user Dec 17): plain numbers only — no
        // "≥" prefix, no partial-total caption under the row.
        let displayConsumed = consumed.map { $0 * target.consumedDisplayScale }
        let displayTop = target.value.map { $0 * target.consumedDisplayScale }
        let showWarn: Bool = {
            guard target.kind == .limit, let c = displayConsumed, let t = displayTop else { return false }
            return c > t
        }()
        VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
            HStack(spacing: PlatonLayout.space6) {
                Text(target.name)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                Spacer()
                if showWarn { breakdownWarnIcon }
                if let c = displayConsumed, !target.displayTarget.isEmpty {
                    // Patch 560: baseline HStack (see statColumn).
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(microDisplayNumber(c))
                            .platonFont(PlatonType.sub, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                        Text(" of \(target.displayTarget)\(showWarn ? " · over" : "")")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .lineLimit(1)
                } else if let c = displayConsumed {
                    // Patch 560: baseline HStack (see statColumn).
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(microDisplayNumber(c))
                            .platonFont(PlatonType.sub, weight: .bold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.text)
                        Text(" \(target.unit)")
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(PlatonColor.muted)
                    }
                    .lineLimit(1)
                } else if !target.displayTarget.isEmpty {
                    Text(target.displayTarget)
                        .platonFont(PlatonType.sub, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(PlatonColor.muted)
                        .lineLimit(1)
                }
            }
            if consumed == nil {
                Text("Not tracked yet")
                    .platonFont(PlatonType.footnote, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
            if displayTop != nil {
                PlatonBar(value: displayConsumed ?? 0, topOfRange: max(displayTop ?? 1, 1), fillColor: PlatonColor.accent, height: 10)
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
    }
}

// Meal is a local data-layer enum; Identifiable lets sheets present by meal.
extension Meal: Identifiable {
    var id: String { rawValue }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// Groups logged activity calories by start-of-day, cardio kinds
/// only: bike, treadmill, soccer, and other cardio. Full-workout and
/// accessory ActivityLogs are excluded even when they carry a
/// calorie value, because Add Activity shares one calories field
/// across kinds and the delegated blended-TDEE rule counts measured
/// *cardio* activity. Assistant-chosen definition: no other file
/// names the cardio subset. Records with nil calories contribute
/// nothing. Steps are never produced here (always [:] at call
/// sites): no step source exists in this build.
func groupCardioCaloriesByDay(activities: [(date: Date, kind: ActivityKind, calories: Double?)]) -> [Date: Double] {
    let cardioKinds: Set<ActivityKind> = [.bike, .treadmill, .soccer, .otherCardio]
    var byDay: [Date: Double] = [:]
    for activity in activities where cardioKinds.contains(activity.kind) {
        if let calories = activity.calories {
            byDay[activity.date.dayStart, default: 0] += calories
        }
    }
    return byDay
}

/// Consumed-micronutrient display (Patch 206, W2-13):
/// `cleanNumber`'s one decimal renders small values coarsely
/// (B12 2.35 mcg → "2.4", vitamin D IU fractions vanish).
/// Two decimals under 10, one under 100, whole above —
/// trailing zeros trimmed, never rounded up.
func microDisplayNumber(_ value: Double) -> String {
    guard value.isFinite else { return "—" }
    if let whole = Int(exactly: value) { return String(whole) }
    let places = abs(value) < 10 ? 2 : (abs(value) < 100 ? 1 : 0)
    var text = String(format: "%.*f", places, value)
    if text.contains(".") {
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
    }
    return text
}


/// Whether `name` duplicates an existing saved-meal name,
/// comparing trimmed and case-insensitively (SN-3c). A blank
/// name is never a duplicate (it fails the non-empty check
/// separately). Callers pass the names to compare against —
/// all stored names when saving, the other meals' names when
/// renaming — so the meal being renamed never collides with
/// itself.
func isDuplicateSavedMealName(_ name: String, existingNames: [String]) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty else { return false }
    return existingNames.contains {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmed
    }
}

/// A target top safe to display a bar against: the top itself when
/// positive and finite, nil otherwise. A non-positive top (custom
/// override at/below 0, or a computed range that went negative)
/// must show the "no target" state, never a 0-fill bar with
/// "of -12g" and an "over" message at zero intake. No target is
/// invented: nil means "no usable target", exactly as when no
/// profile exists.
/// Patch 735: thousands separators on the day summary
/// ("1,450 of 1,850–1,950 Cal"). `macroWholeNumber` does
/// not group and Design.swift is another patch's file, so
/// the grouping lives here for the touched surfaces.
func groupedWholeNumber(_ value: Double) -> String {
    guard value.isFinite else { return "—" }
    return cappedInt(value.rounded()).formatted()
}

func positiveTargetTop(_ top: Double?) -> Double? {
    guard let top, top > 0, top.isFinite else { return nil }
    return top
}

