import SwiftUI
import SwiftData
import UIKit

struct MainTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @State private var selection = 2 // Dashboard is the middle tab.
    /// Patch 570 (#10): whether each tab has a pushed page.
    /// The tab bar itself no longer hides on push (Patch
    /// 93.3 retired — Apple's bar persists, so tabs switch
    /// from anywhere and re-tap pops to root); pushed-ness
    /// now only drives the bottom clearance reserved under
    /// the selected tab's frame (see `pushedBottomReserve`).
    /// Per-tab slots, not one shared flag: switching from a
    /// pushed page to another tab must land with that tab's
    /// own clearance in the same update, and a modal
    /// re-appearing the other roots (Patch 304.2) writes
    /// only its own slot, never the visible tab's.
    @State private var tabPushed: [Bool] = [false, false, false, false, false]
    /// Patch 600: the reserve-driving mirror of
    /// `tabPushed`. It turns ON the moment a tab pushes,
    /// but turns OFF only ~0.4s after the pop reports
    /// in, and only if the tab is still at its root
    /// then. Pushed-ness clears at pop INITIATION (the
    /// preview binding setter nils `previewDate` as the
    /// pop starts), so collapsing the reserve in the
    /// same update would drop the outgoing footer's
    /// clearance mid-pop and it would slide under the
    /// bar. The generation counter invalidates a
    /// pending collapse whenever the slot flips again,
    /// so a re-push inside the window (or a second pop
    /// right after it) never collapses early. The
    /// keyboard stand-down is NOT delayed: it reads
    /// `keyboardVisible` directly in
    /// `pushedBottomReserve(for:)`, so a footer still
    /// rides the keyboard top the moment it rises.
    @State private var reservePushed: [Bool] = [false, false, false, false, false]
    @State private var reserveClearGeneration: [Int] = [0, 0, 0, 0, 0]
    /// Patch 575: tabs currently multi-selecting (Nutrition
    /// foods / Hydration drinks report in) and whether the
    /// keyboard is up — both stand the tab swipe down.
    @State private var selectingTabs: Set<Int> = []
    @State private var keyboardVisible = false

    /// Whether the SELECTED tab is showing a pushed page.
    private var selectedTabPushed: Bool {
        tabPushed.indices.contains(selection) && tabPushed[selection]
    }

    /// Patch 570 (#10) clearance math, stated once.
    /// Patch 615: the floating bar's top edge sits
    /// 108.5pt above the SCREEN bottom (34 home-
    /// indicator inset in the overlay + `gap` + 65pt
    /// bar) — the 570 math measured from the safe-area
    /// bottom and missed the 34, so its 84pt reserve
    /// was 34 short from birth (Patch 613.1 proved it
    /// on the Preview / Edit-day footers). At a tab
    /// ROOT nothing is reserved: content floats
    /// under the glass bar and roots carry `bottomClearance`
    /// in their scroll content (Patches 435/439, settled).
    /// On a PUSHED page the reserve is 118pt
    /// (`bottomClearance` 106 + `margin` 12, the same
    /// total roots carry; 108.5 + one `gap`), so a
    /// fixed footer that reads it ends one
    /// `gap` above the bar. Scroll-only pushed pages do
    /// not read it yet (deferred to a separate gate,
    /// Patch 600); they keep their own bottom clearance.
    /// The 48pt return pill, when
    /// up, stacks one `gap` above the bar and adds its
    /// 57.5 to the reserve. The keyboard needs no special
    /// case: the reserve sits under the keyboard, so a
    /// pushed footer rides the keyboard top exactly as
    /// before (Patch 557), and the bar pins under it.
    /// Patch 595 put the reserve INSIDE the TabView,
    /// as bottom padding on each tab's own view, on
    /// the theory that padding a tab's root view
    /// shrinks the frame its stack proposes to the
    /// pushed page. FALSIFIED on the phone (Dec 28:
    /// the preview's Start button still half-covered
    /// by the bar despite 595) — the third failure of
    /// the same shape (Patch 436 `.safeAreaPadding` on
    /// the TabView, Patch 570 padding there, Patch 595
    /// padding on the tab root): reserve padding on an
    /// ANCESTOR of a NavigationStack does not shrink
    /// the pushed destination inside it, and the
    /// footer's own bottom padding is only 4pt.
    /// Patch 600: the reserve travels as an
    /// environment value (`platonPushedBottomReserve`,
    /// Design.swift) set per tab in `tabPages`, and
    /// each pushed fixed footer pads ITSELF by it
    /// (`platonPushedFooterClearance()`) — true by
    /// construction wherever the footer sits. The
    /// ancestor padding is removed, not kept, so the
    /// reserve is never double-counted. Per-tab, not
    /// selected-only: a tab switched away from
    /// mid-push keeps its own reserve, so switching
    /// back lands already clear. While the keyboard
    /// is up the reserve stands down immediately: the
    /// bar pins under the keyboard (Patch 557), so
    /// the footer rides the keyboard top with no 118pt
    /// blank strip stacked above the keys — the
    /// change animates on `keyboardVisible` only (see
    /// `tabPages`), never on a push/pop. Pop timing
    /// is the `reservePushed` mirror above.
    private func pushedBottomReserve(for tag: Int) -> CGFloat {
        guard !keyboardVisible,
              reservePushed.indices.contains(tag), reservePushed[tag] else { return 0 }
        // Patch 615: 118, not 84 — see the math above.
        // The return-pill extra (48 + `gap` = 57.5) is
        // unchanged, so with the pill up the reserve
        // totals 175.5, one `gap` above the pill.
        var reserve: CGFloat = PlatonLayout.tabPillClearance
        if returnBarInfo != nil {
            reserve += PlatonLayout.returnPillExtra
        }
        return reserve
    }

    /// Patch 733 (HIG layout 1, clearance owner): the
    /// shell-owned scroll bottom clearance for the
    /// whole tab window — `bottomClearance` (106)
    /// always, plus `returnPillExtra` (57.5) while
    /// the return pill floats, root and pushed alike.
    /// Applied once in `tabContent` as the scroll
    /// content margin (the Patch 436 mechanism, which
    /// rides the environment into every descendant
    /// scroll view, pushed destinations included) and
    /// mirrored in `platonScrollBottomClearance` for
    /// the conditional stand-downs. Each page keeps
    /// only its own `margin` bottom padding, so the
    /// last row rests at the proven 118pt total
    /// (175.5 with the return pill), one `gap` above
    /// the pill, fully tappable — and no page does
    /// its own bottom math, so a visual revert or a
    /// new page cannot quietly drop the clearance
    /// (the 711/720 repeat bug). Sheets/covers reset
    /// it at the presentation boundary
    /// (`PlatonSheet` / `platonPresentedBottomClearanceReset`):
    /// they sit over the pill and need margin only.
    /// Pinned-footer pages stand it down per scroll
    /// view (`platonFooterOwnedBottomClearance`) —
    /// their footer reserve above already lifts the
    /// footer, and their viewport ends at its top.
    /// Keyboard up: unchanged from the per-page era
    /// (the padding it replaces also stayed), so the
    /// last row still scrolls clear above the keys;
    /// fixed footers keep standing down via
    /// `pushedBottomReserve`. Short pages: this is
    /// scroll room, not stretched content — a page
    /// that fits one window rests exactly as before
    /// (the Hydration 616 lesson), and on a shorter
    /// screen the same room is what lets it scroll
    /// gracefully instead of shrinking type/targets
    /// or clipping the last row (HIG height budget:
    /// pinned bar 44 + large title + hero 272 where
    /// present + this 118 reserve; collapsed-by-
    /// default sections are what make the budget
    /// work on Michael's phone).
    private var scrollBottomClearance: CGFloat {
        var clearance = PlatonLayout.bottomClearance
        if returnBarInfo != nil {
            clearance += PlatonLayout.returnPillExtra
        }
        return clearance
    }

    /// Patch 265: plain alert for quarantined unreadable
    /// data (see BlobQuarantine). Patch 572: presented
    /// from the topmost view controller, like checked-save
    /// failures (Patch 295) — the SwiftUI alert attached
    /// here sat UNDER any open sheet, so the one message
    /// that must be seen could hide exactly where drafts
    /// live. No state: the alert carries its own copy.
    /// Patch 270: the saved in-progress workout (same key
    /// WorkoutView/LiveWorkoutView use), read here so the
    /// return-to-workout bar can float over EVERY tab, the
    /// way the reference's ActiveWorkoutBar overlays its tab
    /// bar. The live cover presents above this whole view, so
    /// the bar is covered while the workout itself is open.
    @AppStorage("platon.inProgressWorkout.v1") private var inProgressWorkoutJSON = ""
    @State private var returnBarCache = ReturnBarCache()
    @State private var showDiscardWorkoutConfirm = false
    /// Patch 354: the return bar presents the live workout
    /// straight from this root cover. The old path switched
    /// to the Workout tab, waited 0.4s, then posted a
    /// notification for WorkoutView to resume — the schedule
    /// sat on screen for seconds (Dec 20 video: Dashboard →
    /// schedule → workout). Now the tap decodes the snapshot
    /// and presents here; the Workout tab is selected only
    /// when the cover dismisses, so backing out still lands
    /// on the schedule.
    @State private var showReturnWorkout = false
    @State private var returnWorkoutSnapshot: InProgressWorkoutSnapshot?
    @State private var returnReviewedSession: WorkoutSession?
    /// Patch 304.3: root-level CSV import host. Presented
    /// here, above every tab's navigation stack, so picking
    /// a file can never pop Settings/Export (304/304.1/304.2
    /// all still unwound to Dashboard on the phone).
    @State private var showCSVImport = false

    /// Patch 270: name/start/progress decoded from the stored
    /// snapshot, cached by exact JSON (261 lesson: never
    /// decode per render). A lightweight mirror type — the
    /// full snapshot type is WorkoutView's; extra keys are
    /// ignored by the decoder.
    private var returnBarInfo: ReturnBarInfo? {
        let json = inProgressWorkoutJSON
        if returnBarCache.json == json { return returnBarCache.info }
        let decoded: ReturnBarInfo?
        if json.isEmpty {
            decoded = nil
        } else if let data = json.data(using: .utf8) {
            decoded = try? JSONDecoder().decode(ReturnBarInfo.self, from: data)
        } else {
            decoded = nil
        }
        returnBarCache.json = json
        returnBarCache.info = decoded
        // Patch 355: decode the FULL snapshot here too, once
        // per stored-JSON change while the bar is on screen,
        // so the tap itself does no decoding — it presents
        // with the cached snapshot in the same runloop.
        returnBarCache.snapshot = decoded == nil ? nil : decodeInProgressSnapshot(from: json)
        return decoded
    }

    /// Patch 570 (#10): each tab writes only its own
    /// pushed slot. This replaces Patch 424's
    /// selected-tab-only write to the shared flag: with
    /// per-tab slots, a modal re-appearing the other roots
    /// (Patch 304.2) can no longer collapse the visible
    /// tab's clearance, and a tab switch reads the new
    /// tab's already-reported state in the same update.
    private func tabPushedBinding(for tag: Int) -> Binding<Bool> {
        Binding(
            get: { tabPushed.indices.contains(tag) && tabPushed[tag] },
            set: { newValue in
                guard tabPushed.indices.contains(tag) else { return }
                tabPushed[tag] = newValue
                // Patch 600: mirror into the reserve
                // state — on immediately, off only after
                // the pop has had ~0.4s to finish and
                // the tab is still at its root (see
                // `reservePushed`). `tag` and
                // `generation` are captured by value;
                // the state arrays are read fresh when
                // the delayed check runs.
                reserveClearGeneration[tag] += 1
                if newValue {
                    reservePushed[tag] = true
                } else {
                    let generation = reserveClearGeneration[tag]
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard reserveClearGeneration.indices.contains(tag),
                              reserveClearGeneration[tag] == generation,
                              tabPushed.indices.contains(tag),
                              !tabPushed[tag] else { return }
                        reservePushed[tag] = false
                    }
                }
            }
        )
    }

    /// Patch 533: how far above the safe-area bottom the
    /// undo pill floats — one `gap` above whatever chrome is
    /// already there, never covering it. Patch 570 (#10):
    /// the tab bar is always there now, root or pushed, so
    /// the offset is always its 65pt height (44pt buttons +
    /// 5 + 4 padding + 6pt bar padding x2, see
    /// PlatonFloatingTabBar) plus its own bottom `gap`,
    /// plus one more `gap`. The 48pt return pill, when up,
    /// adds its height plus one `gap`. The keyboard
    /// action pills float above the keyboard on pushed
    /// pages (Patch 602: no Done pill), far above this
    /// pill, which stays pinned under
    /// the keyboard with the rest of the bottom chrome
    /// (Patch 91.6) — covered deletes happen with the
    /// keyboard down.
    private var undoPillBottomOffset: CGFloat {
        var offset: CGFloat = 65 + PlatonLayout.gap + PlatonLayout.gap
        if returnBarInfo != nil {
            offset += 48 + PlatonLayout.gap
        }
        return offset
    }

    // Patch 574.3: the root body was one ~450-line modifier
    // chain and the compiler timed out type-checking it
    // ("unable to type-check this expression in reasonable
    // time", MainTabView, Dec 27). The chain is split into
    // staged builders below — tabPages, tabContent, lifecycleContent,
    // presentationContent, body — each type-checking
    // separately behind `some View`. Modifier order and
    // every value are unchanged; look/behaviour identical.
    private var tabPages: some View {
        // Patch 49: the TabView carries CONTENT only. The system
        // tab bar is hidden and the custom floating tab bar
        // below owns the reference look (white active pill,
        // outline icons, muted inactive items). The stock iOS 26
        // tab bar filled the glyphs black and owned the pill, so
        // no appearance-proxy attempt could guarantee the
        // reference crop; the screenshot walk now switches tabs
        // via `app.buttons[...]` on the custom buttons.
        TabView(selection: $selection) {
            HydrationView(pushedPage: tabPushedBinding(for: 0))
                // Patch 600: pushed-page bottom reserve
                // as an environment value the pushed
                // footer itself reads (see
                // `pushedBottomReserve(for:)`); Patch
                // 595's ancestor padding never reached
                // the pushed destination.
                .environment(\.platonPushedBottomReserve, pushedBottomReserve(for: 0))
                .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
                .toolbar(.hidden, for: .tabBar)
                .tag(0)

            NutritionView(pushedPage: tabPushedBinding(for: 1))
                // Patch 600: pushed-page bottom reserve
                // as an environment value the pushed
                // footer itself reads (see
                // `pushedBottomReserve(for:)`); Patch
                // 595's ancestor padding never reached
                // the pushed destination.
                .environment(\.platonPushedBottomReserve, pushedBottomReserve(for: 1))
                .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
                .toolbar(.hidden, for: .tabBar)
                .tag(1)

            DashboardView(tabSelection: $selection, pushedPage: tabPushedBinding(for: 2))
                // Patch 600: pushed-page bottom reserve
                // as an environment value the pushed
                // footer itself reads (see
                // `pushedBottomReserve(for:)`); Patch
                // 595's ancestor padding never reached
                // the pushed destination.
                .environment(\.platonPushedBottomReserve, pushedBottomReserve(for: 2))
                .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
                .toolbar(.hidden, for: .tabBar)
                .tag(2)

            WorkoutView(pushedPage: tabPushedBinding(for: 3))
                // Patch 600: pushed-page bottom reserve
                // as an environment value the pushed
                // footer itself reads (see
                // `pushedBottomReserve(for:)`); Patch
                // 595's ancestor padding never reached
                // the pushed destination.
                .environment(\.platonPushedBottomReserve, pushedBottomReserve(for: 3))
                .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
                .toolbar(.hidden, for: .tabBar)
                .tag(3)

            ProgressView(pushedPage: tabPushedBinding(for: 4))
                // Patch 600: pushed-page bottom reserve
                // as an environment value the pushed
                // footer itself reads (see
                // `pushedBottomReserve(for:)`); Patch
                // 595's ancestor padding never reached
                // the pushed destination.
                .environment(\.platonPushedBottomReserve, pushedBottomReserve(for: 4))
                .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
                .toolbar(.hidden, for: .tabBar)
                .tag(4)
        }
    }

    private var tabContent: some View {
        tabPages
        // Patch 355: while the return bar floats at the
        // bottom, reserve its height in the content frame.
        // The safe-area inset below does NOT shrink pushed
        // pages' scroll viewports (Dec 20 video: Mesocycle's
        // last row sat under the bar with nowhere left to
        // scroll), and tab roots only carry `bottomClearance`
        // for the tab bar itself. Patch 433: bar is 48pt
        // tall again (44pt trash target + 2pt vertical
        // padding x2). Patch 432 shrank it to ~31pt and
        // the pill itself read too tiny — the big-card
        // complaint was the strip behind it, fixed by
        // Patch 428's field gradient. At a tab
        // root the extra is bar + `PlatonLayout.gap` (9.5pt)
        // stack spacing, Patch 370 (the tab bar keeps its
        // own clearance); on a pushed page the
        // tab bar is gone and the page's own bottom margin
        // covers part of it, so 36pt leaves the last row
        // clear above the bar. The field background below
        // paints the reserved strip, so nothing shows blank.
        // Patch 435: NO reserved strip. Pixel-sampling the
        // Dec 21 11:55 PM dark screenshot showed the field
        // gradient is continuous at the seam (left edge
        // (6,20,36) above, (8,23,42) below) — the "card"
        // is the EMPTY reserved zone: this padding plus
        // the safe-area inset below shrank the scroll
        // viewport to ~77% of the screen, clipping the
        // Check-ins card mid-row over a tall blank dark
        // strip holding only pill + tab bar. Patches
        // 413/427/428/432/433/434 resized the pill and
        // repainted gradients; none removed the reserve.
        // Now pill + tab bar FLOAT over full-height
        // content (overlay below), content scrolls under
        // them, and scroll views get extra bottom content
        // inset only while the pill exists so the last
        // row can still scroll clear of it.
        // Patch 436: that inset was `.safeAreaPadding` on
        // the TabView and never reached the scroll views
        // inside each tab's NavigationStack — Dec 21
        // 11:59 PM screenshot: card gone, pill size good,
        // but the Check-ins subline sat under the pill
        // with nowhere left to scroll. The floating stack
        // is 132pt above the safe-area bottom (tab bar
        // 74.5 + gap 9.5 + pill 48); scroll content only
        // carried margin 12 + `bottomClearance` 82 = 94,
        // short by the ~38pt the pill covered.
        // `contentMargins` rides the environment into
        // every descendant scroll view, so the extra
        // 57.5 (pill + gap) lands in the scroll content
        // itself. Patch 439: the 94 base was itself
        // 24pt short once Patch 435 floated the bar —
        // Dec 22 12:10/12:11 AM screenshots, last row
        // clipped on Workout and Progress with NO pill
        // up. `bottomClearance` is now 106, so roots
        // carry 118 (bar top 108.5 + one gap) and the
        // pill case totals 118 + 57.5 = 175.5, one gap
        // above the pill. No pill, no margin; pushed
        // pages (tab bar hidden) just gain scroll room.
        // A scroll view with its own bottom
        // `contentMargins` keeps its own.
        // Patch 437: pushed pages are the exception.
        // Their bottom is often a fixed footer, not
        // scroll content — Dec 22 12:01 AM screenshot:
        // workout preview, pill floating over the
        // "See warmup" button, its label hidden behind
        // the pill, "Start workout" below. Scroll room
        // cannot lift a footer. So on a pushed page
        // (tab bar hidden) the pill's height is
        // reserved under the page instead: 67pt =
        // gap 9.5 + pill 48 + gap 9.5, footer sits one
        // gap above the pill, field gradient paints
        // the strip (Patch 434 window-anchored, no
        // card). The scroll margin above is then
        // root-only, so pushed scroll pages don't get
        // the room twice. Tab roots keep Patch 435's
        // float-over-content, no reserve, card stays
        // gone. No pill, no margin at a root.
        // Patch 570 (#10): the pushed-page reserve is no
        // longer pill-only. The bar persists on pushed
        // pages, so `pushedBottomReserve` (bar footprint
        // + one gap, plus the pill stack when up) is
        // reserved under every pushed page — the Patch
        // 437 mechanism, generalized. Roots reserve
        // nothing and keep floating under the glass.
        // Patch 733: the shell owns scroll clearance
        // once (see `scrollBottomClearance` above) —
        // this replaces the return-pill-only margin
        // and every per-page `bottomClearance`
        // padding. The environment mirror carries the
        // same value for conditional stand-downs.
        .contentMargins(.bottom, scrollBottomClearance, for: .scrollContent)
        .environment(\.platonScrollBottomClearance, scrollBottomClearance)
        // Patch 595/600: NO bottom padding on the
        // TabView or on a tab root — ancestor padding
        // never reached the pushed page inside a tab's
        // stack (the Patch 436/570/595 lesson, Dec 28
        // Start-button clip). The reserve is an
        // environment value set in `tabPages`; each
        // pushed fixed footer pads itself by it.
        // Patch 575: horizontal swipe switches tabs at a
        // tab ROOT (Michael: swipe for tabs, not dates —
        // the Nutrition/Hydration day swipe is removed;
        // chevrons/day-jump still change dates). Root-only
        // gate: a pushed page keeps edge swipe-back, a
        // selecting tab keeps its checks, and the keyboard
        // keeps its field. Inner horizontal owners stand
        // it down per touch (Design.swift).
        .platonTabSwipe(
            selection: $selection,
            isEnabled: !selectedTabPushed
                && !selectingTabs.contains(selection)
                && !keyboardVisible
        )
        // Patch 272 (ghost round 3): opaque field behind the
        // whole TabView, so no tab page area is ever
        // transparent to the window or another tab during a
        // switch/push. Pages paint their own field over it;
        // this is the floor.
        .background(PlatonField())
        // Patch 412: opaque status-bar backdrop. Tab-root
        // headers live inside their scroll views (Patch 402
        // pinned only the workout preview), so scrolling a
        // tab root slid its title under the clock/battery —
        // Dec 21 video launch frame: "Nutrition" doubled
        // over 7:32, "Today" over the battery. This strip
        // covers the status-bar area only; content clips
        // under it instead of showing through. Sheets/covers
        // present above this view and are untouched.
        // Patch 414: the strip was solid `PlatonColor.bg`
        // (the gradient's MID stop), so it read as a dark
        // block over the lighter field top + glows (Dec 21
        // 7:58 PM screenshot). It now paints the top slice
        // of the SAME full-height `PlatonField` every tab
        // sits on — field sized to the whole window, top
        // safe-area slice clipped — so gradient and glows
        // continue seamlessly across the seam, light/dark.
        .overlay(alignment: .top) {
            GeometryReader { geo in
                PlatonField(expandsIntoSafeArea: false)
                    .frame(
                        width: geo.size.width,
                        height: geo.size.height
                            + geo.safeAreaInsets.top
                            + geo.safeAreaInsets.bottom
                    )
                    .frame(
                        width: geo.size.width,
                        height: geo.safeAreaInsets.top,
                        alignment: .top
                    )
                    .clipped()
                    .ignoresSafeArea(edges: .top)
            }
            .allowsHitTesting(false)
        }
        .tint(PlatonColor.volt)
        // Patch 206 (F164): the ONE global text ink — every
        // Text without an explicit color renders in the navy
        // `text` token instead of system black/white, so tabs
        // cannot mix two inks inside one card. Explicit
        // muted/faint/accent inks still win locally.
        .foregroundStyle(PlatonColor.text)
        // Patch 52: the system tab bar rendered as an empty ghost
        // capsule under the custom bar despite `.toolbar(.hidden,
        // for: .tabBar)` alone, so it is hidden through every
        // SwiftUI API that governs it — here, and again on each
        // tab's own root view above (toolbar visibility resolves
        // per navigation context, and DashboardView owns a
        // NavigationStack, so the TabView-level modifier alone
        // did not suppress it). `toolbarVisibility` needs iOS 18
        // and the project targets iOS 17, so it goes through the
        // availability-gated helper below (Patch 53).
        .toolbar(.hidden, for: .tabBar)
        // Patch 567 (Apple handling #2): one root handler —
        // prefilled numeric fields select-all on focus.
        .platonSelectAllNumericOnFocus()
        .hideTabBarVisibilityIfAvailable()
        .toolbarBackground(.hidden, for: .tabBar)
    }

    private var lifecycleContent: some View {
        tabContent
        .onAppear {
            _ = ensureProfile(in: modelContext, existing: profiles)
            alignMesocycleAnchors()
            // Patch 80: re-assert the weigh-in reminder from the
            // stored values, so the pending request survives
            // restarts. Never prompts from here.
            Task { await WeighInReminderService.reassertFromStoredValues() }
            // Patch 517: the drink catalogue warm-up no longer
            // runs at launch. It loads ~130k rows under the
            // single SQLite lock and retains them for the
            // session, so a launch that never opens Hydration
            // paid the lock contention (food search/barcode
            // queue behind it) and the memory for nothing.
            // It now starts on first Hydration selection
            // (below) — still ahead of the Add Beverage
            // picker in normal use, and the picker awaits the
            // same in-flight load if opened immediately.
            // Results are identical; only the timing moves.
        }
        // Patch 574.1: the profile query can land after
        // the root's onAppear (cold launch, store still
        // opening), and onAppear never runs again — the
        // 574 alignment then never happened and Sunday
        // still read Week 2. Re-run when profiles arrive
        // or an anchor/week-start changes; aligned is a
        // no-op, so this cannot loop.
        .onChange(of: profiles.count) { _, _ in
            alignMesocycleAnchors()
        }
        .onChange(of: profiles.first?.mesocycleStartDate) { _, _ in
            alignMesocycleAnchors()
        }
        .onChange(of: profiles.first?.weekStart) { _, _ in
            alignMesocycleAnchors()
        }
        .onChange(of: selection) { _, newSelection in
            // Patch 614: the undo pill belongs to the page
            // the delete happened on — switching tabs ends
            // its window instead of carrying it along
            // (Dec 28 video). Grace logic lives in the
            // centre (`dismissForNavigation`).
            PlatonUndoCenter.shared.dismissForNavigation()
            if newSelection == 0 {
                DrinkCatalogueCache.warmUp()
            }
        }
        // Patch 614: same for push/pop in any tab — the
        // pill must not follow into Add beverage (or
        // anywhere else). `tabPushed` is the per-tab
        // pushed-ness every root already reports; a
        // root re-appearing and re-writing its own
        // unchanged slot leaves the array equal, so
        // onChange does not fire for that.
        .onChange(of: tabPushed) { _, _ in
            PlatonUndoCenter.shared.dismissForNavigation()
        }
        // Patch 80: tapping the weigh-in reminder notification
        // selects the Dashboard tab (tag 2). A cold launch already
        // lands there by default; this covers foregrounding from
        // the background, where the last tab would otherwise stay.
        .onReceive(NotificationCenter.default.publisher(for: .platonWeighInReminderOpened)) { _ in
            selectTab(2)
        }
        // Patch 119 (P1): the check-in flow's "Review food logs"
        // posts this after dismissing itself; select the
        // Nutrition tab (tag 1) on receipt.
        .onReceive(NotificationCenter.default.publisher(for: .platonOpenNutritionTab)) { _ in
            selectTab(1)
        }
        // Patch 284: the check-in flow's visual prompt posts
        // this after dismissing itself; select Progress
        // (tag 4) — ProgressView pushes Progress Entries.
        .onReceive(NotificationCenter.default.publisher(for: .platonOpenProgressPhotos)) { _ in
            selectTab(4)
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonOpenWorkoutTab)) { _ in
            selectTab(3)
        }
        // Patch 575: multi-select state per tab, for the
        // tab-swipe gate above.
        .onReceive(NotificationCenter.default.publisher(for: .platonSelectionModeChanged)) { note in
            guard let tag = note.object as? Int,
                  let active = note.userInfo?["active"] as? Bool else { return }
            if active {
                selectingTabs.insert(tag)
            } else {
                selectingTabs.remove(tag)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
            // Patch 614: starting to type also ends the
            // undo window, so the pill never sits over
            // the keyboard (Dec 28 video). Covered
            // deletes happen keyboard-down, and the
            // centre's grace covers a delete whose own
            // editor dismissal shuffles the keyboard.
            PlatonUndoCenter.shared.dismissForNavigation()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
    }

    private var presentationContent: some View {
        lifecycleContent
        // Patch 304.3: CSV import lives at the root. The
        // cover is outside the Settings navigation stack;
        // closing it returns to Export exactly as left.
        .onReceive(NotificationCenter.default.publisher(for: .platonOpenCSVImport)) { _ in
            // Patch 556: native cover slide; the opaque
            // PlatonSheet inside keeps Progress from bleeding
            // through while it rises.
            showCSVImport = true
        }
        .fullScreenCover(isPresented: $showCSVImport) {
            PlatonSheet {
                ExportView(importHost: true)
            }
            .presentationBackground(PlatonColor.bg)
        }
        // Patch 354: return-bar live workout, presented from
        // the root so no tab switch or schedule flash comes
        // first. The snapshot seeds the live view exactly as
        // WorkoutView's resume did (name/date/accessory from
        // the snapshot, reviewed session resolved at tap);
        // the snapshot's own exercises stand in as the
        // template baseline, since the snapshot wins seeding
        // and a fresh workout's marker rewrites on any edit.
        // Dismiss (back or Finish) selects the Workout tab,
        // matching the old landing, and ends the rest Live
        // Activity like WorkoutView's cover handlers did.
        .fullScreenCover(isPresented: $showReturnWorkout, onDismiss: {
            // Snapshot/session clear only after dismissal, so
            // the cover content never blanks mid-dismiss.
            returnWorkoutSnapshot = nil
            returnReviewedSession = nil
            RestLiveActivity.end()
            selectTab(3)
        }) {
            if let snapshot = returnWorkoutSnapshot {
                LiveWorkoutView(
                    workoutName: snapshot.workoutName,
                    date: returnReviewedSession?.date ?? snapshot.date,
                    existingSession: returnReviewedSession,
                    profile: profiles.first,
                    templateExercises: snapshot.exercises,
                    resumeSnapshot: snapshot,
                    isAccessory: snapshot.isAccessory,
                    // Patch 505: the snapshot's weekday is
                    // its originating program day, so the
                    // save-scope ask appears on resume even
                    // under a day-only name override.
                    programWeekday: snapshot.isAccessory
                        ? nil
                        : Calendar.current.component(.weekday, from: snapshot.date)
                )
                .presentationBackground(PlatonColor.sheetBg)
                // Patch 733: cover sits over the tab
                // pill — shell scroll clearance resets
                // at this presentation boundary.
                .platonPresentedBottomClearanceReset()
            }
        }
        .platonInstantTransition(value: showReturnWorkout)
        .background(PlatonOpaqueNavigationConfigurator())
        .platonInstantTransition(value: showCSVImport) // Patch 324
        // Patch 525: export share host at the root, the
        // Patch 304.3 import-host pattern (see
        // ExportShareHostModifier below).
        .modifier(ExportShareHostModifier())
        // Patch 80: re-assert on every foreground return, matching
        // the Dashboard's greeting re-check. Never prompts.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await WeighInReminderService.reassertFromStoredValues() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonSaveFailed)) { _ in
            Self.presentSaveFailureAlert()
        }
        .onReceive(NotificationCenter.default.publisher(for: .platonBlobQuarantined)) { _ in
            Self.presentQuarantineAlert()
        }
        // Patch 270: discarding from the return bar confirms
        // first (reference discard-sheet flow: Continue /
        // Discard), naming what is lost. Patch 728: on an
        // overlay dialog host with the scoped accent tint
        // — tinting this whole chain would re-tint the
        // app under it.
        .overlay {
            Color.clear.platonDialogHost()
                .tint(PlatonColor.accent)
                .alert("Discard this workout?", isPresented: $showDiscardWorkoutConfirm) {
                    Button("Continue workout", role: .cancel) {}
                    Button("Discard", role: .destructive) { inProgressWorkoutJSON = "" }
                } message: {
                    Text("Any progress you've made will be permanently erased.")
                }
        }
    }

    var body: some View {
        presentationContent
        // Patch 736 (HIG option B): soft scroll-edge fade
        // in the CONTENT only, ending one `gap` above the
        // tab pill (the `undoPillBottomOffset` line, so it
        // rises with the return pill exactly as the undo
        // pill does). Rows dissolve into the field before
        // the pill instead of being sliced by it; the pill
        // itself stays 100% opaque (352/562/579 ghost
        // history — translucency is not retried). This
        // overlay changes no clearance: roots/pushed pages
        // keep their full bottom reserve and the fade
        // composes with it. Hidden while the keyboard is
        // up (the pill pins under the keys; a field strip
        // must never paint over them) and dropped entirely
        // under Reduce Transparency, inside the component.
        // Sheets/covers present above this shell and are
        // unaffected. Pointer-events none.
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                // Also stands down while a tab is
                // multi-selecting: the selection action
                // bar floats in this same strip and must
                // never be washed by the fade.
                if !keyboardVisible && selectingTabs.isEmpty {
                    PlatonScrollEdgeFade(edge: .bottom)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: .bottom)
                        // Patch 740: strip ends AT the pill
                        // top, not one gap above it — ending
                        // a gap higher put the strip over a
                        // resting last row and washed it
                        // (see scrollEdgeFadeHeightBottom).
                        .padding(
                            .bottom,
                            geo.safeAreaInsets.bottom
                                + undoPillBottomOffset
                                - PlatonLayout.gap)
                }
            }
            .allowsHitTesting(false)
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
            // Patch 570 (#10): the floating bar persists on
            // pushed pages, the way Apple's does — tabs
            // switch from anywhere and re-tapping the
            // selected tab pops it to its root (Patch 562,
            // now reachable). Clearance is the footer
            // reserve above (`pushedBottomReserve`, read
            // by each pushed footer itself since Patch
            // 600), not the bar leaving. Sheets and
            // full-screen covers present
            // above this overlay, so they are unaffected.
            // Patch 370: return bar sits one uniform `gap`
            // above the tab bar (reserve above matches).
            VStack(spacing: PlatonLayout.gap) {
                // Patch 270: return-to-workout bar above the
                // floating tab bar on every tab, root or
                // pushed (Patch 570: it stacks over the bar
                // in both, never alone at the bottom).
                if let info = returnBarInfo {
                    ReturnToWorkoutBar(info: info, onReturn: returnToWorkout) {
                        showDiscardWorkoutConfirm = true
                    }
                }
                PlatonFloatingTabBar(selection: $selection)
            }
            // Patch 271 (ghost round 2): the reserve change
            // when pushed-ness flips mid-push/pop (or the
            // return bar appears) must not animate — an
            // implicit animation here shifts every tab's
            // scroll content while the navigation transition
            // is sliding, which reads as a double-image ghost.
            // The tab bar's own selection spring is value-scoped
            // inside the bar and unaffected.
            .transaction { $0.animation = nil }
            // Patch 435: float at the safe-area bottom
            // (above the home indicator), where the inset
            // used to place the bar, without reserving
            // any content height for it at a root.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, geo.safeAreaInsets.bottom)
            }
            // Patch 557 (Apple-feel #2): ONLY this chrome pins
            // to the physical bottom, under the keyboard like
            // Apple's tab bar. The tab CONTENT below no longer
            // ignores the keyboard safe area, so scroll views
            // inset and focused fields auto-scroll natively.
            // Inside the pinned overlay the geometry's bottom
            // inset is the home indicator only, keyboard or not.
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // Patch 533: the undo pill floats in its own overlay
        // above the tab bar / return pill stack (offset math
        // in `undoPillBottomOffset`), NOT inside that stack:
        // the stack's Patch 271 nil-animation transaction
        // would cut the pill's slide-in, and the settled
        // stack stays byte-untouched. Sheets and covers
        // present above this overlay, so in-sheet deletes
        // are not covered (see PlatonUndoCenter).
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                PlatonUndoPill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, geo.safeAreaInsets.bottom + undoPillBottomOffset)
            }
            // Patch 557: undo chrome pins with the tab bar,
            // under the keyboard (see the overlay above).
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // Patch 428: field behind the WHOLE inset region too.
        // The return pill + tab bar live in the safe-area
        // inset, outside the TabView frame the Patch 272
        // field paints, so that strip showed the bare window
        // colour — a solid dark block with a hard seam where
        // content clipped (Dec 21 11:38 PM screenshot: "the
        // card is still too big… only the size of the pill").
        // Painting the same field here, outside the inset,
        // makes the strip gradient-continuous with the page:
        // no card, just the pill floating over the field.
        .background(PlatonField())
        // Patch 557 (Apple-feel #2): NO keyboard safe-area
        // ignore on the whole subtree. Patch 91.6 put one here
        // to pin the floating bar under the keyboard, but it
        // also stripped the keyboard inset from every tab and
        // pushed page: scroll views never auto-inset and low
        // fields needed a manual scroll. The bar, return pill,
        // and undo pill now pin themselves (the two overlays
        // above); content gets the system's keyboard inset,
        // auto-scroll to the focused field, and bottom
        // footers that ride the keyboard — the same behavior
        // sheets always had. Look at rest is unchanged: with
        // no keyboard open every value here is identical.
    }
    /// Patch 272 (ghost round 3), kept by Patch 556: tab
    /// CONTENT switches instantly, never cross-fades — that
    /// is also what Apple's own tab bar does. The floating
    /// bar's selection spring put the selection change in an
    /// animated transaction and the TabView content rode it:
    /// both tab titles semi-transparent mid-switch in the
    /// Dec 16 video. Setting selection inside a nil-animation
    /// transaction cuts the content; the bar's pill still
    /// slides via its value-scoped animation (Patch 556).
    /// Patch 295: the checked-save failure message, visible
    /// over sheets and full-screen covers (where the drafts
    /// it protects actually are). Callers keep their drafts —
    /// platonSaveChecked rolled the change back and they do
    /// not dismiss — this only makes the failure seen.
    /// Patch 565: a non-modal window banner, not an alert.
    private static func presentSaveFailureAlert() {
        // Patch 565 (Apple-feel #10): no modal alert. The
        // failure is a non-modal banner in the key window
        // (above sheets/covers, same reach as the old
        // topmost-controller alert), auto-dismissing, with
        // the page behind it live so retry is one tap.
        PlatonFeedback.showSaveFailureBanner(
            message: "Couldn't save — your last change was undone. What you entered is still here; please try again."
        )
    }

    /// Patch 572: the quarantine alert, native and modal,
    /// presented from the topmost controller so it lands
    /// ABOVE any open sheet/cover instead of under it.
    /// If another alert is already up it waits and retries
    /// — this message is never dropped, and never stacks
    /// a second alert on the first.
    private static func presentQuarantineAlert(attempt: Int = 0) {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController
        else { return }
        while let presented = top.presentedViewController {
            top = presented
        }
        if top is UIAlertController {
            guard attempt < 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                presentQuarantineAlert(attempt: attempt + 1)
            }
            return
        }
        let alert = UIAlertController(
            title: "Saved data protected",
            message: BlobQuarantine.userMessage,
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        top.present(alert, animated: true)
    }

    /// Patch 574/574.1: align a stored mesocycle anchor
    /// to the profile's week-start day (see
    /// mesocycleAlignedStartDate). A Sunday anchor under
    /// a Monday week start flipped the ramp week on
    /// Sunday rest day, before the Mon–Sun training week
    /// had finished (Michael, Dec 27, 2026). Idempotent:
    /// an aligned anchor is untouched.
    private func alignMesocycleAnchors() {
        var changed = false
        for profile in profiles {
            guard let start = profile.mesocycleStartDate else { continue }
            // Patch 574.2: explicit type so this call never
            // joins a type-check timeout cascade.
            let aligned: Date = mesocycleAlignedStartDate(start, weekStart: profile.weekStart)
            if aligned != Calendar.current.startOfDay(for: start) {
                profile.mesocycleStartDate = aligned
                changed = true
            }
        }
        if changed {
            modelContext.platonSaveChecked()
        }
    }

    private func selectTab(_ tag: Int) {
        var transaction = Transaction()
        transaction.animation = nil
        // Patch 344: no disablesAnimations — it froze UIKit
        // transitions mid-flight (offset/squeezed pages).
        withTransaction(transaction) { selection = tag }
    }

    /// Patch 354: tap on the return bar goes STRAIGHT into
    /// the workout — decode the snapshot and present the
    /// root live cover in the same tap, no tab switch, no
    /// delay, no notification round-trip through the
    /// schedule. A snapshot taken in Review resolves its
    /// recorded session here so it reopens as Review; the
    /// fetch runs only on tap. Corrupt/empty storage falls
    /// back to the Workout tab, where there is nothing to
    /// resume. Patch 522: resolution is by the session's
    /// stable identity (`resolveReviewedSession`, shared
    /// with WorkoutView's resume) — date + name alone
    /// could reopen the OTHER same-name session that day
    /// and Finish would write these edits into it. An
    /// unresolvable snapshot (session gone, or a pre-522
    /// snapshot with a same-name twin) resumes as a fresh
    /// workout instead: edits survive, neither recorded
    /// session is overwritten.
    private func returnToWorkout() {
        // Patch 355: the snapshot was pre-decoded when the
        // bar rendered (see `returnBarInfo`); only decode
        // here if the cache somehow lags the stored JSON.
        let cached = returnBarCache.json == inProgressWorkoutJSON ? returnBarCache.snapshot : nil
        guard let snapshot = cached ?? decodeInProgressSnapshot(from: inProgressWorkoutJSON) else {
            selectTab(3)
            return
        }
        if snapshot.reviewedSessionDate != nil {
            let sessions = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
            returnReviewedSession = snapshot.resolveReviewedSession(in: sessions)
            // Patch 522: durable identity before the
            // Review opens (adoption inside
            // `resolveReviewedSession`, or first
            // assignment for a pre-522 record), so the
            // snapshot this Review writes names this
            // exact session.
            if let session = returnReviewedSession {
                if session.sessionUUID == nil {
                    session.ensureSessionUUID()
                }
                modelContext.platonSaveChecked()
            }
        } else {
            returnReviewedSession = nil
        }
        // Patch 556: native cover slide, like every other
        // presentation now.
        returnWorkoutSnapshot = snapshot
        showReturnWorkout = true
    }
}

/// Patch 525: root-level export share host, the Patch
/// 304.3 import-host pattern applied to the share sheet.
/// ExportView posts `.platonOpenExportShare` with an
/// `ExportShareRequest`; this modifier presents a clear
/// root-level presenter above every tab's navigation stack
/// presents the activity controller directly, so
/// the share sheet's presentation/dismissal (and the
/// Save to Files picker inside it) has no
/// Dashboard -> Settings -> Export stack to unwind.
/// Dec 25, 2026 video: presenting from inside the pushed
/// Export page put the Dashboard behind the share sheet
/// and stranded `dashboardPath` (tab bar gone after).
/// The cover is clear, so the Export page stays visible
/// behind the share sheet exactly as before; closing
/// the cover returns to Export untouched. ExportView's
/// completion (isExporting reset, Downloaded marking,
/// temp-file cleanup) runs in the cover's `onDismiss`,
/// after every dismissal transition has finished — no
/// state churn inside a transition (Patch 304.1).
/// A modifier with its own state, so MainTabView's body
/// chain gains one line, not another cover + handlers
/// (Patch 514.1 type-check family).
private struct ExportShareHostModifier: ViewModifier {
    // Patch 691.2: STATELESS. 691/691.1 kept @State request /
    // @StateObject presenter here; changing that state
    // re-evaluated the whole TabView and reset the Dashboard
    // navigation stack (Simulator: Export popped to
    // Dashboard before the sheet, gear dead after). The
    // presenter lives outside SwiftUI as a singleton, so
    // receiving the notification changes no view state.
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .platonOpenExportShare)) { note in
                guard let incoming = note.object as? ExportShareRequest else { return }
                ExportSharePresenter.shared.present(incoming)
            }
    }
}

/// Patch 691.1 direct root presenter, 691.2 singleton:
/// settled-presenter checks, brief retries, identity proof,
/// 4s watchdog, Cancel via request flag. No cover, no
/// SwiftUI state, nothing opaque.
@MainActor
private final class ExportSharePresenter {
    static let shared = ExportSharePresenter()
    private var activeRequest: ExportShareRequest?
    private var didFinish = false
    private var didPresentSheet = false
    private var activityController: UIActivityViewController?

    func present(_ request: ExportShareRequest) {
        guard activeRequest == nil else {
            request.onComplete(.failedToPresent)
            return
        }
        activeRequest = request
        didFinish = false
        didPresentSheet = false
        activityController = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, !self.didPresentSheet else { return }
            self.finish(request, request.isCancelled ? .cancelled : .failedToPresent)
        }
        attempt(request, remaining: 16)
    }

    private func attempt(_ request: ExportShareRequest, remaining: Int) {
        guard !didFinish, !didPresentSheet else { return }
        if request.isCancelled { finish(request, .cancelled); return }
        guard remaining > 0 else { finish(request, .failedToPresent); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.didFinish, !self.didPresentSheet else { return }
            if request.isCancelled { self.finish(request, .cancelled); return }
            guard let presenter = Self.topPresentedViewController(),
                  presenter.view.window != nil,
                  !presenter.isBeingPresented,
                  !presenter.isBeingDismissed,
                  presenter.transitionCoordinator == nil,
                  presenter.presentedViewController == nil else {
                self.attempt(request, remaining: remaining - 1)
                return
            }
            let controller = self.activityController ?? self.makeActivityController(request)
            self.activityController = controller
            presenter.present(controller, animated: true) { [weak self] in
                guard let self else { return }
                if self.didFinish || request.isCancelled {
                    controller.dismiss(animated: false)
                    self.finish(request, .cancelled)
                    return
                }
                if presenter.presentedViewController === controller {
                    self.didPresentSheet = true
                } else {
                    self.attempt(request, remaining: remaining - 1)
                }
            }
        }
    }

    private func makeActivityController(_ request: ExportShareRequest) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: request.urls, applicationActivities: nil)
        controller.setValue(request.subject, forKey: "subject")
        controller.completionWithItemsHandler = { [weak self, weak controller] _, completed, _, error in
            let outcome = ExportShareRequest.Outcome.finished(
                completed: completed && error == nil)
            Task { @MainActor in
                guard let self else { return }
                if let coordinator = controller?.transitionCoordinator {
                    coordinator.animate(alongsideTransition: nil) { _ in
                        Task { @MainActor in self.finish(request, outcome) }
                    }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        self.finish(request, outcome)
                    }
                }
            }
        }
        return controller
    }

    private func finish(_ request: ExportShareRequest,
                        _ outcome: ExportShareRequest.Outcome) {
        guard !didFinish, activeRequest === request else { return }
        didFinish = true
        activeRequest = nil
        activityController = nil
        request.onComplete(outcome)
    }

    private static func topPresentedViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController
        else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}

/// Patch 270: lightweight mirror of the in-progress snapshot
/// for the return bar (name, start, exercise progress only).
private struct ReturnBarInfo: Decodable {
    var workoutName: String
    var startTime: Date
    var exercises: [Exercise]
    struct Exercise: Decodable { var sets: [Set] }
    struct Set: Decodable { var isComplete: Bool }
    // Patch 276: exercises, matching the live header count
    // (user veto of the set count). Done = has sets and
    // every set complete, same rule as the header.
    var doneExercises: Int {
        exercises.filter { !$0.sets.isEmpty && $0.sets.allSatisfy(\.isComplete) }.count
    }
    var totalExercises: Int { exercises.count }
}

/// Patch 270: decoded-info cache keyed by exact stored JSON
/// (reference box, filling it in render publishes nothing).
private final class ReturnBarCache {
    var json: String?
    var info: ReturnBarInfo?
    /// Patch 355: full snapshot pre-decoded alongside `info`
    /// (same JSON key), so returning is decode-free at tap.
    var snapshot: InProgressWorkoutSnapshot?
}

/// Patch 270: the floating return-to-workout bar, modeled on
/// the reference ActiveWorkoutBar flow: pinned above the tab
/// bar on every tab while a workout is in progress, elapsed
/// duration ticking, exercise-progress fill along the bottom,
/// tap returns straight into the live workout, trash asks
/// before discarding. Isolated child view so the 1s elapsed
/// tick re-renders only this bar (238 lesson).
private struct ReturnToWorkoutBar: View {
    var info: ReturnBarInfo
    var onReturn: () -> Void
    var onDiscard: () -> Void

    var body: some View {
        // Patch 427: single-line pill, exactly its content
        // (user: "size of the pill, nothing less or more").
        // The 413 two-line version stretched to its 230pt
        // text cap and truncated the workout name anyway
        // (Dec 21 screenshot), so the name goes and elapsed
        // + progress ride the one line. 44pt trash target
        // is the height floor (48pt capsule with padding).
        // Patch 433: Patch 432 removed that floor and the
        // pill went too tiny (Dec 21 11:51 PM: "the pill
        // is too tiny now, lol the actual pill. we fixed
        // the issue with the card") — size restored, the
        // card fix (428) stays.
        HStack(spacing: PlatonLayout.space2) {
            Button(action: onReturn) {
                HStack(spacing: PlatonLayout.space8) {
                    Image(systemName: "play.fill")
                        .platonFont(PlatonType.sub, weight: .semibold)
                    Text("Return to workout")
                        .platonFont(PlatonType.sub, weight: .bold)
                        .lineLimit(1)
                    TimelineView(.periodic(from: Date(), by: 1.0)) { context in
                        Text(elapsedText(now: context.date))
                            .monospacedDigit()
                    }
                    .platonFont(PlatonType.caption, weight: .semibold)
                    .opacity(0.85)
                    if info.totalExercises > 0 {
                        Text("\(info.doneExercises)/\(info.totalExercises)")
                            .platonFont(PlatonType.caption, weight: .semibold)
                            .opacity(0.85)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Return to \(info.workoutName), \(info.doneExercises) of \(info.totalExercises) exercise\(info.totalExercises == 1 ? "" : "s") done")
            Button(action: onDiscard) {
                Image(systemName: "trash")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Discard in-progress workout")
        }
        .foregroundStyle(PlatonColor.buttonInk)
        .padding(.leading, PlatonLayout.space14)
        .padding(.trailing, PlatonLayout.space2)
        .padding(.vertical, PlatonLayout.space2)
        .background(PlatonColor.volt, in: Capsule())
        .overlay(alignment: .bottom) {
            // Exercise-progress fill (reference progressWidth).
            if info.totalExercises > 0 {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: geo.size.width * CGFloat(info.doneExercises) / CGFloat(info.totalExercises), height: 3)
                }
                .frame(height: 3)
                .padding(.horizontal, PlatonLayout.space14)
                .padding(.bottom, PlatonLayout.space2)
            }
        }
        // Patch 428: no horizontal margin padding and a
        // tighter shadow — the capsule is exactly the pill,
        // nothing around it reads as a card.
        .shadow(color: .black.opacity(0.2), radius: 6, x: 0, y: 3)
    }

    private func elapsedText(now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(info.startTime)))
        // Patch 282 (W67/D41): hours once past 60m, never "125m".
        if total >= 3600 {
            return "\(total / 3600)h \(String(format: "%02d", (total % 3600) / 60))m"
        }
        return "\(total / 60)m \(String(format: "%02d", total % 60))s"
    }
}

/// Custom floating tab bar matching the reference `.tabbar`
/// CSS (L510–533, Patch 73, SH-01), tokenized Patch 206
/// (W7-31): width `min(398px, 100% − 40px)` (container
/// padding `margin`, so the bar edge aligns with the card
/// edge), bottom `gap` + safe area, `radiusL`, padding 6,
/// translucent `--tabbar-bg` fill over a backdrop blur, 1px
/// glass-line border, shadow `inset 0 1px 0 white 0.18,
/// 0 16px 40px black 0.5` (the bar's own documented recipe —
/// chrome, not card/menu/pop). Buttons are 46pt with
/// caption/semibold labels (`trackingCaption`) and 20×20
/// stroked outline glyphs (stroke 1.9; the 20pt box is the
/// reference glyph box, deliberately not `glyphIconButton`)
/// — the
/// grid and dumbbell use the reference's own SVG path data; the
/// fork-and-knife (user-preferred, Patch 56), line chart
/// (Patch 56), and droplet + inner highlight (Patch 56) keep
/// their established shapes at the reference size and stroke.
/// Inactive items use `muted` (Patch 206: comment corrected
/// to match the code); the active pill is a Capsule keeping
/// its sampled fill. Selection animates on
/// `PlatonMotion.spring`. Tapping a button only sets the
/// selection — no other behaviour.
private struct PlatonFloatingTabBar: View {
    @Binding var selection: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Patch 562: Reduce Transparency makes the bar opaque
    // again, exactly as Patch 438 shipped it.
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var pillNamespace
    /// Patch 570 (#10): press-and-slide state. The bar's
    /// width (for finger-x → tab), where the press started,
    /// what was selected then, and whether the slide ever
    /// crossed into another tab (a slide away and back is
    /// not a re-tap).
    @State private var barWidth: CGFloat = 0
    @State private var slideStartTag: Int?
    @State private var slideStartSelection: Int?
    @State private var slideStartTime: Date?
    @State private var slideCrossed = false

    private enum TabIcon {
        case droplet
        case forkKnife
        case grid
        case dumbbell
        case lineChart
    }

    private struct TabItem {
        let tag: Int
        let label: String
        let icon: TabIcon
    }

    private let items: [TabItem] = [
        TabItem(tag: 0, label: "Hydration", icon: .droplet),
        TabItem(tag: 1, label: "Nutrition", icon: .forkKnife),
        TabItem(tag: 2, label: "Dashboard", icon: .grid),
        TabItem(tag: 3, label: "Workout", icon: .dumbbell),
        TabItem(tag: 4, label: "Progress", icon: .lineChart),
    ]

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(spacing: 0) {
            ForEach(items, id: \.tag) { item in
                tabItemView(item, isDark: isDark)
            }
        }
        .padding(PlatonLayout.space6)
        // Patch 570 (#10): press-and-slide across the tabs,
        // the system tab bar's gesture — press, slide, and
        // the selection (pill, tick, content) follows the
        // finger tab to tab; release leaves it where the
        // finger is. A plain tap behaves as before (other
        // tab switches, selected tab re-taps to root/top),
        // and sliding away and back never counts as a
        // re-tap. One gesture owns the whole bar, so no
        // button release can fire after a slide. VoiceOver
        // keeps per-tab buttons via accessibility actions
        // on each item (see `tabItemView`).
        .contentShape(Rectangle())
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { barWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, width in
                        barWidth = width
                    }
            }
        }
        .gesture(slideGesture)
        // One rounded-rect background + one border + one shadow:
        // the translucent tabbar-bg tint over a backdrop-blur
        // material (SwiftUI has no blur(28px) saturate(1.8)
        // equivalent — the material's own blur/saturation
        // applies; rendered glass read is device-only). The
        // tint sits directly behind the content with the
        // material behind it, so the field blurs through the
        // tint (0.88 since Patch 579 — at 0.55 scrolling row
        // text garbled through the bar, Dec 27 video).
        // Patch 562 (Apple-feel #7): system glass under the
        // settled `tabbarBg` tint (regular material below
        // iOS 26), like Apple's own tab bar — same shape,
        // border, shadow, pill, and labels at rest. This
        // deliberately revisits Patches 352/438, which made
        // the bar opaque because the old ultraThin blur
        // ghosted scrolling rows through it (Dec 22 video);
        // the system glass/regular material is the stronger
        // blur Apple ships, and Reduce Transparency restores
        // the exact opaque 438 bar. Patch 579: the Dec 27
        // video showed row text garbling through at the
        // 0.55 tint, so the tint is 0.88 now — glass edge
        // kept, text no longer readable through it. Phone
        // check owed (Release): scroll so rows pass under
        // the bar — blurred field is right, doubled/dimmed
        // text is the 438 ghost and the named revert.
        .platonTabBarBackground(reduceTransparency: reduceTransparency)
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusL, style: .continuous)
                .stroke(PlatonFloatingTabBarStyle.borderColor(isDark: isDark), lineWidth: 1)
        )
        .shadow(color: PlatonFloatingTabBarStyle.shadowColor(isDark: isDark), radius: 40, x: 0, y: 16)
        // The `.tabbar` inset highlight, as on `PlatonCard`: a
        // 1pt top-edge line in white 0.18, inset by the
        // `radiusL` corner radius so it spans the straight top
        // edge.
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: PlatonLayout.radius1, style: .continuous)
                .fill(Color.white.opacity(0.18))
                .frame(height: 1)
                .padding(.horizontal, PlatonLayout.radiusL)
        }
        .frame(maxWidth: 398)
        .frame(maxWidth: .infinity)
        // Patch 206 (W7-31): `margin` container padding so the
        // bar edge aligns with the card edge (was 16, sitting
        // 4pt outside it); selection rides the shared spring.
        .padding(.horizontal, PlatonLayout.margin)
        .padding(.bottom, PlatonLayout.gap)
        // Patch 556: the pill slides to the tapped tab on the
        // shared spring (matched geometry in tabButton);
        // tab content still cuts, like Apple's tab bar.
        // Value-scoped to this bar, so nothing outside it
        // animates. Reduce Motion cuts.
        .animation(PlatonMotion.spring(reduceMotion: reduceMotion), value: selection)
        // Patch 566 (Apple-feel #13): changing tab ticks
        // like a selection change (the segment rule);
        // re-tapping the selected tab changes nothing and
        // stays silent.
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Patch 570 (#10): the tab under a finger x in the
    /// bar's local coordinates (padding included, clamped
    /// to the end tabs past either edge).
    private func tag(atX x: CGFloat) -> Int {
        guard barWidth > 0, !items.isEmpty else { return selection }
        let inner = barWidth - PlatonLayout.space6 * 2
        let slot = inner / CGFloat(items.count)
        guard slot > 0 else { return selection }
        let index = Int((x - PlatonLayout.space6) / slot)
        return items[min(max(index, 0), items.count - 1)].tag
    }

    /// Switch tabs with the Patch 272 content cut; the pill
    /// slides via the bar's value-scoped spring (Patch
    /// 556) and the tick rides `sensoryFeedback` (Patch
    /// 566), once per tab crossed.
    private func select(_ tag: Int) {
        guard tag != selection else { return }
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) { selection = tag }
    }

    /// Tap semantics for VoiceOver activation (the touch
    /// path is `slideGesture`): re-tapping the selected
    /// tab pops it to its root / scrolls its root to the
    /// top (Patch 562); another tab switches.
    private func activate(_ item: TabItem) {
        if item.tag == selection {
            NotificationCenter.default.post(
                name: .platonTabRetapped, object: item.tag)
        } else {
            select(item.tag)
        }
    }

    private var slideGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let tag = tag(atX: value.location.x)
                if slideStartTag == nil {
                    slideStartTag = tag
                    slideStartSelection = selection
                    slideStartTime = value.time
                    slideCrossed = false
                } else if tag != slideStartTag {
                    slideCrossed = true
                }
                select(tag)
            }
            .onEnded { value in
                let startTag = slideStartTag
                let startSelection = slideStartSelection
                let crossed = slideCrossed
                let duration = slideStartTime.map {
                    value.time.timeIntervalSince($0)
                } ?? 1
                slideStartTag = nil
                slideStartSelection = nil
                slideStartTime = nil
                slideCrossed = false
                // A re-tap is a quick tap that never left
                // the selected tab. Anything else already
                // selected on the way through.
                guard !crossed,
                      let startTag, startTag == startSelection,
                      duration < 0.5,
                      abs(value.translation.width) < 20,
                      abs(value.translation.height) < 20
                else { return }
                NotificationCenter.default.post(
                    name: .platonTabRetapped, object: startTag)
            }
    }

    private func tabItemView(_ item: TabItem, isDark: Bool) -> some View {
        let isSelected = selection == item.tag
        let color = isSelected
            ? PlatonColor.volt
            : PlatonColor.muted
        return
            VStack(spacing: PlatonLayout.space2) {
                tabIcon(item.icon, color: color)
                Text(item.label)
                    // Patch 206 (W7-31): caption (11) with
                    // `trackingCaption` — was micro (10), the
                    // smallest text in the app, below the chip
                    // size.
                    // Patch 560: tighter cap than body text —
                    // the floating bar must not grow over
                    // the content clearance below it.
                    .platonFont(PlatonType.caption, weight: .semibold, maxScale: 1.4)
                    .tracking(PlatonType.trackingCaption)
                    .lineLimit(1)
                    // Large-text safety net only: at the default
                    // size the label already fits, so shrinking
                    // must never be the default-size fit
                    // mechanism.
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.top, PlatonLayout.space5)
            .padding(.horizontal, PlatonLayout.space2)
            .padding(.bottom, PlatonLayout.space4)
            // Patch 206 (F219): the active pill is pill-shaped,
            // so it is a Capsule — the old radius-20 literal
            // had no token and squared the pill's ends.
            // Patch 556: one pill, matched across buttons, so
            // it slides instead of cutting. Same fill, same
            // frame at rest.
            .background {
                if isSelected {
                    Capsule()
                        .fill(PlatonFloatingTabBarStyle.activePillColor(isDark: isDark))
                        .matchedGeometryEffect(id: "tabPill", in: pillNamespace)
                }
            }
            .contentShape(Capsule())
        // Patch 570 (#10): touch is the bar's slide gesture;
        // VoiceOver still gets one button per tab.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { activate(item) }
    }

    @ViewBuilder
    private func tabIcon(_ icon: TabIcon, color: Color) -> some View {
        // All five glyphs are stroked outlines at the reference
        // 1.9pt, round caps/joins, in a 20×20 box (CSS governs
        // over the 21px SVG attributes).
        let style = StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
        switch icon {
        case .droplet:
            DropletOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .forkKnife:
            ForkKnifeOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .grid:
            GridOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .dumbbell:
            DumbbellShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        case .lineChart:
            LineChartOutlineShape()
                .stroke(color, style: style)
                .frame(width: 20, height: 20)
        }
    }
}

private extension View {
    /// Patch 562 (Apple-feel #7): the floating tab bar's
    /// background — system Liquid Glass tinted with the
    /// settled `tabbarBg` on iOS 26+, the same tint over a
    /// regular material below that, and the exact opaque
    /// Patch 438 `surfaceSolid` fill when Reduce
    /// Transparency is on (Apple's own bars go opaque then
    /// too). Shape is the bar's settled `radiusL` squircle
    /// in every branch; border/shadow/pill are untouched.
    @ViewBuilder
    func platonTabBarBackground(reduceTransparency: Bool) -> some View {
        // Patch 581 (ghost root): opaque always. The
        // 562 glass / 579 0.88 tint still let scrolling
        // row text ghost through the bar (Dec 27 10:12 PM
        // video, third failure of translucency here:
        // 352/438, 562, 579). The settled opaque
        // `surfaceSolid` fill keeps shape, border,
        // shadow, pill and labels identical at rest;
        // nothing behind the bar can double-draw.
        // `reduceTransparency` stays in the signature
        // for the call site; both states are opaque now.
        let shape = RoundedRectangle(
            cornerRadius: PlatonLayout.radiusL, style: .continuous)
        background(PlatonColor.surfaceSolid, in: shape)
    }

    /// Applies `.toolbarVisibility(.hidden, for: .tabBar)` only where it
    /// exists (iOS 18+). The project targets iOS 17, where the bare
    /// modifier is a compile error; below iOS 18 the `.toolbar(.hidden)`
    /// modifiers on the TabView and each tab root are the fallback.
    /// On the user's iOS 27 device the iOS 18 branch always runs.
    @ViewBuilder
    func hideTabBarVisibilityIfAvailable() -> some View {
        if #available(iOS 18.0, *) {
            toolbarVisibility(.hidden, for: .tabBar)
        } else {
            self
        }
    }
}
