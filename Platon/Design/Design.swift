import SwiftUI
import SwiftData
import UIKit
import CoreLocation
import TipKit

// MARK: - Type scale (body 14.7pt base, Patch 296 +5%)

/// Type roles (Patch 206, F171 — the one weight/tracking rule;
/// surfaces pick a ROLE, never a weight + hand-derived tracking):
/// - Row title / field label: `body` semibold, `trackingRow`.
/// - Row subline / helper text: `sub` medium, no tracking.
/// - Row meta (brand/serving/count/time): `footnote` medium.
/// - Error text: `sub` semibold. Entity title: `title2` bold.
/// - Typed input: `body` semibold (text, number, unit, search).
/// - Primary/secondary CTA: `body` bold; text action:
///   `sub` semibold; badge/chip: `caption` bold; segment:
///   `sub` semibold. No `.heavy` anywhere (Patch 326).
/// - Section header: `body` bold, `trackingSection`.
/// - Eyebrow: `footnote` bold, `trackingEyebrow` (see
///   `platonEyebrow()`).
/// - Card/dialog title: `title3` bold, `trackingCardTitle`.
/// - Page title: `title` bold, `trackingPageTitle`.
/// - Hero number: `hero` bold, `trackingHero`.
/// - Value: `trackingValue` at its size.
/// - Caption/badge: `caption` bold, `trackingCaption` when
///   uppercased.
/// Patch 293 (user, Dec 17, 2026): whole-app scale-down —
/// every size ~15% smaller (body 16→15, title 26→22,
/// hero 34→28); the app read crowded next to the
/// reference. Roles/tracking unchanged; margin 12 and
/// hitTarget 44 deliberately NOT scaled.
/// Tracking values are the em-derived constants the surfaces
/// already used (−0.01em at 16 = −0.16, etc.), named once here
/// so same-role labels cannot drift by hundredths.
enum PlatonType {
    // Patch 293.1 (user, Dec 17, 2026): second scale-down —
    // 293 still read crowded; clean/elegant app-wide.
    // Patch 296 (user, Dec 17, 2026): scaled down too much —
    // whole app back UP 5% total from the 293.1/293.3 scale
    // (type/padding/gaps/icons/thumbnails; body 14→14.7,
    // title 20→21, hero 25→26.5). Margin 12, hitTarget 44,
    // and the 293.3 continuous radii deliberately unchanged.
    /// Patch 573: the tab-root large title (Apple Mail /
    /// Settings scale, one step under Apple's 34 so it
    /// sits in Platón's locked scale; the ONLY new size —
    /// every other role is untouched). Patch 619: type is
    /// fully locked — iPhone Text Size never changes it.
    static let largeTitle: CGFloat = 32
    static let timer: CGFloat = 29.5
    static let hero: CGFloat = 26.5
    static let title: CGFloat = 21
    static let display: CGFloat = 19
    static let value: CGFloat = 18
    static let title2: CGFloat = 17
    static let title3: CGFloat = 16
    static let body: CGFloat = 14.7
    static let sub: CGFloat = 12.6
    /// Patch 733 (HIG layout, type floor): the locked
    /// scale stands and Dynamic Type stays removed
    /// (Patch 619, Michael's call) — the guardrail is
    /// a floor, not a resize. Nothing essential reads
    /// below `sub` (12.6): errors, instructions and
    /// anything needed to complete a task are `sub`
    /// semibold minimum. `footnote`/`caption`/`micro`
    /// are for badges, eyebrows and decorative meta
    /// only, and no essential text sits in `faint` at
    /// those sizes.
    static let footnote: CGFloat = 11
    static let caption: CGFloat = 10
    static let micro: CGFloat = 9
    /// Patch 282 (QA Section 4): launch-fallback mark only —
    /// named so no font literal survives outside the scale.
    static let launchMark: CGFloat = 56.5

    // Tracking per role (Patch 206, F171; see the role rule above).
    static let trackingEyebrow: CGFloat = 0.76
    static let trackingSection: CGFloat = -0.25
    static let trackingRow: CGFloat = -0.17
    static let trackingCardTitle: CGFloat = -0.38
    static let trackingValue: CGFloat = -0.42
    static let trackingPageTitle: CGFloat = -0.60
    /// Patch 573: large-title tracking (−0.025em at 32,
    /// Apple's large-title tightness at Platón's size).
    static let trackingLargeTitle: CGFloat = -0.80
    static let trackingHero: CGFloat = -0.71
    static let trackingCaption: CGFloat = 0.46

}

/// Patch 619 (user, Dec 28, 2026): type is FULLY LOCKED.
/// Patch 560 made Platón follow the iPhone Text Size
/// setting; Michael rejected that both ways — "remove it
/// I don't want it to change Even if the person has a
/// small or the big font I don't want the app to change
/// just because someone has a big font." So the one
/// shared mechanism always renders the locked Patch 296
/// role size, whatever Settings → Display & Brightness
/// → Text Size (or Accessibility → Larger Text) says.
/// `maxScale` stays in the signature only so the ~100
/// glyph call sites that pass it need no edit; it is
/// ignored. New text uses this, never a hand size.
struct PlatonScaledFont: ViewModifier {
    private let baseSize: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design
    private let monospacedDigit: Bool

    init(
        baseSize: CGFloat,
        weight: Font.Weight,
        design: Font.Design,
        monospacedDigit: Bool,
        maxScale: CGFloat?
    ) {
        self.baseSize = baseSize
        self.weight = weight
        self.design = design
        self.monospacedDigit = monospacedDigit
        _ = maxScale // Patch 619: locked type, ignored.
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: baseSize, weight: weight, design: design)
        return content.font(monospacedDigit ? font.monospacedDigit() : font)
    }
}

extension View {
    /// Patch 619: locked role font (see `PlatonScaledFont`).
    func platonFont(
        _ baseSize: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        monospacedDigit: Bool = false,
        maxScale: CGFloat? = nil
    ) -> some View {
        modifier(PlatonScaledFont(
            baseSize: baseSize,
            weight: weight,
            design: design,
            monospacedDigit: monospacedDigit,
            maxScale: maxScale
        ))
    }
}

// MARK: - Layout

enum PlatonLayout {
    // Patch 235 (user, Dec 14, 2026): side margin 20 → 12,
    // app felt crammed; noticeably roomier chosen.
    static let margin: CGFloat = 12
    /// Patch 538 (user, Dec 26, 2026): ONE sheet-header top
    /// clearance, app-wide. Sheet titles/headers sat 8-12pt
    /// below the grabber at the 12pt side margin, inside the
    /// sheet's big rounded corner — "Select exercise" read
    /// as about to clip the corner. Every sheet header (the
    /// shared `PlatonSheetTopBar`, the exercise picker/swap
    /// header, and the custom left-aligned sheet titles)
    /// now starts 20pt down, clear of the corner curve.
    /// Side margin stays 12 (locked, Patch 235).
    static let sheetHeaderTop: CGFloat = 20
    static let gap: CGFloat = 9.5
    /// Patch 573 (large titles, mockups B/C approved):
    /// the pinned bar zone above every tab root's large
    /// title — trailing controls live here at rest (the
    /// mockup's kebab row), and the small title + blurred
    /// background fade in here as the large title scrolls
    /// under it, Mail/Settings style. One 44pt row (the
    /// hit target every trailing control already uses) on
    /// all five tabs. This replaces Patch 300's fixed
    /// 46pt header zone: the large title is in the scroll
    /// content now, so the first card starts lower than
    /// the old shared line by the bar + title height —
    /// the approved trade-off, stated in the fix log.
    static let largeTitleBarHeight: CGFloat = 44
    /// Patch 573: scroll-content top inset on a tab root,
    /// so the large title rests one `gap` under the
    /// pinned bar. The safe-area inset is the scroll
    /// view's own; this is only bar + gap.
    static var tabRootTopInset: CGFloat {
        largeTitleBarHeight + gap
    }
    /// Patch 439: 82 → 106. Patch 435 floated the tab bar
    /// over full-height content (no reserved strip, no
    /// card), but this token was sized for the old layout
    /// where the bar's safe-area inset shrank the scroll
    /// viewport. The bar's top edge now sits 108.5pt
    /// above the safe-area bottom (34 home-indicator
    /// padding in the overlay + `gap` 9.5 + bar 65), and
    /// tab roots carry margin 12 + this token, so 82
    /// left every root's last row 24pt short — Dec 22
    /// 12:10 AM Workout (Exercise Library clipped) and
    /// 12:11 AM Progress (Check-ins clipped), no return
    /// pill involved. 12 + 106 = 118 = bar top + one
    /// `gap` of clear space. With the return pill the
    /// root scroll margin adds 57.5 (Patch 436) for
    /// 175.5, again one gap above the pill. Sheets and
    /// pushed pages using this token gain the same 24pt
    /// of scroll room; fixed footers are unaffected.
    static let bottomClearance: CGFloat = 106
    /// Patch 733 (HIG layout 1, clearance owner): the
    /// ONE bottom-clearance total every tab-window
    /// scroll surface rests at — `bottomClearance`
    /// (106, shell-owned scroll inset, MainTabView)
    /// + the page's own `margin` (12) bottom padding
    /// = 118 = pill top (108.5) + one `gap`. Pages
    /// carry margin only; the shell carries the 106.
    /// Never shrink this total (Patch 711: FRONT/flip
    /// trapped behind the pill when it shrank).
    static var tabPillClearance: CGFloat {
        bottomClearance + margin
    }
    /// Patch 733: the return-to-workout pill's extra
    /// stack above the tab pill — its 48pt height
    /// (44pt target + 2pt padding x2, Patch 433;
    /// literal because the height lives in
    /// MainTabView's overlay, not a layout token)
    /// + one `gap` = 57.5. Added by the same shell
    /// owner, root and pushed alike, so a pushed
    /// scroll page's last row clears the return
    /// pill too (before 733 only roots and fixed
    /// footers got this extra).
    static var returnPillExtra: CGFloat {
        48 + gap
    }
    /// Patch 736 (HIG color/material, Michael-approved
    /// option B): height of the soft scroll-edge fade
    /// (`PlatonScrollEdgeFade`) at the top (under the
    /// large-title / pushed-page bar) and bottom (above
    /// the tab pill). Content-only: the pill and bars
    /// stay 100% opaque (translucency ghosted in
    /// 352/562/579), and this token never shrinks or
    /// replaces `bottomClearance` — the fade composes
    /// with the 733 shell clearance reserve, it is not
    /// clearance. (Rebased onto 733: sits beside the
    /// clearance tokens it must not replace.)
    static let scrollEdgeFadeHeight: CGFloat = 52
    /// Patch 736: Increase Contrast shortens the fade.
    static let scrollEdgeFadeHeightHC: CGFloat = 32
    /// Patch 737: the BOTTOM fade is shorter than the top.
    /// The shell strip ends one `gap` above the pill
    /// (84pt above the safe-area bottom, no return pill),
    /// so a 52pt strip reached 136pt up — past the 118pt
    /// line a fully-scrolled last row rests on, washing
    /// resting content (Settings' RepDB attribution).
    /// 28pt tops out at 112pt, below that resting line
    /// (and below 175.5 with the return pill up: strip
    /// 141.5–169.5), so a resting last row is never in
    /// the strip; rows still dissolve over its last
    /// ~21pt while scrolling toward the pill. Clearance
    /// itself is untouched (733 shell-owned).
    // Patch 740: 28 -> 20, and the shell strip now ends
    // AT the pill top (MainTabView), not one gap above
    // it. 737's math mixed screen and safe-area
    // coordinates: the strip bottom sat on the resting
    // last row's bottom line, so its bottom 28pt washed
    // resting content (Sunday Rest, Settings'
    // attribution). A 20pt strip ending at the pill top
    // with a clear upper ramp (below) leaves a resting
    // row — bottom one gap above the pill — unwashed,
    // while rows scrolling behind the pill still
    // dissolve in its last stretch. Clearance untouched.
    static let scrollEdgeFadeHeightBottom: CGFloat = 20
    /// Patch 737: Increase Contrast bottom fade.
    /// Patch 740: 20 -> 14, same geometry as above.
    static let scrollEdgeFadeHeightBottomHC: CGFloat = 14
    /// Patch 575: extra scroll room a tab root carries
    /// while multi-selecting, so the last row can scroll
    /// clear of the floating selection action bar (its
    /// ~79pt height at the default text size, plus one
    /// `gap`, plus slack for larger text) instead of
    /// sitting trapped under it and the tab bar.
    /// Patch 579: 104 -> 119. Michael's Dec 27 9:05 PM
    /// video still showed the last row clipped under
    /// the selection bar + tab bar stack; the extra
    /// 15pt is one more `gap` and a half of scroll
    /// room, so the last row can rest fully clear.
    // Patch 587: 119 -> 145. The selection bar gained a
    // 44pt Done row (Done lives in the bar now, always
    // visible), so the last row needs the extra room to
    // scroll clear of it.
    static let selectionBarClearance: CGFloat = 145
    /// `--row-pad-v: 9px` (row-card vertical padding).
    static let rowPadV: CGFloat = 6.5
    /// `--gap-row: 8px` (row-card stack gap).
    static let gapRow: CGFloat = 8.5
    /// Patch 293.3 (user, Dec 17, 2026): app felt "blocky"
    /// after the 293/293.1 scale-downs also cut radii.
    /// Radii go back UP past the old set while type/padding
    /// stay at the 293.1 scale — proportionally much rounder,
    /// clean/elegant. Every RoundedRectangle also takes
    /// `style: .continuous` (squircle) app-wide.
    /// Row-card radius.
    static let radiusRow: CGFloat = 24
    /// Inner-tile / row / input radius (Patch 293.3: 13→18).
    static let radiusS: CGFloat = 18
    /// Patch 100 Delta 3 (beauty #5): the SMALL radius — the
    /// 10pt radius already used by small fields, chips, and
    /// tiles (unit pickers, calendar day cells, badges, the
    /// 34pt icon tile). Geometry-preserving: the nearest
    /// three-radii token (18) would turn these ~36pt-tall
    /// controls into near-capsules, so 10 stays a named
    /// token rather than a literal. Do not use it for
    /// cards — cards take `radiusL` / `radiusRow` /
    /// `radiusS`.
    static let radiusXS: CGFloat = 11
    /// Patch 100 (beauty #5, "three radii, no more"): the LARGE
    /// radius — the 28pt card radius already used by
    /// `PlatonCard` (and the floating tab bar). This names the
    /// existing value; it changes no geometry. `radiusRow`
    /// (24) and `radiusS` (18) are untouched — other files use
    /// them. The beauty file gives no numeric values, so no
    /// other literal was migrated: the 14/10/22 literals
    /// elsewhere in this file keep their values (see report).
    static let radiusL: CGFloat = 27
    /// Swipe-action button width (Patch 91.4): ONE width for every
    /// swipe-revealed action button in the app — the Hydration
    /// log-row Delete, the Hydration picker-row Delete, and the
    /// Nutrition Copy/Delete pair (whose `actionsWidth` is 2×
    /// this). Single source of truth; the live rows alias it
    /// locally; live rows pass their caller-supplied width.
    static let swipeActionWidth: CGFloat = 67
    /// Patch 534: full-swipe threshold — dragging a row this
    /// far (capped at 55% of the row width in the host) arms
    /// the full-swipe action with a haptic tick; releasing
    /// past it fires the action instead of settling open.
    /// One number app-wide, Mail/Reminders style.
    static let swipeFullThreshold: CGFloat = 180
    /// Icon-button circle diameter (Patch 91.9; 36→32 in
    /// Patch 293, hit frame stays 44): `--icon-btn: 36px` (v.126 L2580), the one 36px circle per context pair
    /// — `.meal-add`, `.hyd-add-btn`, `.nut-head-btn`,
    /// `.sheet-back`, `.favtoggle`, `.live-iconbtn` (group C,
    /// L2619–2628; `.nut-head-btn` L2691–2697; `.hyd-add-btn`
    /// L1154). Single source of truth for every circular
    /// icon/+ button; the reference glyph inside is 19px
    /// (plus/gear/copy SVGs, L3230/L3233/L3246/L3433).
    static let iconButtonSize: CGFloat = 31.5
    /// Patch 206 (F219): the two radii the surfaces already used
    /// as literals (12 ×85 sites, 16 ×37) — inner tiles/menus
    /// (`radiusM`) and menu/popover/option rows (`radiusMD`).
    /// Full radius set (Patch 293.3): `radiusXS` 11,
    /// `radiusM` 13, `radiusMD` 17, `radiusS` 18,
    /// `radiusRow` 24, `radiusL` 27 — all continuous
    /// (squircle) corners. Capsule-shaped elements use `Capsule()`,
    /// never a radius literal.
    static let radiusM: CGFloat = 13
    static let radiusMD: CGFloat = 17
    /// Patch 206 (F220): card-internal padding — the 14v/16h
    /// every card/row already used as literals. The 293/296
    /// scale passes shrank the horizontal to 11.5 while type
    /// came back up, so wording at the left edge of a
    /// pill/section read as touching it (user, Dec 20, 2026).
    /// Patch 375: cardPadH 11.5 → 15 (not 16: Dashboard week
    /// strip columns must stay ≥44 at 375pt wide). Vertical
    /// stays 9.5 — raising it grows every row/card and risks
    /// the one-window tabs; explicit 14/16 overrides
    /// elsewhere now sit in the same family.
    static let cardPadH: CGFloat = 15
    static let cardPadV: CGFloat = 9.5
    /// Patch 375 (user, Dec 20, 2026): section headers
    /// floated too far above their section (Cycle / Ramp up
    /// on Mesocycle). The 44pt centred row (Patch 314) stays
    /// — text-only and trailing-control headers keep one
    /// height — but the header tucks 6pt into the stack gap
    /// below it, so the title groups with its section:
    /// glyph-to-card ≈22.5 → ≈16.5pt, space above unchanged.
    static let sectionHeaderBottomTuck: CGFloat = -6
    /// Patch 206 (F221): glyph sizes per role — disclosure /
    /// pager chevrons, the glyph inside a 36pt icon-button
    /// circle, and the search magnifier (kept at its measured
    /// 18, named rather than rounded to 19).
    static let glyphChevron: CGFloat = 13.5
    static let glyphIconButton: CGFloat = 16
    static let glyphSearch: CGFloat = 14.7
    /// Patch 206 (F221): leading icon tiles — standard
    /// 34pt/`radiusM`/glyph 17, large 40pt/`radiusS`/glyph 18
    /// (Patch 293 scale-down from 40/20 and 46/21)
    /// (the `PlatonCardRow` tile). One of the two, never a
    /// third size.
    static let tileStandard: CGFloat = 31.5
    static let tileStandardGlyph: CGFloat = 16
    static let tileLarge: CGFloat = 38
    static let tileLargeGlyph: CGFloat = 17
    /// Patch 282 (QA Section 4): minimum hit target (HIG 44).
    /// Visual glyphs/circles may stay smaller (iconButtonSize
    /// 36 is the settled look); the tappable frame reaches 44.
    static let hitTarget: CGFloat = 44
    /// Patch 535: the soft circle behind an empty state's
    /// icon (the iOS 17 ContentUnavailableView pattern,
    /// Platón-styled). The compact form reuses `hitTarget`
    /// (44) as its diameter; the full form is 56.
    static let emptyStateIconCircle: CGFloat = 56
    /// Patch 326 (user, Dec 19, 2026): ONE single-line row-card
    /// height app-wide — a 44pt control (stepper circles,
    /// toggle hit frame, date field) plus `cardPadV` top and
    /// bottom. Text-only rows (Hard training ends) were ~39pt
    /// beside 63pt stepper rows on the Mesocycle page; every
    /// row card now floors at this height, multi-line content
    /// still grows past it. Pill controls floor at
    /// `hitTarget` (44) — buttons, inputs, unit/percent pills,
    /// segment track, floating action pill — one pill height.
    static let rowCardHeight: CGFloat = 63
    /// Patch 484 (user, Dec 23, 2026, mockup A): ONE hero-card
    /// height for the Nutrition and Hydration tabs, so flipping
    /// between them does not jump and Drinks starts exactly
    /// where Meals starts. Both heroes floor at this height
    /// via `PlatonCard(minHeight:)`; taller content (the
    /// back-to-today row, added equally on both tabs) still
    /// grows past it.
    /// Patch 626 (user, Dec 29, 2026): 250.5 -> 272. The
    /// Nutrition hero outgrew the old floor when the macro
    /// range lines landed (Patch 526): measured on his phone
    /// Dec 29, Nutrition's card is 272pt while Hydration's
    /// sat at the 250.5 floor, so flipping tabs visibly
    /// changed card shape. Michael: don't shrink Nutrition,
    /// make Hydration bigger to match. Raising the ONE shared
    /// token does exactly that — Nutrition's own content
    /// already fills 272, so it does not move; Hydration's
    /// bottle/stats area (sized from this token) grows the
    /// ~22pt, bottle unchanged (96x180) and still dead
    /// centre, stats centred either side. Applies on top of
    /// Patch 625's Hydration revert, so the final card is
    /// the pre-616 look at Nutrition's height.
    static let tabHeroCardHeight: CGFloat = 272
    /// Patch 282: pill/chip internal horizontal padding — the
    /// 14pt every pill already used, named once. Patch 375:
    /// restored to that 14 (scale passes had shrunk it to
    /// 10.5; wording sat too close to pill edges).
    static let pillPadH: CGFloat = 14
    /// Patch 282: compact table/row horizontal padding — the
    /// 10pt set tables and dense rows already used, named once
    /// (snapping to margin 12 would squeeze set columns).
    static let compactPadH: CGFloat = 7.5
    /// Patch 282: dialog secondary-button padding — the 11pt
    /// every dialog button already used, named once.
    static let dialogButtonPad: CGFloat = 9.5
    /// Patch 566 (Apple-feel #17): the value-named spacing
    /// scale. The audit counted 611 padding literals against
    /// 555 token uses, across 29 distinct values — 1-2pt
    /// drift nobody could see in code review, only on the
    /// phone. These tokens NAME the values the app already
    /// uses (space11 is the 11pt inset 120 sites already
    /// had); nothing snaps to an 8pt grid and no geometry
    /// moves. Semantic tokens above (margin, gap, cardPadH)
    /// keep their meaning where a site already uses them;
    /// a bare literal now reads as its value, so future
    /// drift is greppable and countable instead of silent.
    static let space1: CGFloat = 1
    static let space2: CGFloat = 2
    static let space3: CGFloat = 3
    static let space4: CGFloat = 4
    static let space5: CGFloat = 5
    static let space6: CGFloat = 6
    static let space7: CGFloat = 7
    static let space8: CGFloat = 8
    static let space9: CGFloat = 9
    static let space10: CGFloat = 10
    static let space11: CGFloat = 11
    static let space12: CGFloat = 12
    static let space13: CGFloat = 13
    static let space14: CGFloat = 14
    static let space15: CGFloat = 15
    /// Patch 566 (#17): the small radius literals, named
    /// the same way — hairline highlight (1), chart-bar
    /// corners (3/4/5). The card radius family above
    /// (radiusXS 11 ... radiusL 27) is untouched; these
    /// four values already existed as literals and keep
    /// their exact geometry.
    static let radius1: CGFloat = 1
    static let radius3: CGFloat = 3
    static let radius4: CGFloat = 4
    static let radius5: CGFloat = 5
}

/// Patch 100 (beauty #1, "one spring, everywhere"): the ONE
/// shared motion token. Every micro-interaction animation in
/// the app — sheet presentations, expanding days/meals,
/// toggles, the week strip, swipe settles — uses
/// `PlatonMotion.spring`. Do NOT invent a new curve or
/// duration for a single surface: if a motion genuinely needs
/// a different feel, that is a product decision for the whole
/// app, not a local literal. The launch-screen animation in
/// `PlatonApp.swift` is deliberately NOT migrated (it is a
/// one-shot intro, not a micro-interaction).
enum PlatonMotion {
    /// Patch 565 (Apple-feel #11): the shared tokens are
    /// Reduce-Motion aware at the source. Every
    /// `withAnimation(PlatonMotion.spring)` and
    /// `.animation(PlatonMotion.spring, value:)` site in the
    /// app — including the non-View callers (undo centre,
    /// closures) that cannot read the SwiftUI environment —
    /// cuts instead of travelling when Reduce Motion is on,
    /// the way Apple's own controls do. Reading
    /// `UIAccessibility.isReduceMotionEnabled` at access time
    /// (the Patch 559 swipe-settle precedent in this file)
    /// means toggling the setting mid-session is honoured on
    /// the next animation, no relaunch. Callers that already
    /// read the environment keep using `spring(reduceMotion:)`
    /// below; both paths agree.
    static var spring: Animation? {
        UIAccessibility.isReduceMotionEnabled
            ? nil
            : .spring(response: 0.35, dampingFraction: 0.8, blendDuration: 0)
    }
    /// Patch 519: press feedback is shorter than layout motion
    /// so a tap answers instantly and release settles fast.
    /// Patch 565: Reduce Motion cuts it too — the pressed
    /// dim/scale still shows, it just does not spring.
    /// Patch 593: disclosure height is critically damped.
    /// The shared 0.8 spring overshot card height, dragging
    /// rows below past final then back; scrolling during
    /// that settle doubled text (Dec 27 video). Apple
    /// disclosures settle once, no bounce on height.
    static var disclosure: Animation? {
        UIAccessibility.isReduceMotionEnabled
            ? nil
            : .spring(response: 0.32, dampingFraction: 1.0, blendDuration: 0)
    }
    static var press: Animation? {
        UIAccessibility.isReduceMotionEnabled
            ? nil
            : .spring(response: 0.18, dampingFraction: 0.9, blendDuration: 0)
    }
    /// Patch 519: Reduce Motion turns travel/bounce into a cut;
    /// callers that read the environment pass it here.
    static func spring(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : spring
    }
    // Patch 557 (Apple-feel #2): the old `keyboard` easeOut
    // token is deleted. Floating action pills track the
    // keyboard layout guide 1:1 (Patch 257 proved re-animating
    // each reported step only makes them lag and ghost), so
    // there is no keyboard curve to name — the system's own
    // keyboard animation is the motion.
}

/// Patch 566 (Apple-feel #13): ONE haptics centre. The
/// audit found one-shot generators created at the call site
/// (`UISelectionFeedbackGenerator().selectionChanged()`)
/// all over the app — unprepared, so the first tick could
/// land late or not at all, and no single place owned which
/// feel meant what. These generators live for the app's
/// lifetime and re-prepare after every fire, so the next
/// tick is ready the way Apple's own controls keep theirs.
/// The grammar: `selection` for a value/selection change
/// (segment, day, tab, expand, multi-select pick), `light`
/// for a physical confirmation (lift, delete landing,
/// Previous copy), `success`/`error` only for an outcome
/// the user waited on (sync, rest done, repeat meal).
/// Plain taps, navigation pushes, and row opens stay
/// silent, like Apple's apps. Main-thread only: every
/// caller is a UI action.
enum PlatonHaptics {
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    static func selection() {
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }
    static func light() {
        lightGenerator.impactOccurred()
        lightGenerator.prepare()
    }
    /// Camera shutter only (Patch 566 keeps the one medium
    /// in the app where Apple uses it too).
    static func medium() {
        mediumGenerator.impactOccurred()
        mediumGenerator.prepare()
    }
    static func success() {
        notificationGenerator.notificationOccurred(.success)
        notificationGenerator.prepare()
    }
    static func error() {
        notificationGenerator.notificationOccurred(.error)
        notificationGenerator.prepare()
    }
}

/// Patch 566 (Apple-feel #13): press feedback for the
/// tap-gesture rows that are not Buttons (a Button cannot
/// nest the star/add buttons those rows already carry).
/// The row dims to the ONE pressed opacity the moment the
/// finger lands, like a plain Apple row highlighting, and
/// the highlight clears as soon as the finger travels —
/// a scroll or swipe starting on the row never leaves it
/// dimmed. The tap itself stays the caller's
/// `onTapGesture`, so child-button precedence is exactly
/// as before; this modifier only paints the press.
private struct PlatonPressHighlightModifier: ViewModifier {
    var cornerRadius: CGFloat = PlatonLayout.radiusS
    @State private var isPressed = false

    func body(content: Content) -> some View {
        content
            // Patch 567 (#1): an opaque-fill wash, not the
            // Patch 566 opacity dim — dimming made the whole
            // row translucent, which is what smeared against
            // the field when a scroll started on the row.
            // The wash is instant on/off (Apple's highlight
            // has no spring), and clears past ~10pt of travel
            // so a scroll or swipe never leaves it behind.
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(PlatonColor.rowHighlight)
                    .opacity(isPressed ? 0.55 : 0)
                    .allowsHitTesting(false)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let travelled = max(
                            abs(value.translation.width),
                            abs(value.translation.height))
                        // Patch 575: write only on a real
                        // change — setting the same Bool on
                        // every drag event invalidated the
                        // row through a scroll that started
                        // on it, for no visual change.
                        let pressed = travelled < 10
                        if isPressed != pressed {
                            isPressed = pressed
                        }
                    }
                    .onEnded { _ in
                        if isPressed { isPressed = false }
                    }
            )
    }
}

extension View {
    /// Patch 566 (#13) / 567 (#1): see
    /// `PlatonPressHighlightModifier`. Pass the row's own
    /// corner radius so the wash matches its shape.
    func platonPressHighlight(cornerRadius: CGFloat = PlatonLayout.radiusS) -> some View {
        modifier(PlatonPressHighlightModifier(cornerRadius: cornerRadius))
    }

    /// Patch 567 (Apple handling #2): prefilled numbers
    /// select-all when the field takes focus, so typing
    /// replaces the old value instead of appending to it
    /// (portion "85" + typing 100 read 85100). One handler
    /// at the app root covers every numeric field — the
    /// shared inputs, set weight/reps, the weigh-in — by
    /// keyboard type, so no field opts in individually and
    /// text/search/name fields are untouched. The select
    /// lands on the next runloop, after the tap's own
    /// cursor placement, or the tap would undo it.
    func platonSelectAllNumericOnFocus() -> some View {
        onReceive(
            NotificationCenter.default.publisher(
                for: UITextField.textDidBeginEditingNotification)
        ) { note in
            guard let field = note.object as? UITextField,
                  let text = field.text, !text.isEmpty else { return }
            switch field.keyboardType {
            case .decimalPad, .numberPad, .numbersAndPunctuation, .phonePad:
                DispatchQueue.main.async { field.selectAll(nil) }
            default:
                break
            }
        }
    }
}

/// Patch 571 (Apple handling #17): Return advances to the
/// next field in a multi-field form, the way Apple's forms
/// chain Name -> Brand -> Amount. A form opts in once with
/// `platonReturnAdvances()` on its container: the shared
/// inputs inside read the environment and label Return
/// "Next" (an explicit label — Peloton Continue/Go, the
/// barcode Go — always wins), and the container's submit
/// handler moves first responder to the next field in
/// reading order inside the same view controller, or
/// resigns on the last field. Numeric pads have no Return,
/// so they are only ever the field Return lands ON (the
/// Patch 567 select-all then applies); single-field forms
/// never opt in and keep "Done".
private struct PlatonReturnAdvancesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var platonReturnAdvances: Bool {
        get { self[PlatonReturnAdvancesKey.self] }
        set { self[PlatonReturnAdvancesKey.self] = newValue }
    }
}

/// Patch 600: bottom clearance a pushed page's fixed
/// footer must reserve so it rests one `gap` above the
/// floating tab bar (plus the return pill stack when
/// up). MainTabView sets the value per tab from its
/// pushed-ness; the FOOTER reads it and pads itself.
/// The reserve used to be frame padding on an ancestor
/// of the tab's NavigationStack (Patch 436's
/// `.safeAreaPadding` on the TabView, Patch 570's
/// padding there, Patch 595's padding on each tab's
/// root view) — three falsifications of the same
/// shape: an ancestor's padding never shrinks the
/// pushed destination inside the stack, so the
/// preview's Start button stayed half-covered by the
/// bar. Padding the footer itself is true by
/// construction, wherever the footer sits. Default 0:
/// tab roots, sheets and covers presented from a root,
/// and standalone construction reserve nothing and
/// show no blank strip. Internal (not private, unlike
/// the key above) because MainTabView and the footer
/// surfaces live in other files.
struct PlatonPushedBottomReserveKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var platonPushedBottomReserve: CGFloat {
        get { self[PlatonPushedBottomReserveKey.self] }
        set { self[PlatonPushedBottomReserveKey.self] = newValue }
    }
}

/// Patch 600: apply the pushed-page bottom reserve
/// (above) as the footer's own bottom padding. Call
/// it after the footer's existing padding and before
/// its background, so the background paints the
/// reserved strip and the footer content rests one
/// `gap` above the floating bar. Reserve 0 (root,
/// sheet-from-root, keyboard up) adds nothing.
private struct PlatonPushedFooterClearanceModifier: ViewModifier {
    @Environment(\.platonPushedBottomReserve) private var reserve
    /// Patch 613: a clearance floor true by construction,
    /// for footers whose host is ALWAYS a pushed page under
    /// the floating tab bar. The Patch 600 environment
    /// chain (pushed-ness mirror → per-tab reserve →
    /// environment) still read 0 at the Preview / Edit-day
    /// footers on the phone (Dec 28 audit), so those two
    /// footers no longer depend on it alone: the floor
    /// holds even when the reserve arrives as 0, and
    /// `max` keeps the larger reserve (return-pill extra)
    /// when the environment does deliver it. Default 0:
    /// every other footer is behaviour-identical.
    var floor: CGFloat = 0

    func body(content: Content) -> some View {
        content.padding(.bottom, max(reserve, floor))
    }
}

extension View {
    /// Patch 600: see `PlatonPushedBottomReserveKey`.
    /// Patch 613: `floor` for always-pushed hosts (above).
    func platonPushedFooterClearance(floor: CGFloat = 0) -> some View {
        modifier(PlatonPushedFooterClearanceModifier(floor: floor))
    }
}

/// Patch 733 (HIG layout 1): the shell-owned scroll
/// bottom clearance, mirrored as an environment
/// value. MainTabView sets it once on the tab
/// content (`bottomClearance` 106, plus
/// `returnPillExtra` 57.5 while the return pill is
/// up) and applies the same value as the scroll
/// content margin there, so every descendant scroll
/// view in the tab window — roots and pushed pages
/// alike — gets its clearance from the shell, not
/// from per-page bottom math. The mirror exists
/// for the surfaces that must conditionally stand
/// the margin down (selection roots, pinned-footer
/// pages whose footer comes and goes): they read
/// this value and re-apply it as their own scroll
/// content margin only while their footer/selection
/// stack is absent. Default 0: sheets, covers and
/// standalone construction reserve nothing — a
/// presented surface sits over the tab pill and
/// needs margin only. `PlatonSheet` and
/// `platonPresentedBottomClearanceReset()` reset
/// both the margin and this mirror at the
/// presentation boundary, so a page pushed inside
/// a sheet never inherits the tab window's 106.
struct PlatonScrollBottomClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var platonScrollBottomClearance: CGFloat {
        get { self[PlatonScrollBottomClearanceKey.self] }
        set { self[PlatonScrollBottomClearanceKey.self] = newValue }
    }
}

extension View {
    /// Patch 733: presentation-boundary reset for
    /// the shell-owned scroll clearance (above).
    /// Apply at a sheet/cover root that does not go
    /// through `PlatonSheet` (which applies it
    /// itself): the presented hierarchy scrolls to
    /// its own bottom edge with margin only, no
    /// 106pt dead slab, and conditional surfaces
    /// inside read a 0 mirror. A page that is ALSO
    /// pushed in a tab stack (Add Food, Profile,
    /// Exercise detail) is untouched here — the
    /// reset lives at the presentation root, never
    /// on the dual-host page itself, so its pushed
    /// host still gets the shell clearance.
    func platonPresentedBottomClearanceReset() -> some View {
        contentMargins(.bottom, 0, for: .scrollContent)
            .environment(\.platonScrollBottomClearance, 0)
    }

    /// Patch 733: pinned-footer opt-out. A page
    /// whose fixed footer is pinned below its
    /// ScrollView (or in a bottom safe-area inset)
    /// already rests that footer clear of the tab
    /// pill via `platonPushedFooterClearance`, and
    /// its scroll viewport ends at the footer's top
    /// edge — the shell's 106 inside the scroll
    /// content would only add dead scroll room
    /// above the footer. This stands the shell
    /// margin down for that scroll view; the
    /// environment mirror stays set, so a footer
    /// that comes and goes can re-apply it
    /// conditionally instead of using this.
    func platonFooterOwnedBottomClearance() -> some View {
        contentMargins(.bottom, 0, for: .scrollContent)
    }
}

/// Patch 658: the one shared keyboard resign. The
/// exercise pick/swap search used to auto-focus on
/// open (Patch 567; Patch 683 opens it keyboard-
/// down like Add Food), but nothing ever resigned
/// the field behind the sheet — the day-name /
/// builder-name / routine-name / note field
/// (`PlatonTextInput` carries no `FocusState`, so
/// nothing in SwiftUI owned its focus). The search
/// field stole first responder, and when the sheet
/// dismissed UIKit handed it straight back to the
/// name field: the keyboard resurrected in the name
/// field after every exercise add. The fix is a
/// chain, both ends: resign BEFORE presenting a
/// picker/swap (so there is no first responder
/// behind the sheet to restore, whichever way the
/// sheet exits — pick, X, or drag), and resign
/// inside the browser's pick/swap tap before
/// `onSelect` dismisses (so the search keyboard
/// leaves with the sheet instead of being restored
/// onto the page behind). This is the
/// `sendAction(resignFirstResponder)` the accessory
/// editor's drag and the profile save/discard
/// already spelled out inline — now named once, so
/// every surface resigns the same way. No look
/// change. Patch 683: the chain stays — a search
/// the user tapped into, or a name field behind
/// the sheet, must still not resurrect.
enum PlatonKeyboard {
    static func resign() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
    }
}

/// Patch 659: reveal the exercise that was just added.
/// Every add used to land silently below the fold: the
/// picker dismissed and the page behind sat exactly where
/// it was, so the new row (and the Add button under it)
/// could be off-screen with nothing saying the add
/// worked. Now the add stages the new row's INSTANCE id
/// (the `ProgramExercise` / draft / recorded-row UUID —
/// never the library `exerciseId`, so a duplicate exercise
/// can never ring the wrong copy), and the reveal runs
/// from the sheet's `onDismiss` — after the slide, never
/// during it, so the page does not move under the
/// departing sheet. The accessory editor's inline list
/// has no sheet to dismiss, so it reveals after the
/// collapse has laid out instead (see
/// `revealStagedAfterLayout`).
///
/// The scroll target is the Add button where one sits in
/// the scroll content (the new row is directly above it,
/// so both come into view and the next add is one tap
/// away), the row itself where there is none (Preview —
/// its `+` is in the header and its footer is pinned).
/// A nil anchor scrolls the MINIMUM amount: a row/Add
/// button already fully visible does not move the page at
/// all, and one below the fold lands fully clear of the
/// pinned footer pills / tab pill, which sit outside the
/// scroll viewport. The ring is a brief accent stroke
/// over the row's own bounds — an overlay, so no layout
/// moves, the hold-drag height maths never sees it, and
/// at rest nothing looks different. Reduce Motion: the
/// shared spring is already nil then, so the scroll and
/// the ring cut instead of travelling — the page still
/// lands on the new row, instantly.
enum PlatonRevealAnchor: Hashable {
    /// One exercise row, by instance id. A distinct type
    /// from the hold-drag unit id (which reuses the first
    /// member's UUID): a new row that joined a superset
    /// group is still its own scroll target, not the
    /// group's first row.
    case row(UUID)
    /// The surface's Add-exercise button.
    case addButton
}

/// Patch 659: the staged reveal + brief highlight, shared
/// by Edit day, the +New builder, the accessory editor
/// and Preview so every add confirms the same way.
/// Main-thread only: every entry point is a UI action or
/// a sheet dismissal, and the timers hop back to the
/// main actor before touching `highlightedRowID` (the
/// `PlatonUndoCenter` shape).
final class PlatonNewRowReveal: ObservableObject {
    /// The row wearing the ring right now, if any.
    @Published private(set) var highlightedRowID: UUID?
    private var staged: (rowID: UUID, name: String)?
    private var clearTask: Task<Void, Never>?
    private var delayedTask: Task<Void, Never>?

    /// The staged row's id, if any — a host whose add can
    /// be undone before the reveal (live picker's toggle)
    /// checks the row still exists before revealing.
    var stagedRowID: UUID? { staged?.rowID }

    /// Stage a row that has ALREADY been added (and, on
    /// Edit day, already saved — a rolled-back add stages
    /// nothing). The reveal itself waits for dismissal.
    func stage(rowID: UUID, name: String) {
        staged = (rowID, name)
    }

    /// Drop a staged reveal without showing it — the
    /// accessory editor reopening its inline list inside
    /// the layout delay must not scroll under the list.
    func discardStaged() {
        staged = nil
        delayedTask?.cancel()
        delayedTask = nil
    }

    /// Run the staged reveal now (sheet `onDismiss`).
    /// Nothing staged — the picker was closed without
    /// picking, or the add was deduped/rolled back — is
    /// a no-op: no scroll, no ring, page untouched.
    func revealStaged(
        proxy: ScrollViewProxy?,
        target: PlatonRevealAnchor,
        isDragging: Bool
    ) {
        guard let staged else { return }
        self.staged = nil
        // VoiceOver hears the confirmation the ring gives
        // sighted users (Patch 565 grammar).
        PlatonFeedback.announce("\(staged.name) added.")
        clearTask?.cancel()
        let rowID = staged.rowID
        withAnimation(PlatonMotion.spring) {
            highlightedRowID = rowID
        }
        // Never fight a lifted hold-drag row or its scroll
        // freeze. Unreachable in practice (the picker was
        // up, or the inline list just collapsed — no finger
        // can be mid-drag), but the guard keeps the reveal
        // from ever moving the page under a drag.
        if !isDragging, let proxy {
            withAnimation(PlatonMotion.spring) {
                proxy.scrollTo(target)
            }
        }
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                // A newer add's ring is never cleared by an
                // older add's timer.
                guard let self, self.highlightedRowID == rowID else { return }
                withAnimation(PlatonMotion.spring) {
                    self.highlightedRowID = nil
                }
            }
        }
    }

    /// The accessory editor's inline list collapses in
    /// the same state change that appends the row, so the
    /// Add button's final position does not exist until
    /// that layout lands. Wait one short beat, then reveal
    /// exactly like a sheet dismissal. If the list was
    /// reopened (staged discarded) or a newer pick staged
    /// a different row meanwhile, this run does nothing —
    /// the newer pick's own delay reveals instead. A
    /// hold-drag cannot lift inside the delay (the lift
    /// itself needs a still 0.5s hold), so the
    /// `isDragging` read at pick time cannot go stale.
    func revealStagedAfterLayout(
        proxy: ScrollViewProxy?,
        target: PlatonRevealAnchor,
        isDragging: Bool,
        delayNanoseconds: UInt64 = 150_000_000
    ) {
        guard let stagedRowID = staged?.rowID else { return }
        delayedTask?.cancel()
        delayedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.staged?.rowID == stagedRowID else { return }
                self.revealStaged(
                    proxy: proxy, target: target, isDragging: isDragging)
            }
        }
    }
}

extension View {
    /// Patch 659: the brief accent ring on a just-added
    /// row. Overlay only — no layout, no hit area — and
    /// fully transparent at rest, so the row looks
    /// exactly as it did before the patch. The fade rides
    /// the shared spring, which is nil under Reduce
    /// Motion: the ring cuts in and out instead.
    func platonRevealHighlight(
        _ isHighlighted: Bool,
        cornerRadius: CGFloat = PlatonLayout.radiusRow
    ) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(PlatonColor.accent, lineWidth: 2)
                .opacity(isHighlighted ? 1 : 0)
                .animation(PlatonMotion.spring, value: isHighlighted)
                .allowsHitTesting(false)
        }
    }
}

enum PlatonReturnAdvance {
    /// Move focus from the current field to the next one
    /// below it (same row: the next one right), scoped to
    /// the current field's view controller so a sheet's
    /// form never jumps into the page behind it.
    static func advance() {
        guard let current = firstResponder() else { return }
        let scope = viewController(of: current)?.view ?? current.window
        guard let scope else { return }
        var fields: [UIView] = []
        collectFields(in: scope, into: &fields)
        let ordered = fields.sorted { a, b in
            let fa = a.convert(a.bounds, to: nil)
            let fb = b.convert(b.bounds, to: nil)
            // Same visual row (midY within half a field
            // height) reads left to right; otherwise top
            // to bottom.
            if abs(fa.midY - fb.midY) > 22 { return fa.midY < fb.midY }
            return fa.minX < fb.minX
        }
        guard let index = ordered.firstIndex(where: { $0 === current }),
              index + 1 < ordered.count else {
            current.resignFirstResponder()
            return
        }
        ordered[index + 1].becomeFirstResponder()
    }

    private static func firstResponder() -> UIView? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        for window in scenes.flatMap(\.windows) {
            if let found = firstResponder(in: window) { return found }
        }
        return nil
    }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let found = firstResponder(in: subview) { return found }
        }
        return nil
    }

    private static func viewController(of view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController {
                return controller
            }
            responder = current.next
        }
        return nil
    }

    private static func collectFields(in view: UIView, into fields: inout [UIView]) {
        if !view.isHidden, view.alpha > 0.01 {
            if let field = view as? UITextField, field.isEnabled {
                fields.append(field)
            } else if let textView = view as? UITextView, textView.isEditable {
                fields.append(textView)
            }
        }
        for subview in view.subviews {
            collectFields(in: subview, into: &fields)
        }
    }
}

extension View {
    /// Patch 571 (#17): mark a multi-field form container
    /// so Return reads "Next" and advances field to field
    /// (see `PlatonReturnAdvance`). Attach once, to the
    /// form's stack — never to a single-field surface.
    func platonReturnAdvances() -> some View {
        environment(\.platonReturnAdvances, true)
            .onSubmit { PlatonReturnAdvance.advance() }
    }
}

/// Patch 567 (Apple handling #1): the Button twin of
/// `platonPressHighlight` for rows that ARE buttons
/// (library/picker/food-search rows). Those rows kept
/// `.plain` since Patch 527 because the press-dim smeared
/// while scrolling; the opaque wash answers the touch-down
/// like an Apple row and the system clears `isPressed`
/// itself when the scroll takes the touch, so a scroll
/// starting on the row never leaves it highlighted.
struct PlatonRowHighlightStyle: ButtonStyle {
    var cornerRadius: CGFloat = PlatonLayout.radiusS
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(PlatonColor.rowHighlight)
                    .opacity(configuration.isPressed && isEnabled ? 0.55 : 0)
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
    }
}

/// Patch 567 (Apple handling #11): a stepper button that
/// repeats while held, accelerating, like Apple's native
/// steppers. A tap steps once (on release, inside the
/// row, exactly as the plain Buttons it replaces); holding
/// past ~0.4s starts repeating and the interval tightens
/// from 0.25s toward 0.05s, so weigh-in ±0.1, tape ±0.01,
/// rest ±15 and mesocycle weeks no longer take a tap per
/// step. The first step lands on touch-down, like a
/// native stepper; sliding off cancels the repeat. The
/// label is the caller's, unchanged; press
/// feedback matches `PlatonPressOpacityStyle`, and a
/// disabled stepper neither steps nor dims twice.
struct PlatonRepeatButton<Label: View>: View {
    var action: () -> Void
    /// False when the label already carries its own
    /// at-bound dim (the tape nudge), so it never dims twice.
    var dimsWhenDisabled: Bool = true
    /// Patch 730 (mockup panel 666), OPT-IN only — every
    /// existing caller keeps the Patch 567 touch-down step
    /// exactly. When true (the Edit-day stepper pill, which
    /// sits in a scrolling card list), the first step waits
    /// out a short scroll-intent window instead of landing
    /// on touch-down: a finger that travels past 10pt in
    /// that window is scrolling, so the step is cancelled
    /// and the press wash clears, the way
    /// `PlatonPressHighlightModifier` already treats travel.
    /// A tap released inside the window steps on release,
    /// like a plain Button; a hold steps when the window
    /// closes and then repeats on the SAME absolute
    /// schedule as before (first repeat ~0.4s after
    /// touch-down), so holding feels unchanged.
    var scrollIntentGuard: Bool = false
    /// Patch 730, opt-in: reports press on/off so a caller
    /// can paint its own press state (the stepper pill's
    /// segment wash). Nil everywhere else; the built-in
    /// pressed opacity above is unchanged either way.
    var onPressChange: ((Bool) -> Void)? = nil
    @ViewBuilder var label: () -> Label

    @Environment(\.isEnabled) private var isEnabled
    @State private var isPressed = false
    @State private var repeatTask: Task<Void, Never>?
    @State private var guardTask: Task<Void, Never>?
    /// Patch 567: the repeat task outlives the render that
    /// started it, and some actions close over a value
    /// (Edit-day sets/reps) that changes with every step.
    /// The task always calls the LATEST action the body
    /// handed over, never the stale first closure.
    /// Patch 730: the guarded-touch flags live in the same
    /// box for the same reason — the guard task reads and
    /// writes them after the render that scheduled it, and
    /// neither flag paints anything, so neither needs
    /// `@State` (writing them mid-scroll must not
    /// invalidate the row).
    @State private var latest = LatestAction()

    private final class LatestAction {
        var action: () -> Void = {}
        /// Patch 730: this touch already stepped (guarded
        /// mode), so release/slide-back never steps again.
        var hasStepped = false
        /// Patch 730: this touch read as a scroll (or slid
        /// off after stepping); nothing fires until the
        /// finger lifts and the flags reset.
        var touchCancelled = false
        /// Patch 730: latest enabled state, mirrored in
        /// `body` like `action`, so the guard task can
        /// honour a bound reached during its window.
        var isEnabled = true
        /// Patch 730: where the guarded touch started.
        /// A simultaneous drag in a scroll view normally
        /// still reports its end on lift, but if a touch
        /// is ever cancelled without an end report, the
        /// cancelled/stepped flags would block the next
        /// tap forever; a changed event whose start point
        /// moved is a NEW touch, so the flags reset.
        /// Same start point = same touch wandering back,
        /// which stays cancelled.
        var touchStart: CGPoint?
    }

    var body: some View {
        latest.action = action
        latest.isEnabled = isEnabled
        return label()
            .opacity(
                !isEnabled && dimsWhenDisabled
                    ? PlatonOpacity.disabled
                    : (isPressed && isEnabled ? PlatonOpacity.pressed : 1)
            )
            .animation(PlatonMotion.press, value: isPressed)
            .contentShape(Rectangle())
            // Simultaneous, so a scroll starting on the
            // stepper still scrolls: the travel check below
            // cancels the repeat as the page takes the touch.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled else { return }
                        if scrollIntentGuard {
                            guardedChanged(value)
                        } else {
                            let inside = abs(value.translation.width) < 44
                                && abs(value.translation.height) < 44
                            if inside, !isPressed {
                                setPressed(true)
                                latest.action()
                                startRepeating()
                            } else if !inside, isPressed {
                                setPressed(false)
                                stopRepeating()
                            }
                        }
                    }
                    .onEnded { value in
                        if scrollIntentGuard {
                            guardedEnded(value)
                        } else {
                            setPressed(false)
                            stopRepeating()
                        }
                    }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if isEnabled { latest.action() }
            }
            .onDisappear {
                // Patch 730: a guarded touch must not step
                // after its button leaves the screen.
                guardTask?.cancel()
                guardTask = nil
                latest.hasStepped = false
                latest.touchCancelled = false
                latest.touchStart = nil
                setPressed(false)
                stopRepeating()
            }
    }

    /// Patch 730: one place writes `isPressed`, so the
    /// opt-in press reporter can never drift from the
    /// built-in pressed opacity. Same-value writes are
    /// dropped (the Patch 575 rule: no invalidation for
    /// no visual change).
    private func setPressed(_ pressed: Bool) {
        guard isPressed != pressed else { return }
        isPressed = pressed
        onPressChange?(pressed)
    }

    /// Patch 730: guarded touch-down / travel. The press
    /// paints immediately (Apple highlight behaviour);
    /// only the STEP waits. Travel past 10pt before the
    /// step means the page is scrolling — cancel, clear
    /// the press, and stay cancelled until lift, even if
    /// the finger wanders back. After the step, the old
    /// 44pt slide-off bound ends the repeat, and sliding
    /// back in does not step again (the unguarded path
    /// keeps its Patch 567 slide-back behaviour).
    private func guardedChanged(_ value: DragGesture.Value) {
        let travelled = max(
            abs(value.translation.width),
            abs(value.translation.height))
        // Patch 730: a previous touch that never reported
        // its end (system cancellation) must not block
        // this one — a moved start point is a new touch.
        if !isPressed,
           latest.touchCancelled || latest.hasStepped,
           let start = latest.touchStart,
           hypot(value.startLocation.x - start.x,
                 value.startLocation.y - start.y) > 1 {
            latest.touchCancelled = false
            latest.hasStepped = false
            latest.touchStart = nil
        }
        if !isPressed, !latest.touchCancelled, !latest.hasStepped {
            // Touch-down. A first event that already
            // travelled is a flick-scroll that beat the
            // gesture to its first report — never a tap.
            latest.touchStart = value.startLocation
            if travelled > 10 {
                latest.touchCancelled = true
                return
            }
            setPressed(true)
            startGuardedFirstStep()
            return
        }
        guard isPressed else { return }
        if !latest.hasStepped {
            if travelled > 10 {
                latest.touchCancelled = true
                guardTask?.cancel()
                guardTask = nil
                setPressed(false)
            }
        } else if travelled >= 44 {
            latest.touchCancelled = true
            setPressed(false)
            stopRepeating()
        }
    }

    /// Patch 730: guarded release. A tap let go inside
    /// the window steps here, once; a hold already
    /// stepped when the window closed; a scroll (travel
    /// past 10pt, or a cancelled touch) steps never.
    private func guardedEnded(_ value: DragGesture.Value) {
        let travelled = max(
            abs(value.translation.width),
            abs(value.translation.height))
        guardTask?.cancel()
        guardTask = nil
        if isPressed, isEnabled, !latest.hasStepped,
           !latest.touchCancelled, travelled <= 10 {
            latest.hasStepped = true
            latest.action()
        }
        setPressed(false)
        stopRepeating()
        latest.hasStepped = false
        latest.touchCancelled = false
        latest.touchStart = nil
    }

    /// Patch 730: the scroll-intent window — about the
    /// system's own scroll touch delay. If the finger is
    /// still down and still (travel would have cancelled
    /// this task), step once, then repeat with the
    /// remaining delay so the first repeat lands ~0.4s
    /// after touch-down, exactly where Patch 567 put it.
    private func startGuardedFirstStep() {
        guardTask?.cancel()
        guardTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, latest.isEnabled,
                  !latest.touchCancelled, !latest.hasStepped
            else { return }
            latest.hasStepped = true
            latest.action()
            startRepeating(initialDelayMilliseconds: 240)
        }
    }

    private func startRepeating(initialDelayMilliseconds: Int = 400) {
        repeatTask?.cancel()
        repeatTask = Task { @MainActor in
            // Apple's repeat delay, then accelerating steps.
            try? await Task.sleep(for: .milliseconds(initialDelayMilliseconds))
            var interval = 250
            while !Task.isCancelled {
                latest.action()
                try? await Task.sleep(for: .milliseconds(interval))
                interval = max(50, interval * 3 / 4)
            }
        }
    }

    private func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}

/// Patch 571 (Apple handling #23): the ONE horizontal
/// rail. The four sideways rows (philosopher topic chips,
/// queued-food pills, target-muscle cards, exercise-detail
/// muscle tiles) each clipped hard at the margin with
/// their own snap rule — one snapped, three free-scrolled.
/// Now every rail bleeds to the container's edge, keeps
/// its first item on the margin via scroll-content
/// margins, lets the next item peek into the margin zone,
/// fades whichever edge still has content beyond it
/// (Apple's scroll-edge fade — no fade at rest on the
/// leading edge, none once the end is reached), and snaps
/// view-aligned, the one rule. At rest the first item sits
/// exactly where it sat before; only the travelling edge
/// treatment changes. `bleedLeading`/`bleedTrailing` are
/// how far the rail extends past its container's padding
/// on each side (the queued strip bleeds trailing only —
/// its leading edge sits beside the list icon, not the
/// screen edge).
struct PlatonHorizontalRail<Content: View>: View {
    var spacing: CGFloat = PlatonLayout.gapRow
    var bleedLeading: CGFloat = PlatonLayout.margin
    var bleedTrailing: CGFloat = PlatonLayout.margin
    var verticalPadding: CGFloat = 0
    @ViewBuilder var content: Content

    @State private var viewportWidth: CGFloat = 0
    @State private var contentFrame: CGRect = .zero
    @State private var hasMeasuredContent = false

    private static var coordinateSpace: String { "platonHorizontalRail" }

    /// Content hides beyond the leading edge only once the
    /// rail has actually scrolled.
    private var fadesLeading: Bool {
        hasMeasuredContent && contentFrame.minX < bleedLeading - 0.5
    }
    /// Content hides beyond the trailing edge until the
    /// last item is fully in.
    private var fadesTrailing: Bool {
        // `viewportWidth` is measured inside the negative
        // bleed padding, so the true viewport is wider by
        // both bleeds; the trailing rest edge sits one
        // trailing bleed inside it.
        hasMeasuredContent && viewportWidth > 0
            && contentFrame.maxX
                > viewportWidth + bleedLeading + 0.5
    }

    /// State writes only when a fade actually flips —
    /// the frame reports every scroll frame, and writing
    /// it through would re-render the rail's content for
    /// the whole scroll.
    private func updateContentFrame(_ frame: CGRect) {
        let leading = frame.minX < bleedLeading - 0.5
        let trailing = viewportWidth > 0
            && frame.maxX > viewportWidth + bleedLeading + 0.5
        if !hasMeasuredContent
            || leading != fadesLeading
            || trailing != fadesTrailing {
            contentFrame = frame
            hasMeasuredContent = true
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                content
            }
            .scrollTargetLayout()
            .padding(.vertical, verticalPadding)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            updateContentFrame(proxy.frame(
                                in: .named(Self.coordinateSpace)))
                        }
                        .onChange(of: proxy.frame(
                            in: .named(Self.coordinateSpace))) { _, frame in
                            updateContentFrame(frame)
                        }
                }
            }
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.leading, bleedLeading, for: .scrollContent)
        .contentMargins(.trailing, bleedTrailing, for: .scrollContent)
        // Patch 733: a horizontal rail never takes
        // the shell's vertical scroll clearance —
        // stated here so the rail's height cannot
        // grow by the tab window's 106pt.
        .contentMargins(.bottom, 0, for: .scrollContent)
        .coordinateSpace(name: Self.coordinateSpace)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewportWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in
                        viewportWidth = width
                    }
            }
        }
        .padding(.leading, -bleedLeading)
        .padding(.trailing, -bleedTrailing)
        .mask {
            GeometryReader { proxy in
                let fade: CGFloat = 28
                let width = max(proxy.size.width, 1)
                LinearGradient(
                    stops: [
                        .init(color: fadesLeading ? .clear : .black,
                              location: 0),
                        .init(color: .black,
                              location: min(fade / width, 0.5)),
                        .init(color: .black,
                              location: max(1 - fade / width, 0.5)),
                        .init(color: fadesTrailing ? .clear : .black,
                              location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
        .animation(PlatonMotion.spring, value: fadesLeading)
        .animation(PlatonMotion.spring, value: fadesTrailing)
    }
}

/// Patch 566 (Apple-feel #12): the ONE day-swipe, shared by
/// Hydration and Nutrition. Before this, Hydration's swipe
/// was threshold-only — the page sat still under the finger
/// and then cut to the next day — and Nutrition had no
/// day-swipe at all, so the same pager behaved two ways.
/// The unit tracks the finger with rubber-band damping (a
/// third of the travel, capped), resists harder toward a
/// step that cannot be reached (Hydration past today, the
/// Dashboard past this week), and commits on distance OR
/// on flick velocity (`predictedEndTranslation`), the way
/// Apple's paging surfaces decide. The step swaps while
/// the unit springs home, so the new day/week/month
/// arrives with the motion instead of cutting in. A
/// mostly-vertical drag is rejected for the whole gesture,
/// so page scroll is never fought; Reduce Motion keeps
/// the swipe but drops the tracking travel (the step
/// simply changes on release).
/// `canMove`/`onMove` take -1 (previous) / +1 (next); the
/// caller owns which steps exist and ticks ONCE when a
/// step actually lands (Patch 569: the tick moved into
/// each caller's shared step function, so the chevron and
/// the swipe tick identically and never twice).
/// Patch 569 (Apple handling #6): the unit is the WHOLE
/// page on Nutrition/Hydration (header + hero + meals/
/// drinks list track together — the list used to cut
/// while the hero slid), and the same gesture pages the
/// Dashboard week strip, the This/Last week charts, the
/// month view, the day-jump calendar, and the step-goal
/// day pager, which were chevron-only. Inner horizontal
/// owners inside a paging unit — a segment slide, a
/// swipe-row lock, a hold-drag lift, a chart scrub — post
/// `platonInnerHorizontalDragged` before this gesture's
/// 12pt start, and the pager stands down for that touch,
/// so a row swipe still belongs to the row (Mail) and a
/// scrub still belongs to the chart (Stocks).
extension Notification.Name {
    /// Patch 569 (#6): an inner horizontal drag inside a
    /// paging unit owns this touch; the pager stands down
    /// (see `PlatonDaySwipeModifier`). Patch 566's
    /// segment-only name is folded into this one.
    static let platonInnerHorizontalDragged = Notification.Name("platon.innerHorizontalDragged")
}

private struct PlatonDaySwipeModifier: ViewModifier {
    var canMove: (Int) -> Bool
    var onMove: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    /// Patch 569 (#6): last inner-horizontal-drag touch
    /// inside this unit (segment slide at 4pt, swipe-row
    /// lock at 6pt, hold-drag lift, chart scrub). Every
    /// inner owner starts before this gesture's 12pt, so
    /// the flag is set before the pager locks horizontal —
    /// the inner drag never also turns the page.
    @State private var innerDragAt: Date?
    /// Patch 575: this pager's own stand-down post (below)
    /// must not stand ITSELF down — the post carries this
    /// instance's identity and the receiver ignores it,
    /// while the enclosing tab swipe honours it.
    @State private var instanceID = UUID()
    /// nil = undecided, true = horizontal day-swipe,
    /// false = vertical scroll (rejected until release).
    @State private var horizontalLock: Bool?

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            // Patch 581: cancelled drag strands no offset.
            .onDisappear {
                horizontalLock = nil
                offset = 0
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .platonInnerHorizontalDragged)
            ) { note in
                // Patch 575: ignore this pager's own post.
                if (note.object as? UUID) != instanceID {
                    innerDragAt = Date()
                    // Patch 585: an inner owner posting
                    // after this pager already locked
                    // (a fast row swipe whose first
                    // sample jumps past both starts)
                    // still wins — unlock and rest.
                    if horizontalLock == true {
                        horizontalLock = false
                        offset = 0
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if let innerDragAt,
                           Date().timeIntervalSince(innerDragAt) < 0.6 {
                            horizontalLock = false
                            offset = 0
                            return
                        }
                        if horizontalLock == nil {
                            if abs(dx) > abs(dy) * 1.4 {
                                horizontalLock = true
                                // Patch 575: a contained card
                                // pager owns this touch — the
                                // enclosing tab swipe stands
                                // down, so paging the week
                                // strip never also switches
                                // tabs. Posted at this 12pt
                                // lock, before the tab
                                // swipe's 16pt start.
                                NotificationCenter.default.post(
                                    name: .platonInnerHorizontalDragged,
                                    object: instanceID)
                            } else if abs(dy) > abs(dx) {
                                horizontalLock = false
                            }
                        }
                        guard horizontalLock == true, !reduceMotion else { return }
                        let direction = dx < 0 ? 1 : -1
                        let damping: CGFloat = canMove(direction) ? 0.35 : 0.14
                        let travelled = min(abs(dx) * damping, 72)
                        offset = dx < 0 ? -travelled : travelled
                    }
                    .onEnded { value in
                        let wasHorizontal = horizontalLock == true
                        horizontalLock = nil
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let predicted = value.predictedEndTranslation.width
                        let commits = wasHorizontal
                            && abs(dx) > abs(dy) * 1.4
                            && (abs(dx) > 56
                                || (abs(dx) > 24 && abs(predicted) > 110))
                        if commits {
                            let direction = dx < 0 ? 1 : -1
                            if canMove(direction) {
                                // Patch 569 (#6): no tick
                                // here — the caller's step
                                // function ticks when the
                                // step lands, one tick for
                                // chevron and swipe alike.
                                onMove(direction)
                            }
                        }
                        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                            offset = 0
                        }
                    }
            )
    }
}

extension View {
    /// Patch 566 (#12): see `PlatonDaySwipeModifier`.
    func platonDaySwipe(
        canMove: @escaping (Int) -> Bool,
        onMove: @escaping (Int) -> Void
    ) -> some View {
        modifier(PlatonDaySwipeModifier(canMove: canMove, onMove: onMove))
    }
}

extension Notification.Name {
    /// Patch 575: a tab root entered or left multi-select
    /// (object = tab tag, userInfo["active"] = Bool). The
    /// tab swipe stands down on a selecting tab, so a
    /// sideways drag while checking rows can never switch
    /// tabs out from under the selection.
    static let platonSelectionModeChanged = Notification.Name(
        "platon.selectionModeChanged")
}

/// Patch 575 (Michael, Dec 27, 2026): "that swipe motion,
/// we should use that to switch between tabs... not
/// dates." The whole-page day swipe on Nutrition and
/// Hydration is gone (the day pager chevrons and day-jump
/// calendar still change dates); a horizontal swipe on a
/// tab ROOT now switches to the adjacent tab, in bar
/// order Hydration-Nutrition-Dashboard-Workout-Progress.
/// Mechanics are the day swipe's, stated once there:
/// the page tracks the finger damped (0.35 reachable /
/// 0.14 resisted at the end tabs, capped 72pt — the
/// adjacent tab is never pre-rendered translucent, the
/// opaque page tracks and then the tab cuts in, like
/// Apple's own tab switch), commit past 56pt or on a
/// flick (24pt + predicted 110), horizontal lock
/// dx > dy x 1.4 so vertical scroll is never fought,
/// Reduce Motion drops the travel and commits on
/// release. The tick is the tab bar's own selection
/// feedback (Patch 566), once, on the committed change;
/// the pill follows on its value-scoped spring (556).
/// Inner horizontal owners — swipe rows, segments,
/// slide-select rows, chart scrubs, hold-drag lifts,
/// and the contained card pagers that remain (Dashboard
/// week strip, Progress week/month cards, day-jump,
/// step-goal) — post `platonInnerHorizontalDragged`
/// before this gesture's 16pt start, and the tab swipe
/// stands down for that touch. `isEnabled` is the
/// caller's root gate: no tab swipe on a pushed page
/// (edge swipe-back owns horizontal there), while
/// multi-selecting, or with the keyboard up. Sheets,
/// covers, alerts, and menus present above this view
/// and never reach the gesture.
private struct PlatonTabSwipeModifier: ViewModifier {
    @Binding var selection: Int
    var isEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var innerDragAt: Date?
    /// nil = undecided, true = horizontal tab swipe,
    /// false = vertical scroll or an inner owner
    /// (rejected until release).
    @State private var horizontalLock: Bool?

    private func canMove(_ direction: Int) -> Bool {
        (0...4).contains(selection + direction)
    }

    func body(content: Content) -> some View {
        content
            // Patch 592: no offset travel. Sliding the old
            // page over a stationary field then cutting
            // read as ghost; swipe now cuts on release,
            // like Apple's tab bar (was Reduce Motion path).

            // Patch 581 (ghost root): a cancelled drag
            // (push, sheet, system gesture takeover)
            // never calls onEnded, stranding the page at
            // its dragged offset with the window showing
            // beside it. Any selection change, gate
            // closing, or disappearance zeroes it.
            .onChange(of: selection) { _, _ in
                horizontalLock = nil
                offset = 0
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled {
                    horizontalLock = nil
                    offset = 0
                }
            }
            .onDisappear {
                horizontalLock = nil
                offset = 0
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .platonInnerHorizontalDragged)
            ) { _ in
                innerDragAt = Date()
                // Patch 585 (row swipe moved the tab):
                // the stand-down was only checked
                // before this gesture locked, so a
                // fast row swipe — first sample past
                // the row's 6pt lock and this
                // gesture's 16pt start in one event —
                // locked the tab swipe first and the
                // row's post arrived too late to
                // matter. An inner owner posting at
                // any point in the touch now unlocks
                // the tab swipe and rests the page;
                // the row keeps the touch (Mail).
                if horizontalLock == true {
                    horizontalLock = false
                    offset = 0
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        guard isEnabled else {
                            horizontalLock = false
                            offset = 0
                            return
                        }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        // Patch 579: a swipe that locked
                        // horizontal early, then turned
                        // mostly vertical, is a scroll
                        // reclaiming the touch — unlock,
                        // spring the page back to rest,
                        // and stand down for this touch.
                        // Before, the lock held and the
                        // page stayed offset fighting the
                        // scroll (Dec 27 video).
                        if horizontalLock == true, abs(dy) > abs(dx) {
                            horizontalLock = false
                            withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                                offset = 0
                            }
                            return
                        }
                        if horizontalLock == nil {
                            if let innerDragAt,
                               Date().timeIntervalSince(innerDragAt) < 0.6 {
                                horizontalLock = false
                                return
                            }
                            // Patch 579: lock ratio
                            // 1.4 -> 2.0. A diagonal scroll
                            // (dx barely ahead of dy) must
                            // not claim the page; a real tab
                            // swipe is decisively sideways
                            // and still locks within the
                            // first 16-32pt. 2.5 was
                            // considered and rejected: at
                            // the 16pt start a natural swipe
                            // often carries ~8pt of vertical
                            // drift, and 2.5 would leave it
                            // undecided long enough to feel
                            // dead. Commit thresholds below
                            // are unchanged.
                            if abs(dx) > abs(dy) * 2.0 {
                                horizontalLock = true
                            } else if abs(dy) > abs(dx) {
                                horizontalLock = false
                            }
                        }
                        guard horizontalLock == true, !reduceMotion else { return }
                        let direction = dx < 0 ? 1 : -1
                        let damping: CGFloat = canMove(direction) ? 0.35 : 0.14
                        let travelled = min(abs(dx) * damping, 72)
                        offset = dx < 0 ? -travelled : travelled
                    }
                    .onEnded { value in
                        let wasHorizontal = horizontalLock == true
                        horizontalLock = nil
                        let dx = value.translation.width
                        let dy = value.translation.height
                        let predicted = value.predictedEndTranslation.width
                        let commits = isEnabled && wasHorizontal
                            && abs(dx) > abs(dy) * 1.4
                            && (abs(dx) > 56
                                || (abs(dx) > 24 && abs(predicted) > 110))
                        if commits {
                            let direction = dx < 0 ? 1 : -1
                            if canMove(direction) {
                                // Patch 575: content cuts
                                // (Patch 272/556); the bar's
                                // pill and tick ride the
                                // selection change itself.
                                // Patch 579: the offset zeroes
                                // in the SAME nil-animation
                                // transaction. Before, the new
                                // tab rendered at the old
                                // page's dragged offset and
                                // sprang back — a ghost slide
                                // on every committed swipe
                                // (Dec 27 video). The spring
                                // below is now only for a
                                // swipe that did not commit.
                                var transaction = Transaction()
                                transaction.animation = nil
                                withTransaction(transaction) {
                                    selection = selection + direction
                                    offset = 0
                                }
                                return
                            }
                        }
                        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                            offset = 0
                        }
                    }
            )
    }
}

extension View {
    /// Patch 575: see `PlatonTabSwipeModifier`. Attach
    /// once, at the tab container; `isEnabled` carries
    /// the root-only gate.
    func platonTabSwipe(selection: Binding<Int>, isEnabled: Bool) -> some View {
        modifier(PlatonTabSwipeModifier(selection: selection, isEnabled: isEnabled))
    }
}

/// Patch 569 (Apple handling #12): the ONE disclosure
/// behaviour for every second-tier expand/collapse —
/// Analysis sections, show-all rows, program cards, swap
/// sections, check-in history, and kin. Before this they
/// cut: the content teleported, the chevron swapped glyph
/// (down/up) instead of rotating, and nothing ticked,
/// while the first-tier cards (meals, drinks, Progress
/// summary) already sprang. Now every disclosure toggle
/// runs through here: one selection tick and the shared
/// spring (Reduce Motion cuts, via `PlatonMotion.spring`
/// reading the system setting), and the chevron is ONE
/// glyph rotating on that spring via
/// `platonDisclosureChevron` below — the caller keeps its
/// exact glyph size, weight, colour, and frame, so the
/// look at rest, collapsed and expanded, is unchanged.
/// `animated: false` is the one settled exception (the
/// wrap-up cards, Patch 315: a container spring overlapped
/// neighbouring cards mid-expand) — tick and chevron
/// rotation still run, the content still cuts.
enum PlatonDisclosure {
    static func toggle(animated: Bool = true, _ mutate: () -> Void) {
        PlatonHaptics.selection()
        if animated {
            withAnimation(PlatonMotion.disclosure) { mutate() }
        } else {
            mutate()
        }
    }
}

extension View {
    /// Patch 569 (#12): rotate this disclosure chevron on
    /// the shared spring instead of swapping its glyph.
    /// Apply to a single `chevron.down` image (collapsed
    /// down, expanded up), or pass
    /// `pointsRightWhenCollapsed` on a `chevron.right`
    /// image (collapsed right, expanded down — the program
    /// cards' settled endpoints). Font, colour, and frame
    /// stay the caller's, exactly as before.
    func platonDisclosureChevron(
        expanded: Bool,
        pointsRightWhenCollapsed: Bool = false
    ) -> some View {
        rotationEffect(.degrees(
            expanded ? (pointsRightWhenCollapsed ? 90 : 180) : 0))
            .animation(PlatonMotion.disclosure, value: expanded)
    }
}

/// Patch 566 (Apple-feel #14): dirty-guard for the
/// interactive swipe-back. A pushed page whose Back button
/// asks before discarding (Profile, Patch 524) could still
/// be swiped away from the left edge, silently dropping the
/// drafts the guard exists to protect — the audit's
/// profile swipe bypass. While `disabled` is true the
/// navigation controller's pop gesture is off, so the only
/// way out is the guarded Back/Discard path; it is restored
/// the moment the page is clean again and when the page
/// leaves the stack, so no other page inherits a dead
/// swipe. The probe view is invisible and hit-transparent,
/// like `PlatonOpaqueNavigationConfigurator`.
struct PlatonInteractivePopGuard: UIViewRepresentable {
    var disabled: Bool

    /// Patch 570 (#10): registry of guards currently
    /// holding a page. The tab bar now stays up on pushed
    /// pages, so re-tapping the selected tab (pop to root,
    /// Patch 562) is reachable from a guarded page and
    /// would discard exactly what the guard protects.
    /// Each guard registers while `disabled` and
    /// unregisters when clean or dismantled; the retap
    /// handlers refuse to pop while any guard holds.
    /// The registry is not per-tab: a guard holding in
    /// another tab also holds this tab's pop (the safe
    /// side — nothing is discarded; the back circle and
    /// swipe-back are unaffected).
    enum Center {
        private static let lock = NSLock()
        private static var activeTokens: Set<UUID> = []
        static var isActive: Bool {
            lock.lock(); defer { lock.unlock() }
            return !activeTokens.isEmpty
        }
        static func set(_ token: UUID, active: Bool) {
            lock.lock(); defer { lock.unlock() }
            if active { activeTokens.insert(token) }
            else { activeTokens.remove(token) }
        }
    }

    final class Coordinator {
        let token = UUID()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let disabled = disabled
        let token = context.coordinator.token
        DispatchQueue.main.async {
            Self.apply(disabled: disabled, from: uiView)
            Center.set(token, active: disabled)
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        apply(disabled: false, from: uiView)
        let token = coordinator.token
        DispatchQueue.main.async { Center.set(token, active: false) }
    }

    private static func apply(disabled: Bool, from view: UIView) {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController,
               let navigation = controller.navigationController {
                navigation.interactivePopGestureRecognizer?.isEnabled = !disabled
                return
            }
            responder = current.next
        }
    }
}

/// Patch 554 (user, Dec 27, 2026): rolling numbers, the
/// Apple way — the native numeric-text transition on the
/// ONE shared spring, direction taken from the value
/// itself (Remaining counts down as food is logged,
/// Consumed counts up). Hero totals only: a number that
/// changes in place rolls; timers, the measurement tape,
/// and typed amounts stay instant, because Apple keeps
/// those instant too. Reduce Motion cuts to the new
/// value with no roll. Look at rest is unchanged.
private struct PlatonRollingNumberModifier: ViewModifier {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(.numericText(value: value))
            .animation(
                PlatonMotion.spring(reduceMotion: reduceMotion),
                value: value
            )
    }
}

extension View {
    /// Patch 554: roll this number to its new value when
    /// `value` changes. Pass the number actually shown,
    /// so the roll direction matches what the eye sees.
    func platonRollingNumber(value: Double) -> some View {
        modifier(PlatonRollingNumberModifier(value: value))
    }
}

/// Patch 206 (W7-39): the two state opacities, named once —
/// disabled controls and pressed buttons. Surfaces do not
/// invent their own dimming values.
enum PlatonOpacity {
    static let disabled: Double = 0.45
    static let pressed: Double = 0.8
}

/// Patch 206 (W7-32): the shadow recipes, named once.
/// Apply with `.platonShadow(.card)` (etc.) — surfaces do not
/// hand-roll shadow color/radius/offset triples.
/// - `card`: card-shadow color / radius 6 / y 2 in Light
///   (Patch 736, HIG P2: Apple content cards separate by
///   tone step + hairline, not lift — was 14 / 6),
///   radius 18 / y 8 in Dark, unchanged (scheme-aware, via
///   `PlatonColor.cardShadow`).
/// - `header`: Patch 642 — pinned-bar circles (Dashboard
///   avatar + gear, live-workout avatar). Same card-shadow
///   color, radius 6 / y 3 in Light, radius 8 / y 4 in Dark,
///   so the shadow fits the 5pt top padding and 12pt side
///   margin instead of being sliced flat by the opaque
///   status strip / screen edge.
/// - `menu`: black 0.45 / 24 / 12 (kebab/popover cards).
/// - `pop`: black 0.45 / 60 / 24 (centred dialogs).
/// The floating tab bar keeps its own documented recipe
/// (black 0.5 / 40 / 16, MainTabView) — it is chrome, not a
/// card/menu/dialog.
enum PlatonShadowKind {
    case card
    case header
    case menu
    case pop
}

private struct PlatonShadowModifier: ViewModifier {
    let kind: PlatonShadowKind
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        switch kind {
        case .card:
            content.shadow(
                color: PlatonColor.cardShadow,
                // Patch 736: Light flattens 14/6 -> 6/2;
                // Dark keeps 18/8 (border does the work
                // there, shadow is near-invisible).
                radius: colorScheme == .dark ? 18 : 6,
                x: 0,
                y: colorScheme == .dark ? 8 : 2
            )
        case .header:
            content.shadow(
                color: PlatonColor.cardShadow,
                radius: colorScheme == .dark ? 8 : 6,
                x: 0,
                y: colorScheme == .dark ? 4 : 3
            )
        case .menu:
            content.shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
        case .pop:
            content.shadow(color: .black.opacity(0.45), radius: 60, x: 0, y: 24)
        }
    }
}

extension View {
    /// Patch 206 (W7-32): apply one of the shared shadow
    /// recipes (`PlatonShadowKind`).
    func platonShadow(_ kind: PlatonShadowKind) -> some View {
        modifier(PlatonShadowModifier(kind: kind))
    }
}

/// ONE tab header (Patch 91.12; Patch 573 large titles):
/// every tab root renders its page title through this
/// component, so position, font, and size are identical
/// by construction. Patch 573 (mockups B/C, approved):
/// the title is a LARGE title in the scroll content,
/// Apple Mail / Settings style — big at the top, it
/// scrolls away under the pinned bar
/// (`platonLargeTitleBar` below), where the same title
/// fades in small over a blurred background. The
/// trailing controls (day pager, Dashboard buttons,
/// Workout kebab) moved OUT of this header into that
/// bar, exactly as mockup B draws the kebab in the row
/// above the title; they are rendered once, pinned, so
/// they stay reachable scrolled (mockup C) and
/// VoiceOver never meets a duplicate.
///
/// Why not the system large title: the day pager is a
/// wide two-line control that a toolbar slot squeezes,
/// the Dashboard title carries its date eyebrow, the
/// bar must tint to the field (not system white/black),
/// and the title must keep the Patch 560 Dynamic Type
/// caps. The behavior copied is Apple's; the chrome
/// stays Platón's tokens. Pushed pages are untouched:
/// they keep their small `PlatonSheetTopBar` title and
/// cover this bar on push, like a pushed Mail message.
///
/// The header reports its title and top edge through
/// `PlatonLargeTitleKey`; the bar modifier reads that
/// one preference to drive the small-title crossfade,
/// so the Dashboard greeting (computed in its own
/// child, Patch 265) needs no second channel. The
/// eyebrow is rendered verbatim — callers own the
/// casing (Dashboard's date string is already
/// uppercased). Long titles wrap to a second line
/// (mockup B) instead of truncating.
struct PlatonTabHeader: View {
    let title: String
    let eyebrow: String?

    init(title: String, eyebrow: String? = nil) {
        self.title = title
        self.eyebrow = eyebrow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.space5) {
            if let eyebrow = eyebrow {
                Text(eyebrow)
                    .platonEyebrow()
            }
            Text(title)
                .platonFont(PlatonType.largeTitle, weight: .bold)
                .tracking(PlatonType.trackingLargeTitle)
                .foregroundStyle(PlatonColor.text)
                .lineSpacing(-2)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                // VoiceOver: the page title is the heading;
                // the bar's small copy is hidden from it
                // (see the bar modifier), so the title is
                // announced once, here.
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Patch 573: report title + top edge to the
        // pinned bar. Patch 587: measured in GLOBAL
        // space. The old named space was defined on the
        // ScrollView itself, whose coordinate origin
        // travels with the content, so minY never changed
        // as the root scrolled: the fade stayed at 0, the
        // small title never appeared, and the pager
        // floated over scrolled rows (Dec 27 11:27 PM
        // video: blank ghost block across the top, no
        // title on any tab). Global minY falls 1:1 with
        // the scroll, which is what the bar compares
        // against its own global bottom edge.
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: PlatonLargeTitleKey.self,
                    value: PlatonLargeTitleReport(
                        title: title,
                        minY: geo.frame(in: .global).minY
                    )
                )
            }
        }
    }
}

/// Patch 573: what a tab root's large title reports to
/// its pinned bar — the title text (the Dashboard
/// greeting changes with the clock) and the title's top
/// edge in global coordinates (Patch 587).
struct PlatonLargeTitleReport: Equatable {
    var title: String = ""
    var minY: CGFloat = .greatestFiniteMagnitude
}

private struct PlatonLargeTitleKey: PreferenceKey {
    static let defaultValue = PlatonLargeTitleReport()
    static func reduce(
        value: inout PlatonLargeTitleReport,
        nextValue: () -> PlatonLargeTitleReport
    ) {
        // One header per tab root; the last report wins
        // (there is never a second header in the same
        // container to merge with).
        value = nextValue()
    }
}

/// Patch 573: the pinned large-title bar over a tab
/// root's scroll view (mockups B/C). At rest it is only
/// the trailing controls floating over the field — no
/// background, no small title, exactly mockup B. As
/// the large title scrolls up under it, the small title
/// and the blurred background fade in together,
/// scroll-linked 1:1 (no spring to fight the finger,
/// and nothing travels under Reduce Motion beyond the
/// fade the scroll itself drives), landing at mockup C:
/// small title, blurred bar, hairline under it,
/// trailing controls still live.
///
/// The small title is leading-aligned, not centred as
/// mockup C draws the kebab-only Workout bar: the
/// Hydration/Nutrition day pager is ~180pt wide, so a
/// centred title would run under it. One alignment on
/// all five tabs (gold rule) — flagged in the fix log.
///
/// Ghost guards (Patches 352/364/412): the bar
/// background is the one deliberate translucency —
/// material blur under a `sheetBg` tint, so scrolled
/// cards read as colour through frost, never as a
/// doubled image; Reduce Transparency makes it solid
/// `sheetBg`. The status-bar strip (Patch 412,
/// MainTabView) still paints the field slice over the
/// status area, so the clock never sits on scrolling
/// text; the blur starts under it. The bar is inside
/// the tab root only — pushed pages and sheets cover
/// it, the floating tab bar and its Patch 570 clearance
/// are untouched, and scroll position/place-keeping
/// are the scroll view's own (the preference is
/// read-only; nothing writes back into the content).
private struct PlatonLargeTitleBarModifier<Trailing: View>: ViewModifier {

    private let trailing: () -> Trailing
    @State private var report = PlatonLargeTitleReport()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(@ViewBuilder trailing: @escaping () -> Trailing) {
        self.trailing = trailing
    }

    /// 0 at rest (mockup B), 1 scrolled (mockup C). The
    /// fade runs over the last stretch of the large
    /// title's travel into the bar: it starts when the
    /// title's top edge reaches one `gap` under the
    /// bar's bottom edge (its resting place, so the
    /// first scroll movement begins it, like Apple's)
    /// and completes 28pt later, while the large title
    /// is sliding under the frost.
    private func progress(barBottomGlobal: CGFloat) -> CGFloat {
        // Patch 587: both edges global. At rest the
        // header sits one `gap` under the bar's bottom,
        // so travelled starts at 0 and the first scroll
        // movement begins the fade, like Apple's.
        let travelled = barBottomGlobal + PlatonLayout.gap - report.minY
        return min(max(travelled / 28, 0), 1)
    }

    func body(content: Content) -> some View {
        // Overlay, never a wrapper that resizes the
        // scroll view: the root keeps its exact frame,
        // safe-area insets, and scroll position
        // (place-keeping), and the bar floats over its
        // top edge. The geometry reader lives inside
        // the overlay only to read the safe-area top
        // inset from the container's own top edge —
        // correct whether the scroll view's frame
        // reaches the screen top or starts under the
        // status bar — and its empty area passes touches
        // through to the scroll view under it.
        content
            .overlay(alignment: .top) {
                GeometryReader { geo in
                    // No expanding frame: the bar keeps
                    // its own height at the reader's top
                    // edge, so nothing transparent sits
                    // over the scroll view eating its pan.
                    // Patch 587: the bar's global bottom
                    // edge — overlay top + safe-area
                    // padding + bar row — against the
                    // header's global top edge.
                    // Patch 590: NO safeTop added here. The
                    // overlay already sits below the status
                    // bar (its frame starts at the safe-area
                    // top), so padding the bar by safeTop
                    // again pushed it a full status-bar
                    // height down over the large title and
                    // the top card on every tab (Dec 27
                    // 11:48 PM video: pager at ~113pt,
                    // title hidden, hero card covered).
                    // safeTop is passed only to offset the
                    // background field slice so its gradient
                    // still lines up with the window.
                    // Patch 736: soft content fade directly
                    // under the opaque bar, strength tied to
                    // the same quantized scroll progress as
                    // the small-title fade — 0 at rest (page
                    // unchanged), full once rows reach the
                    // bar. One overlay node beside the bar;
                    // the bar's own opaque field slice and
                    // hairline are untouched.
                    ZStack(alignment: .top) {
                        // Patch 740: edge fade reaches full
                        // strength in ~8pt of travel
                        // (progress runs over 28 for the
                        // small title), before the large
                        // title touches the bar edge one
                        // gap in — at progress strength it
                        // was ~1/3 there and the title
                        // sliced sharp mid-glyph under
                        // the opaque bar (Jan 2 Simulator).
                        PlatonScrollEdgeFade(
                            edge: .top,
                            strength: min(progress(
                                barBottomGlobal:
                                    geo.frame(in: .global).minY
                                    + PlatonLayout
                                        .largeTitleBarHeight) * 3.5, 1))
                            .offset(
                                y: PlatonLayout
                                    .largeTitleBarHeight)
                        bar(
                            fade: progress(
                                barBottomGlobal: geo.frame(in: .global).minY
                                    + PlatonLayout.largeTitleBarHeight),
                            safeTop: geo.safeAreaInsets.top
                        )
                    }
                }
            }
            .onPreferenceChange(PlatonLargeTitleKey.self) { newReport in
                // Patch 579: quantize the scroll-linked
                // report. The preference fires on every
                // sub-pixel scroll movement; re-rendering
                // the bar for a <0.5pt change is invisible
                // work on the scroll path (Dec 27 video:
                // scrolling was the main complaint). A
                // title change always lands.
                // Patch 593: 2pt gate (was 0.5). Fade runs
                // over 28pt; finer writes re-rendered the
                // bar + field slice every scroll frame.
                guard newReport.title != report.title
                    || abs(newReport.minY - report.minY) >= 2
                else { return }
                report = newReport
            }
    }

    private func bar(fade: CGFloat, safeTop: CGFloat) -> some View {
        HStack(spacing: PlatonLayout.gap) {
            Text(report.title)
                .platonFont(PlatonType.title2, weight: .semibold)
                .tracking(PlatonType.trackingCardTitle)
                .foregroundStyle(PlatonColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .opacity(fade)
                // Apple rises the small title into place;
                // Reduce Motion keeps the scroll-driven
                // fade only, no travel.
                .offset(y: reduceMotion ? 0 : (1 - fade) * 6)
                // The large title in the content is the
                // VoiceOver heading; this copy is visual.
                .accessibilityHidden(true)
            Spacer()
            // Patch 573.1: the trailing controls keep
            // their full width — the small title (invisible
            // at rest, but still in the layout) truncates
            // first, so the day pager's date line can never
            // be squeezed or clipped by it.
            trailing()
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 573.1: minHeight, not a fixed height — at
        // larger text sizes the two-line day pager
        // (weekday over date) outgrows 44pt, and a fixed
        // frame clipped the date line against the bar
        // background. The bar grows with its controls;
        // at the default size it is exactly 44 as before.
        .frame(minHeight: PlatonLayout.largeTitleBarHeight)
        // Patch 590: no .padding(.top, safeTop) — see the
        // overlay call site. The bar row starts at the
        // safe-area top; the status strip (Patch 412)
        // paints the field over the status area above it.
        .background(alignment: .top) {
            // Frost + tint, extended through the status
            // area (the Patch 412 strip paints over that
            // slice) and closed by the hairline, mockup
            // C. Reduce Transparency: solid, no material.
            GeometryReader { barGeo in
              ZStack(alignment: .bottom) {
                // Patch 581 (ghost root): solid, no
                // material. 579's regular material +
                // 0.94 tint still let scrolled text
                // ghost through the bar (Dec 27 10:12 PM
                // video). Apple's scroll-edge bar is
                // opaque once content is under it; the
                // scroll-linked fade-in is unchanged, so
                // at rest there is still no bar at all.
                // Patch 586: background opaque ALWAYS,
                // not fade-linked. The trailing pager
                // is always live, so a fade-linked
                // background left it floating over
                // scrolled rows with text ghosting
                // around it whenever the scroll report
                // lagged/reset. Only the hairline
                // fades in. Patch 587: the opaque fill
                // is the top slice of the SAME
                // full-window PlatonField the page sits
                // on (the Patch 414 status-strip
                // technique), not flat sheetBg —
                // sheetBg is darker than the field
                // gradient, so 586's bar read as a
                // solid ghost card blocking the top of
                // every tab (Dec 27 11:27 PM video).
                // The field slice is seamless at rest
                // and still opaque scrolled, so rows
                // never ghost around the pager.
                // Patch 588: 587 sized the slice with
                // maxHeight .infinity, so the full-height
                // field painted over the whole tab — every
                // tab blank except bar + tab bar (Dec 27
                // 11:36 PM video). The slice is now clipped
                // to the bar's OWN height, exactly the
                // Patch 414 strip shape: field at window
                // size, frame at slice size, clipped.
                PlatonField(expandsIntoSafeArea: false)
                    .frame(
                        width: UIScreen.main.bounds.width,
                        height: UIScreen.main.bounds.height)
                    // Patch 590: the bar starts safeTop
                    // below the window top, so shift the
                    // window-sized field up by that much
                    // before clipping — the slice shows the
                    // gradient at the bar's own window
                    // position, seamless with the page.
                    .offset(y: -safeTop)
                    .frame(
                        width: barGeo.size.width,
                        height: barGeo.size.height,
                        alignment: .top)
                    .clipped()
                Rectangle()
                    .fill(PlatonColor.glassLine)
                    .frame(height: 1)
                    .opacity(fade)
              }
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Patch 573: pin the large-title bar (small title +
    /// blurred background on scroll, trailing controls
    /// always live) over a tab root's scroll view. The
    /// root's content carries `PlatonTabHeader` and the
    /// `tabRootTopInset` top padding.
    func platonLargeTitleBar<Trailing: View>(
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        modifier(PlatonLargeTitleBarModifier(trailing: trailing))
    }

    /// Patch 573: the bar with no trailing controls
    /// (Progress).
    func platonLargeTitleBar() -> some View {
        modifier(PlatonLargeTitleBarModifier { EmptyView() })
    }
}

// MARK: - Glass (Patch 265, P1-16 lighter-glass A/B)

/// The ONE switch for card glass weight. A/B test, reversible by
/// flipping this single token and rebuilding — nothing else in
/// the card chrome changes either way:
///
/// - `false` (current test value, LIGHTER): `PlatonCard` keeps
///   its glass gradient, border, shadow, and highlight, but drops
///   the `.ultraThinMaterial` backdrop blur behind every card.
///   Cards sit on the smooth `PlatonField` gradient, so blurring
///   what is behind them changed almost nothing visually while
///   costing a backdrop pass per card on every scroll frame —
///   the unmeasured glass cost P1-16 flagged.
/// - `true` (previous value): the material backdrop returns,
///   exactly the pre-265 card.
///
/// Judge on device: scroll the longest tab (Progress / Workout)
/// and compare smoothness and card read in Light and Dark. If
/// lighter reads flat or text-over-field contrast drops, flip
/// back — that is the whole revert. Scope note: this token
/// governs `PlatonCard` chrome only (the dominant material
/// count). Three one-off material sites live in files this
/// patch does not own — floating tab bar (MainTabView),
/// DashboardView, WorkoutView — and are untouched by the A/B.
enum PlatonGlass {
    static let usesBackdropMaterial = false
}

// MARK: - Colors
//
// Liquid Glass tokens copied from the test build's own specification
// (Light `liquid` + Dark `liquid-dark` blocks). There is NO gold
// token: the only warm accent is amber, for warnings / over-range /
// PR emphasis only. Colors resolve per color scheme through dynamic
// UIColors so every existing call site adapts automatically.

enum PlatonColor {
    // Patch 561 (Apple-feel #6, light contrast): every
    // text-bearing token below is solved, hue preserved, to
    // WCAG 4.5:1 or better for normal text — Light against
    // `bg` (the darkest flat Light surface text sits on;
    // cards/sheets are lighter, so they read higher), Dark
    // against `surface3` (the lightest Dark surface). The
    // HC variants answer iOS Increase Contrast
    // (Settings > Accessibility > Display & Text Size >
    // Increase Contrast) at 7:1 or better on the same
    // denominators; `dynamic` reads the trait, so every
    // call site adapts with no per-view plumbing. Dark
    // values that already passed are unchanged. Graphic-
    // only tokens (chart line, set-type solid, anatomy
    // fill) are held to the 3:1 UI/large-text bar instead.
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        dynamic(light: light, dark: dark, lightHC: light, darkHC: dark)
    }

    private static func dynamic(light: UIColor, dark: UIColor,
                                lightHC: UIColor, darkHC: UIColor) -> Color {
        Color(UIColor { traits in
            let increased = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return increased ? darkHC : dark
            }
            return increased ? lightHC : light
        })
    }

    /// Main interactive accent / link blue.
    static let accent = dynamic(
        light: UIColor(red: 0.048, green: 0.352, blue: 0.679, alpha: 1),
        dark: UIColor(red: 0.432, green: 0.705, blue: 0.949, alpha: 1),
        lightHC: UIColor(red: 0.036, green: 0.264, blue: 0.510, alpha: 1),
        darkHC: UIColor(red: 0.681, green: 0.834, blue: 0.972, alpha: 1)
    )
    /// Amber: warnings, over-range, PR emphasis ONLY. Never a field
    /// or card fill.
    static let amber = dynamic(
        light: UIColor(red: 0.526, green: 0.301, blue: 0.015, alpha: 1),
        dark: UIColor(red: 1.000, green: 0.702, blue: 0.251, alpha: 1),
        lightHC: UIColor(red: 0.395, green: 0.225, blue: 0.011, alpha: 1),
        darkHC: UIColor(red: 1.000, green: 0.778, blue: 0.442, alpha: 1)
    )
    /// Success / done / active green.
    static let volt = dynamic(
        light: UIColor(red: 0.081, green: 0.408, blue: 0.220, alpha: 1),
        dark: UIColor(red: 0.204, green: 0.782, blue: 0.350, alpha: 1),
        lightHC: UIColor(red: 0.061, green: 0.306, blue: 0.165, alpha: 1),
        darkHC: UIColor(red: 0.566, green: 0.886, blue: 0.647, alpha: 1)
    )
    /// Muted green for the Weight trend line, its callout dot and
    /// legend swatch, and the Weight mini-card sparklines (Patch
    /// 173): same family as `volt`, visibly softer in both
    /// appearances so the chart reads calmly on the navy Dark
    /// background and the Light glass. Chart-scoped only — the
    /// app-wide success/done green stays `volt`.
    static let voltMuted = dynamic(
        light: UIColor(red: 0.267, green: 0.522, blue: 0.349, alpha: 1),
        dark: UIColor(red: 0.416, green: 0.647, blue: 0.475, alpha: 1),
        lightHC: UIColor(red: 0.151, green: 0.295, blue: 0.197, alpha: 1),
        darkHC: UIColor(red: 0.739, green: 0.842, blue: 0.765, alpha: 1)
    )
    /// Hydration blue.
    static let aqua = dynamic(
        light: UIColor(red: 0.034, green: 0.383, blue: 0.520, alpha: 1),
        dark: UIColor(red: 0.310, green: 0.765, blue: 0.969, alpha: 1),
        lightHC: UIColor(red: 0.025, green: 0.285, blue: 0.387, alpha: 1),
        darkHC: UIColor(red: 0.571, green: 0.854, blue: 0.981, alpha: 1)
    )
    /// Danger red.
    static let danger = dynamic(
        light: UIColor(red: 0.671, green: 0.159, blue: 0.180, alpha: 1),
        dark: UIColor(red: 1.000, green: 0.562, blue: 0.476, alpha: 1),
        lightHC: UIColor(red: 0.505, green: 0.120, blue: 0.135, alpha: 1),
        darkHC: UIColor(red: 1.000, green: 0.759, blue: 0.712, alpha: 1)
    )
    /// Macro colors: distinct in both light and dark schemes
    /// (saturated in Light, pastel in Dark, per the spec).
    static let protein = dynamic(
        light: UIColor(red: 0.386, green: 0.237, blue: 0.808, alpha: 1),
        dark: UIColor(red: 0.741, green: 0.659, blue: 0.910, alpha: 1),
        lightHC: UIColor(red: 0.287, green: 0.162, blue: 0.642, alpha: 1),
        darkHC: UIColor(red: 0.843, green: 0.794, blue: 0.946, alpha: 1)
    )
    static let carbs = dynamic(
        light: UIColor(red: 0.064, green: 0.400, blue: 0.371, alpha: 1),
        dark: UIColor(red: 0.498, green: 0.788, blue: 0.733, alpha: 1),
        lightHC: UIColor(red: 0.047, green: 0.297, blue: 0.276, alpha: 1),
        darkHC: UIColor(red: 0.657, green: 0.855, blue: 0.817, alpha: 1)
    )
    static let fat = dynamic(
        light: UIColor(red: 0.607, green: 0.221, blue: 0.313, alpha: 1),
        dark: UIColor(red: 0.929, green: 0.627, blue: 0.659, alpha: 1),
        lightHC: UIColor(red: 0.454, green: 0.165, blue: 0.235, alpha: 1),
        darkHC: UIColor(red: 0.956, green: 0.771, blue: 0.791, alpha: 1)
    )
    /// Calorie bar blue (only the calorie bar turns amber out of range).
    static let calories = dynamic(
        light: UIColor(red: 0.216, green: 0.365, blue: 0.528, alpha: 1),
        dark: UIColor(red: 0.576, green: 0.706, blue: 0.871, alpha: 1),
        lightHC: UIColor(red: 0.161, green: 0.272, blue: 0.394, alpha: 1),
        darkHC: UIColor(red: 0.746, green: 0.824, blue: 0.923, alpha: 1)
    )
    /// Bar track / remainder segment.
    static let remainder = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.16),
        dark: UIColor(white: 1.0, alpha: 0.18)
    )
    /// Effort colors (live workout).
    static let effortEasy = dynamic(
        light: UIColor(red: 0.049, green: 0.400, blue: 0.357, alpha: 1),
        dark: UIColor(red: 0.183, green: 0.762, blue: 0.693, alpha: 1),
        lightHC: UIColor(red: 0.037, green: 0.300, blue: 0.268, alpha: 1),
        darkHC: UIColor(red: 0.505, green: 0.881, blue: 0.836, alpha: 1)
    )
    static let effortIdeal = dynamic(
        light: UIColor(red: 0.476, green: 0.329, blue: 0.022, alpha: 1),
        dark: UIColor(red: 0.914, green: 0.725, blue: 0.286, alpha: 1),
        lightHC: UIColor(red: 0.356, green: 0.245, blue: 0.017, alpha: 1),
        darkHC: UIColor(red: 0.938, green: 0.800, blue: 0.481, alpha: 1)
    )
    static let effortMax = dynamic(
        light: UIColor(red: 0.634, green: 0.212, blue: 0.116, alpha: 1),
        dark: UIColor(red: 0.955, green: 0.587, blue: 0.508, alpha: 1),
        lightHC: UIColor(red: 0.477, green: 0.159, blue: 0.088, alpha: 1),
        darkHC: UIColor(red: 0.975, green: 0.770, blue: 0.726, alpha: 1)
    )
    /// Cycle pink: period markers and cycle UI
    /// (Patch 561: deepened/lightened to the 4.5:1 bar).
    static let cycle = dynamic(
        light: UIColor(red: 0.627, green: 0.203, blue: 0.297, alpha: 1),
        dark: UIColor(red: 0.946, green: 0.576, blue: 0.644, alpha: 1),
        lightHC: UIColor(red: 0.469, green: 0.152, blue: 0.222, alpha: 1),
        darkHC: UIColor(red: 0.969, green: 0.763, blue: 0.801, alpha: 1)
    )
    /// Opaque sheet background (full-screen sheets are solid, never
    /// translucent).
    static let sheetBg = dynamic(
        light: UIColor(red: 0.843, green: 0.914, blue: 0.980, alpha: 1),
        dark: UIColor(red: 0.051, green: 0.122, blue: 0.212, alpha: 1),
        lightHC: UIColor(red: 0.886, green: 0.938, blue: 0.986, alpha: 1),
        darkHC: UIColor(red: 0.039, green: 0.102, blue: 0.184, alpha: 1)
    )
    /// Secondary button fill. Patch 443: opaque composite,
    /// same values as `surface2` — this token kept the old
    /// translucent white 0.58 / blue 0.13 that Patch 364
    /// removed everywhere else, so scrolling content ghosted
    /// through back circles, pills and flat-card fills.
    static let surfaceSecondary = dynamic(
        light: UIColor(red: 0.918, green: 0.955, blue: 0.990, alpha: 1),
        dark: UIColor(red: 0.111, green: 0.189, blue: 0.292, alpha: 1)
    )
    /// Primary-button ink on the blue gradient (white in Light,
    /// dark ink in Dark, per the spec). Also `--link-ink`.
    static let buttonInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.031, green: 0.102, blue: 0.180, alpha: 1)
    )
    /// Primary-button gradient stops (Patch 93.1, G4).
    /// Patch 561: Light stops deepened, hue preserved,
    /// so white button text clears 4.5:1 at BOTH stops
    /// (was 2.73:1 at the top stop, 4.27:1 at the
    /// bottom; now 4.55:1 / 6.00:1, 7.07:1 / 8.63:1
    /// under Increase Contrast).
    /// Dark stops are the token blue itself: the old gradient
    /// was FIXED `Color(red:)` literals, so in Dark Mode it
    /// stayed dark blue while the ink flipped to dark ink —
    /// dark text on a dark fill, which read "too dark". These
    /// stops are dynamic, so the gradient brightens in Dark
    /// exactly as `accent` does. Dark bottom reuses the old
    /// light top: the same blue family, one step deeper
    /// (flagged judgment call — no darker token exists).
    static let primaryButtonTop = dynamic(
        light: UIColor(red: 0.098, green: 0.477, blue: 0.772, alpha: 1),
        dark: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 1),
        lightHC: UIColor(red: 0.074, green: 0.359, blue: 0.580, alpha: 1),
        darkHC: UIColor(red: 0.427, green: 0.702, blue: 0.949, alpha: 1)
    )
    static let primaryButtonBottom = dynamic(
        light: UIColor(red: 0.137, green: 0.394, blue: 0.670, alpha: 1),
        dark: UIColor(red: 0.290, green: 0.639, blue: 0.910, alpha: 1),
        lightHC: UIColor(red: 0.105, green: 0.302, blue: 0.513, alpha: 1),
        darkHC: UIColor(red: 0.397, green: 0.694, blue: 0.924, alpha: 1)
    )

    // MARK: Patch 59 — missing `--*` tokens (D-46), exact §1.3
    // Light/Dark values, converted from the v.126 hex/rgba values
    // and double-checked (3-decimal rounding, matching the
    // Hydration-local precedent). `--surface-2` already exists as
    // `surfaceSecondary` above; `--link-bg` is
    // `PlatonGradient.primaryButton`; `--bar-cal` is `calories`;
    // `--bar-track` is `remainder`; `--link` is `accent`.
    // Do NOT migrate `HydrationColor` locals here — Phase 2 owns
    // HydrationView.swift.

    /// Primary text (`--text`): Light #0e2a47, Dark #eef6ff.
    static let text = dynamic(
        light: UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1),
        dark: UIColor(red: 0.933, green: 0.965, blue: 1.0, alpha: 1)
    )
    /// Secondary text (`--muted`). Patch 561: Light
    /// deepened a step so the faint/muted/text hierarchy
    /// keeps its spacing with faint at the 4.5:1 bar;
    /// Dark unchanged (already passed).
    static let muted = dynamic(
        light: UIColor(red: 0.223, green: 0.304, blue: 0.396, alpha: 1),
        dark: UIColor(red: 0.663, green: 0.761, blue: 0.863, alpha: 1),
        lightHC: UIColor(red: 0.185, green: 0.252, blue: 0.328, alpha: 1),
        darkHC: UIColor(red: 0.792, green: 0.853, blue: 0.915, alpha: 1)
    )
    /// Tertiary text (`--faint`). Patch 561: was
    /// 2.69:1 on Light `bg`, 3.61:1 on Dark `surface3`.
    static let faint = dynamic(
        light: UIColor(red: 0.276, green: 0.365, blue: 0.457, alpha: 1),
        dark: UIColor(red: 0.614, green: 0.691, blue: 0.781, alpha: 1),
        lightHC: UIColor(red: 0.205, green: 0.271, blue: 0.340, alpha: 1),
        darkHC: UIColor(red: 0.776, green: 0.821, blue: 0.872, alpha: 1)
    )
    /// Base background (`--bg`): Light #c3def7, Dark #0a1a2f.
    static let bg = dynamic(
        light: UIColor(red: 0.765, green: 0.871, blue: 0.969, alpha: 1),
        dark: UIColor(red: 0.039, green: 0.102, blue: 0.184, alpha: 1),
        lightHC: UIColor(red: 0.843, green: 0.914, blue: 0.980, alpha: 1),
        darkHC: UIColor(red: 0.027, green: 0.078, blue: 0.149, alpha: 1)
    )
    /// Surface (`--surface`): Patch 364 (ghost sweep) —
    /// OPAQUE precomputed composite of the old translucent
    /// fill (Light white 0.42 / Dark rgba(140,180,235,0.08))
    /// over the mid field/sheetBg, same resting family.
    /// Translucent row fills composited over the moving
    /// field on every scroll frame (107 call sites) and
    /// left ghost trails/doubling behind scrolling rows —
    /// the card gradient went opaque in Patch 352, these
    /// tokens were the remaining translucent surfaces.
    static let surface = dynamic(
        light: UIColor(red: 0.886, green: 0.938, blue: 0.986, alpha: 1),
        dark: UIColor(red: 0.085, green: 0.160, blue: 0.256, alpha: 1)
    )
    /// Surface 2 (`--surface-2`): opaque composite of the
    /// old white 0.58 / rgba(140,180,235,0.13) (Patch 364).
    static let surface2 = dynamic(
        light: UIColor(red: 0.918, green: 0.955, blue: 0.990, alpha: 1),
        dark: UIColor(red: 0.111, green: 0.189, blue: 0.292, alpha: 1)
    )
    /// Surface 3 (`--surface-3`): opaque composite of the
    /// old white 0.78 / rgba(140,180,235,0.22) (Patch 364).
    static let surface3 = dynamic(
        light: UIColor(red: 0.957, green: 0.976, blue: 0.995, alpha: 1),
        dark: UIColor(red: 0.156, green: 0.243, blue: 0.357, alpha: 1)
    )
    /// Patch 567 (Apple handling #1): the pressed-row
    /// highlight fill — an OPAQUE token (the Patch 364
    /// rule: translucent row fills ghost while scrolling),
    /// precomputed as the link tint composited over
    /// `surface`, one step deeper than the row at rest in
    /// both themes, the way Apple's rows darken under the
    /// finger. Applied as a wash over the row (the row's
    /// own fill stays underneath, text never goes
    /// translucent) and cleared instantly on release or
    /// scroll travel — no spring back, so nothing smears.
    static let rowHighlight = dynamic(
        light: UIColor(red: 0.785, green: 0.868, blue: 0.949, alpha: 1),
        dark: UIColor(red: 0.141, green: 0.247, blue: 0.367, alpha: 1)
    )
    /// Hairline divider (`--line`): Light rgba(31,78,140,0.14),
    /// Dark rgba(147,197,253,0.16).
    static let line = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.14),
        dark: UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 0.16),
        lightHC: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.38),
        darkHC: UIColor(red: 0.576, green: 0.773, blue: 0.992, alpha: 0.40)
    )
    /// Reusable glass hairline (`--glass-line`): white 0.65 Light,
    /// 0.16 Dark. Previously only a `PlatonCard` border literal.
    static let glassLine = dynamic(
        light: UIColor(white: 1.0, alpha: 0.65),
        dark: UIColor(white: 1.0, alpha: 0.16),
        lightHC: UIColor(white: 1.0, alpha: 0.85),
        darkHC: UIColor(white: 1.0, alpha: 0.38)
    )
    /// Floating tab bar tint (`--tabbar-bg`, Patch 73, SH-01):
    /// white Light, `rgba(13,30,52)` Dark (L196/L267).
    /// Patch 562 (Apple-feel #7): translucent again — it tints
    /// the tab bar's glass/material (see `PlatonFloatingTabBar`),
    /// the way Apple's own bar tints its material. Patches
    /// 352/438 made it an opaque composite because the old
    /// ultraThin blur ghosted scrolling rows through the bar;
    /// 562 uses the system glass (regular material below
    /// iOS 26) under this same tint, and Reduce Transparency
    /// restores the exact opaque `surfaceSolid` bar of 438.
    /// Patch 579: alpha 0.55 -> 0.88. Michael's Dec 27
    /// 9:05 PM video showed row text garbling through
    /// the bar as it scrolled under — the 562 phone
    /// check failing exactly as named. The glass edge,
    /// border, shadow and pill stay; the tint is now
    /// strong enough that scrolling text cannot read
    /// through it, short of the fully opaque 438 bar.
    /// Phone check owed (Release): rows scrolling under
    /// the bar must read as blurred field, never text.
    static let tabbarBg = dynamic(
        light: UIColor(white: 1.0, alpha: 0.88),
        dark: UIColor(red: 13 / 255, green: 30 / 255, blue: 52 / 255, alpha: 0.88)
    )
    /// Volt ink (`--volt-ink`): white Light, #06230f Dark.
    static let voltInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.024, green: 0.137, blue: 0.059, alpha: 1)
    )
    /// Soft link tint (`--link-soft`): `accent` at
    /// 0.12 Light / 0.16 Dark (Patch 561 RGB).
    static let linkSoft = dynamic(
        light: UIColor(red: 0.048, green: 0.352, blue: 0.679, alpha: 0.12),
        dark: UIColor(red: 0.432, green: 0.705, blue: 0.949, alpha: 0.16),
        lightHC: UIColor(red: 0.036, green: 0.264, blue: 0.510, alpha: 0.12),
        darkHC: UIColor(red: 0.681, green: 0.834, blue: 0.972, alpha: 0.16)
    )
    /// Stronger soft link tint (`--link-soft-2`).
    /// Patch 561: alpha 0.14 in both themes (was
    /// 0.20/0.26) so `accent` text on the selected
    /// fill clears 4.5:1; the darker accent text
    /// carries the selected read instead.
    static let linkSoft2 = dynamic(
        light: UIColor(red: 0.048, green: 0.352, blue: 0.679, alpha: 0.14),
        dark: UIColor(red: 0.432, green: 0.705, blue: 0.949, alpha: 0.14),
        lightHC: UIColor(red: 0.036, green: 0.264, blue: 0.510, alpha: 0.14),
        darkHC: UIColor(red: 0.681, green: 0.834, blue: 0.972, alpha: 0.14)
    )
    /// Light link text (`--link-light`). Patch 561:
    /// was 2.44:1 on Light `bg`; Dark unchanged.
    static let linkLight = dynamic(
        light: UIColor(red: 0.098, green: 0.363, blue: 0.618, alpha: 1),
        dark: UIColor(red: 0.612, green: 0.800, blue: 0.969, alpha: 1),
        lightHC: UIColor(red: 0.073, green: 0.271, blue: 0.460, alpha: 1),
        darkHC: UIColor(red: 0.679, green: 0.834, blue: 0.974, alpha: 1)
    )
    /// Delete-action fill (Patch 91, user-directed softening):
    /// the reference Dark `--danger` salmon #ff8a73 in BOTH
    /// themes, used ONLY for the swipe-delete fills (Hydration
    /// log rows, Nutrition swipe Delete). The reference Light
    /// `--danger` is #c62f35 (index.html L221) and Dark is
    /// #ff8a73 (L288) — `danger` already matches both, so the
    /// softening is a deliberate deviation from the reference,
    /// not a parity fix: the user asked for the redness brought
    /// down. The shared `danger` token itself is untouched
    /// (text/errors app-wide keep #c62f35 / #ff8a73).
    static let deleteFill = dynamic(
        light: UIColor(red: 1.0, green: 0.541, blue: 0.451, alpha: 1),
        dark: UIColor(red: 1.0, green: 0.541, blue: 0.451, alpha: 1)
    )
    /// Ink on the salmon `deleteFill` (Patch 561): the
    /// salmon itself is the user's settled softening
    /// (Patch 91) and does not change; white on it was
    /// 2.30:1, so the ink goes navy — the Light `text`
    /// navy in BOTH themes (the fill is the same salmon
    /// in both), 6.33:1, deeper still under Increase
    /// Contrast. Swipe Delete and the missed-day numeral
    /// share this pairing.
    static let deleteInk = dynamic(
        light: UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1),
        dark: UIColor(red: 0.055, green: 0.165, blue: 0.278, alpha: 1),
        lightHC: UIColor(red: 0.020, green: 0.070, blue: 0.130, alpha: 1),
        darkHC: UIColor(red: 0.020, green: 0.070, blue: 0.130, alpha: 1)
    )
    /// Ink on the effort fills (Patch 561): white in
    /// Light, dark ink in Dark — the same flip
    /// `buttonInk`/`voltInk`/`onMax` already make. The
    /// done-set check was white in both themes: 1.83:1
    /// on the Dark ideal-effort yellow.
    static let effortInk = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.031, green: 0.102, blue: 0.180, alpha: 1)
    )
    /// Opaque surface (`--surface-solid`): Light #e8f2fc,
    /// Dark #26374d.
    static let surfaceSolid = dynamic(
        light: UIColor(red: 0.910, green: 0.949, blue: 0.988, alpha: 1),
        dark: UIColor(red: 0.149, green: 0.216, blue: 0.302, alpha: 1)
    )
    /// Dialog scrim (`--scrim`): Light rgba(23,54,93,0.36),
    /// Dark rgba(3,9,18,0.55).
    static let scrim = dynamic(
        light: UIColor(red: 0.090, green: 0.212, blue: 0.365, alpha: 0.36),
        dark: UIColor(red: 0.012, green: 0.035, blue: 0.071, alpha: 0.55)
    )
    /// Well / inset fill (`--well`): Light rgba(31,78,140,0.10),
    /// Dark black 0.30.
    static let well = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.10),
        dark: UIColor(white: 0.0, alpha: 0.30),
        lightHC: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.18),
        darkHC: UIColor(white: 0.0, alpha: 0.45)
    )
    /// Soft cycle tint (`--cycle-soft`): `cycle` at
    /// 0.13 Light / 0.16 Dark (Patch 561 RGB).
    static let cycleSoft = dynamic(
        light: UIColor(red: 0.627, green: 0.203, blue: 0.297, alpha: 0.13),
        dark: UIColor(red: 0.946, green: 0.576, blue: 0.644, alpha: 0.16),
        lightHC: UIColor(red: 0.469, green: 0.152, blue: 0.222, alpha: 0.13),
        darkHC: UIColor(red: 0.969, green: 0.763, blue: 0.801, alpha: 0.16)
    )
    /// Anatomy-figure fill (`--fig-fill`). Graphic-only
    /// (no call sites today): Patch 561 holds it to the
    /// 3:1 UI bar in Light, 4.5:1 under Increase
    /// Contrast, so a future figure inherits a passing
    /// fill.
    static let figFill = dynamic(
        light: UIColor(red: 0.380, green: 0.482, blue: 0.603, alpha: 1),
        dark: UIColor(red: 0.553, green: 0.600, blue: 0.651, alpha: 1),
        lightHC: UIColor(red: 0.302, green: 0.382, blue: 0.478, alpha: 1),
        darkHC: UIColor(red: 0.622, green: 0.662, blue: 0.705, alpha: 1)
    )
    /// Work set-type color (`--st-work`): = `accent`
    /// in both themes, HC included (Patch 561).
    static let stWork = dynamic(
        light: UIColor(red: 0.048, green: 0.352, blue: 0.679, alpha: 1),
        dark: UIColor(red: 0.432, green: 0.705, blue: 0.949, alpha: 1),
        lightHC: UIColor(red: 0.036, green: 0.264, blue: 0.510, alpha: 1),
        darkHC: UIColor(red: 0.681, green: 0.834, blue: 0.972, alpha: 1)
    )
    /// Solid work set-type color (`--st-work-solid`).
    /// Patch 561: both themes nudged so the tile clears
    /// the 3:1 UI bar on `bg`/`surface3` and the white
    /// dot on it clears 3:1 too.
    static let stWorkSolid = dynamic(
        light: UIColor(red: 0.116, green: 0.447, blue: 0.962, alpha: 1),
        dark: UIColor(red: 0.253, green: 0.533, blue: 0.968, alpha: 1),
        lightHC: UIColor(red: 0.035, green: 0.343, blue: 0.821, alpha: 1),
        darkHC: UIColor(red: 0.458, green: 0.662, blue: 0.977, alpha: 1)
    )
    /// Warm-up set-type color (`--st-warm`).
    static let stWarm = dynamic(
        light: UIColor(red: 0.557, green: 0.281, blue: 0.037, alpha: 1),
        dark: UIColor(red: 1.000, green: 0.663, blue: 0.302, alpha: 1),
        lightHC: UIColor(red: 0.416, green: 0.210, blue: 0.028, alpha: 1),
        darkHC: UIColor(red: 1.000, green: 0.773, blue: 0.530, alpha: 1)
    )
    /// Drop set-type color (`--st-drop`).
    static let stDrop = dynamic(
        light: UIColor(red: 0.674, green: 0.128, blue: 0.320, alpha: 1),
        dark: UIColor(red: 0.972, green: 0.554, blue: 0.701, alpha: 1),
        lightHC: UIColor(red: 0.506, green: 0.096, blue: 0.240, alpha: 1),
        darkHC: UIColor(red: 0.984, green: 0.753, blue: 0.835, alpha: 1)
    )
    /// Light set-type color (`--st-light`).
    static let stLight = dynamic(
        light: UIColor(red: 0.389, green: 0.264, blue: 0.745, alpha: 1),
        dark: UIColor(red: 0.720, green: 0.627, blue: 0.989, alpha: 1),
        lightHC: UIColor(red: 0.290, green: 0.195, blue: 0.562, alpha: 1),
        darkHC: UIColor(red: 0.841, green: 0.788, blue: 0.994, alpha: 1)
    )
    /// Ink on max-effort fills (`--on-max`): white Light,
    /// #2a0f08 Dark (the `:root` value; Dark does not override it).
    static let onMax = dynamic(
        light: UIColor(white: 1.0, alpha: 1),
        dark: UIColor(red: 0.165, green: 0.059, blue: 0.031, alpha: 1)
    )
    /// Soft protein tint (`--macro-p-soft`): `protein`
    /// at 0.15 (Patch 561 RGB).
    static let macroProteinSoft = dynamic(
        light: UIColor(red: 0.386, green: 0.237, blue: 0.808, alpha: 0.15),
        dark: UIColor(red: 0.741, green: 0.659, blue: 0.910, alpha: 0.15),
        lightHC: UIColor(red: 0.287, green: 0.162, blue: 0.642, alpha: 0.15),
        darkHC: UIColor(red: 0.843, green: 0.794, blue: 0.946, alpha: 0.15)
    )
    /// Soft carbs tint (`--macro-c-soft`): `carbs` at
    /// 0.14 (Patch 561 RGB).
    static let macroCarbsSoft = dynamic(
        light: UIColor(red: 0.064, green: 0.400, blue: 0.371, alpha: 0.14),
        dark: UIColor(red: 0.498, green: 0.788, blue: 0.733, alpha: 0.14),
        lightHC: UIColor(red: 0.047, green: 0.297, blue: 0.276, alpha: 0.14),
        darkHC: UIColor(red: 0.657, green: 0.855, blue: 0.817, alpha: 0.14)
    )
    /// Soft fat tint (`--macro-f-soft`): `fat` at
    /// 0.14 Light / 0.15 Dark (Patch 561 RGB).
    static let macroFatSoft = dynamic(
        light: UIColor(red: 0.607, green: 0.221, blue: 0.313, alpha: 0.14),
        dark: UIColor(red: 0.929, green: 0.627, blue: 0.659, alpha: 0.15),
        lightHC: UIColor(red: 0.454, green: 0.165, blue: 0.235, alpha: 0.14),
        darkHC: UIColor(red: 0.956, green: 0.771, blue: 0.791, alpha: 0.15)
    )
    /// Patch 206 (W7-39): soft fills, built exactly like the
    /// `macro*Soft` tokens above (the base token's RGB at a
    /// fixed alpha, per scheme) so surfaces stop retuning
    /// `volt.opacity(…)` / `amber.opacity(…)` per call site.
    /// `voltSoft` 0.15 (chip/delta fills), `voltSoftStrong`
    /// 0.32 (done-day fill), `amberSoft` 0.15, `dangerSoft`
    /// 0.15.
    static let voltSoft = dynamic(
        light: UIColor(red: 0.081, green: 0.408, blue: 0.220, alpha: 0.15),
        dark: UIColor(red: 0.204, green: 0.782, blue: 0.350, alpha: 0.15),
        lightHC: UIColor(red: 0.061, green: 0.306, blue: 0.165, alpha: 0.15),
        darkHC: UIColor(red: 0.566, green: 0.886, blue: 0.647, alpha: 0.15)
    )
    static let voltSoftStrong = dynamic(
        light: UIColor(red: 0.081, green: 0.408, blue: 0.220, alpha: 0.32),
        dark: UIColor(red: 0.204, green: 0.782, blue: 0.350, alpha: 0.32),
        lightHC: UIColor(red: 0.061, green: 0.306, blue: 0.165, alpha: 0.32),
        darkHC: UIColor(red: 0.566, green: 0.886, blue: 0.647, alpha: 0.32)
    )
    static let amberSoft = dynamic(
        light: UIColor(red: 0.526, green: 0.301, blue: 0.015, alpha: 0.15),
        dark: UIColor(red: 1.000, green: 0.702, blue: 0.251, alpha: 0.15),
        lightHC: UIColor(red: 0.395, green: 0.225, blue: 0.011, alpha: 0.15),
        darkHC: UIColor(red: 1.000, green: 0.778, blue: 0.442, alpha: 0.15)
    )
    static let dangerSoft = dynamic(
        light: UIColor(red: 0.671, green: 0.159, blue: 0.180, alpha: 0.15),
        dark: UIColor(red: 1.000, green: 0.562, blue: 0.476, alpha: 0.15),
        lightHC: UIColor(red: 0.505, green: 0.120, blue: 0.135, alpha: 0.15),
        darkHC: UIColor(red: 1.000, green: 0.759, blue: 0.712, alpha: 0.15)
    )
    /// Patch 206 (W7-32): the card shadow color — the navy
    /// literal previously scheme-branched at five call sites.
    /// Light navy rgba(31,78,140,0.13); Dark black 0.35.
    /// Pair with `.platonShadow(.card)` for radius/offset.
    static let cardShadow = dynamic(
        light: UIColor(red: 0.122, green: 0.306, blue: 0.549, alpha: 0.13),
        dark: UIColor(white: 0.0, alpha: 0.35)
    )
}

/// The ONE primary-button gradient (Patch 31, UM-32): previously
/// the same raw `Color(red:)` literal was duplicated in
/// `PlatonButtonStyle` and `PlatonCompactButtonStyle`. Patch 156
/// deleted the compact style (zero call sites); `PlatonButtonStyle`
/// uses this token, so a gradient change lands in the one style
/// that remains.
/// Patch 93.1 (G4): the stops are the dynamic
/// `PlatonColor.primaryButtonTop/Bottom` tokens — the old fixed
/// literals never adapted, so Dark Mode showed dark ink on a
/// dark fill. Light rendering is unchanged.
enum PlatonGradient {
    static let primaryButton = LinearGradient(
        colors: [PlatonColor.primaryButtonTop,
                 PlatonColor.primaryButtonBottom],
        startPoint: UnitPoint(x: 0, y: 0.2),
        endPoint: UnitPoint(x: 1, y: 0.8)
    )
}

/// Shared unit-conversion constants (Patch 31, UN-3): the single
/// source for constants other files previously re-implemented as
/// literals. HydrationView uses this token too (coordinator
/// reconciliation); new code uses this token.
enum PlatonConversion {
    /// Millilitres in one US fluid ounce (1 fl oz = 29.5735 ml).
    static let mlPerFluidOunce: Double = 29.5735
}

// MARK: - Tab bar (Patch 48)

/// Tab-bar icon language (Patch 55, measured from the reference
/// crop): all five glyphs are hand-drawn in one shared 22x16pt
/// box and rendered at one 22x16 frame. The three outline glyphs
/// (droplet, apple, grid) are stroked at 1.3pt — the reference's
/// measured stroke (Patch 52's 1.8pt read visibly heavy). The
/// dumbbell and chart are FILLED — the reference renders their
/// plates/bars solid, not as outlines. Each glyph is drawn at
/// its measured size, vertically centred in the box: droplet
/// 11.3x12.3, apple 14.0x11.0, grid 15.3x15.3, dumbbell
/// 16.3x10.0, chart 13.7x10.3 (all pt, from 3x pixel
/// measurements; the grid is the tallest glyph and the
/// dumbbell the shortest — the reference does NOT give all five
/// one visible height, so the shared frame + centred glyphs +
/// one stroke weight carry the rhythm instead).

/// Droplet outline for the Hydration tab button. The SF `drop`
/// symbol at 26pt rendered a 17.3pt glyph — far above the
/// reference's 11.3x12.3pt droplet — so the glyph is drawn by
/// hand: a teardrop with a pointed apex, widest just below
/// mid-height, round base. Stroke-only, never filled.
struct DropletOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive (no axis
        // stretch). The caller strokes at the 1.9pt bar language.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Apex, left side out to the widest point, round base,
        // mirrored right side back to the apex.
        path.move(to: pt(11, 1.85))
        path.addCurve(to: pt(5.35, 9.8), control1: pt(9.0, 4.5), control2: pt(5.35, 7.0))
        path.addCurve(to: pt(11, 14.15), control1: pt(5.35, 12.2), control2: pt(7.6, 14.15))
        path.addCurve(to: pt(16.65, 9.8), control1: pt(14.4, 14.15), control2: pt(16.65, 12.2))
        path.addCurve(to: pt(11, 1.85), control1: pt(16.65, 7.0), control2: pt(13.0, 4.5))
        path.closeSubpath()
        // Inner highlight: the small reflection curve inside the
        // lower-left wall (Patch 56, from the user's crop of the
        // saving-build bar, where the droplet carries this
        // detail). Measured as fractions of that droplet's own
        // box — left 32%, top 55% to right 44%, bottom 77% —
        // and placed by the same fractions of this droplet's
        // box, bowing left of its chord. Stroked at the same
        // 1.9pt as the outline, as a separate subpath.
        path.move(to: pt(9.0, 8.6))
        path.addQuadCurve(to: pt(10.3, 11.3), control: pt(8.9, 10.0))
        return path
    }
}

/// Grid outline for the Dashboard tab button. The reference's
/// own SVG path data (tabbar HTML, 24×24 viewBox, stroke 1.9):
/// four 7.5×7.5 rounded squares (rx 2) at 3.5/13. Stroke-only,
/// never filled. (Patch 73, SH-01: the hand-measured Patch 55
/// grid is superseded by the reference path data.)
struct GridOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2
        let oy = rect.minY + (rect.height - 24 * s) / 2
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
        }
        var path = Path()
        path.addRoundedRect(in: rrect(3.5, 3.5, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(13, 3.5, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(3.5, 13, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        path.addRoundedRect(in: rrect(13, 13, 7.5, 7.5), cornerSize: CGSize(width: 2 * s, height: 2 * s))
        return path
    }
}

/// Fork-and-knife pair for the Nutrition tab button, drawn as
/// a stroke-only shape in the shared 22x16pt box. The user
/// prefers the saving build's fork-and-knife over the apple.
/// Measured from the user's crop of that bar (3x pixels / 3):
/// pair span 12.3x17.3pt — two 4.0pt-wide utensils with a
/// 4.3pt gap; the fork has two 1.7pt tines joined by a U-bend
/// into a 1.7pt handle stem, and the knife has a 1.7pt handle
/// stem with a curved blade edge sweeping out to 4.0pt wide
/// and back to the handle. Authored 14.2pt tall, centred in
/// the frame (the crop pair is 17.3pt tall against its own
/// 18.7pt droplet; scaled to this bar's 12.3pt droplet rhythm
/// while preserving the measured 12.3:17.3 width:height
/// ratio). Stroke-only at the 1.9pt bar language — never
/// filled. Replaces `AppleOutlineShape` (Patch 56); the apple
/// had no other use in the tree.
struct ForkKnifeOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Fork: left tine down, U-bend into the handle stem,
        // handle down; right tine down into the bend.
        path.move(to: pt(6.2, 0.5))
        path.addLine(to: pt(6.2, 5.2))
        path.addQuadCurve(to: pt(8.0, 5.7), control: pt(6.2, 5.7))
        path.addLine(to: pt(8.0, 14.7))
        path.move(to: pt(8.0, 0.5))
        path.addLine(to: pt(8.0, 5.4))
        // Knife: handle stem, then the blade edge — tip at the
        // top of the handle, sweeping out left and back to the
        // handle below mid-height.
        path.move(to: pt(15.5, 0.5))
        path.addLine(to: pt(15.5, 14.7))
        path.move(to: pt(15.2, 0.5))
        path.addCurve(to: pt(12.9, 5.4), control1: pt(14.3, 1.8), control2: pt(13.2, 3.6))
        path.addCurve(to: pt(15.5, 8.9), control1: pt(12.9, 7.0), control2: pt(14.0, 8.4))
        return path
    }
}

/// Dumbbell glyph for the Workout tab button: the reference's
/// own SVG path data (tabbar HTML, 24×24 viewBox, `fill="none"`,
/// stroke 1.9) — two vertical inner plates, two shorter outer
/// plates, and the bar between them — drawn as a STROKED
/// outline, never filled. (Patch 73, SH-01: the filled Patch 55
/// reading — "the reference renders it solid" — was wrong; the
/// reference dumbbell is a stroked outline like the other four
/// glyphs. The caller strokes this shape; it must never be
/// filled.)
struct DumbbellShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2
        let oy = rect.minY + (rect.height - 24 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Inner plates.
        path.move(to: pt(6.5, 6.5))
        path.addLine(to: pt(6.5, 17.5))
        path.move(to: pt(17.5, 6.5))
        path.addLine(to: pt(17.5, 17.5))
        // Outer plates.
        path.move(to: pt(3.5, 9))
        path.addLine(to: pt(3.5, 15))
        path.move(to: pt(20.5, 9))
        path.addLine(to: pt(20.5, 15))
        // Bar.
        path.move(to: pt(6.5, 12))
        path.addLine(to: pt(17.5, 12))
        return path
    }
}

/// Line-chart glyph for the Progress tab button, drawn as a
/// stroke-only shape in the shared 22x16pt box. The user
/// prefers the saving build's line chart over the filled bars.
/// Measured from the user's crop of that bar (3x pixels / 3):
/// span 16.0x14.0pt — an L-shaped axis (stem at the left,
/// foot along the bottom) with a separate rising zigzag
/// polyline: low-left start, peak, shallow valley, high-right
/// end, the polyline never touching the axis. Stroke-only at
/// the 1.9pt bar language — never filled. Replaces
/// `ChartShape` (Patch 56); the filled bars had no other use
/// in the tree.
struct LineChartOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Patch 73 (SH-01): authored in the 22×16 box; rendered
        // in the square 20×20 glyph box with one uniform scale,
        // centred, so the authored proportions survive.
        let s = min(rect.width / 22, rect.height / 16)
        let ox = rect.minX + (rect.width - 22 * s) / 2
        let oy = rect.minY + (rect.height - 16 * s) / 2
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var path = Path()
        // Axis: stem down, foot right along the bottom.
        path.move(to: pt(3.8, 1.0))
        path.addLine(to: pt(3.8, 14.0))
        path.addLine(to: pt(18.7, 14.0))
        // Polyline: start low-left, peak, valley, end high-right.
        path.move(to: pt(7.3, 11.0))
        path.addLine(to: pt(11.0, 6.7))
        path.addLine(to: pt(13.7, 8.7))
        path.addLine(to: pt(18.0, 4.3))
        return path
    }
}

/// Styling values for the custom floating tab bar
/// (`PlatonFloatingTabBar` in MainTabView.swift), from the
/// reference `.tabbar` CSS (L510–533, Patch 73, SH-01): radius
/// 28, padding 6, translucent `--tabbar-bg` fill over a backdrop
/// blur, 1px glass-line border, shadow `inset 0 1px 0 white
/// 0.18, 0 16px 40px black 0.5`. Buttons are 46pt with 10/600
/// labels; inactive items use `muted` (Patch 206: comment
/// corrected to match the code); the active pill keeps
/// its sampled fill (close enough in Light that SH-01 does not
/// flag it). The Patch 55 crop-measured basis is superseded:
/// the reference CSS existed all along.
enum PlatonFloatingTabBarStyle {
    /// Active pill fill: the reference pill's sampled colour
    /// (247, 252, 255) in Light — near-white with a faint blue
    /// tint, NOT pure white (the current pure-white pill read
    /// stark against the bar); white at 0.16 alpha in Dark, the
    /// `PlatonCard` border token's dark value, so the pill reads
    /// as glass rather than a white block.
    static func activePillColor(isDark: Bool) -> Color {
        isDark ? Color(white: 1.0, opacity: 0.16) : Color(red: 247 / 255, green: 252 / 255, blue: 1.0)
    }

    /// Bar border: the glass-line token in both themes (the one
    /// `.tabbar` value the old bar already matched).
    static func borderColor(isDark: Bool) -> Color {
        PlatonColor.glassLine
    }

    /// Bar drop shadow: black at 0.5 in both themes (the `.tabbar`
    /// `0 16px 40px rgba(0,0,0,0.5)`; the 1px inset highlight is
    /// a separate overlay in the bar, as on `PlatonCard`).
    static func shadowColor(isDark: Bool) -> Color {
        Color.black.opacity(0.5)
    }
}

// MARK: - Appearance

enum PlatonAppearance: String, CaseIterable {
    case light
    case dark
    case system

    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// Patch 100 Delta 2 (user decision, Dec 6, 2026): the
    /// time-of-day scheme for the System appearance follows the
    /// REAL sunrise/sunset for the stored on-device location
    /// (`PlatonSolarCalculation`, NOAA approximation) — LIGHT
    /// from sunrise to sunset, DARK otherwise. The fixed 7:00
    /// AM–7:00 PM window survives ONLY as the fallback
    /// (`fixedWindowColorScheme(for:)`): no stored coordinates,
    /// denied/not-yet-granted permission, polar day/night, or
    /// any calculation failure. `PlatonApp` re-reads this on a
    /// 60s tick while System is selected and on foreground
    /// return, so the app switches live at sunrise/sunset
    /// without relaunch. Explicit Light/Dark never consult
    /// this mapping, and the `-platon-force-appearance-dark`
    /// launch argument still takes precedence in `PlatonApp`.
    static func colorScheme(for date: Date, location: PlatonSolarLocation?) -> ColorScheme {
        if let location = location, location.isValid {
            // Patch 331: far-east time zones compute the pair
            // onto the previous local day, so System stayed
            // dark all day. Check the neighbouring days' pairs
            // too — light iff any pair contains now.
            var sawPair = false
            for offset in [-86_400.0, 0, 86_400] {
                guard let times = PlatonSolarCalculation.sunriseSunset(
                    for: date.addingTimeInterval(offset), location: location)
                else { continue }
                sawPair = true
                if date >= times.sunrise && date < times.sunset { return .light }
            }
            if sawPair { return .dark }
        }
        return fixedWindowColorScheme(for: date)
    }

    /// Fallback ONLY for the System appearance (see
    /// `colorScheme(for:location:)`): LIGHT from 7:00 AM to
    /// 7:00 PM, DARK otherwise, by the clock. Never the
    /// primary rule while stored coordinates exist.
    private static func fixedWindowColorScheme(for date: Date) -> ColorScheme {
        let hour = Calendar.current.component(.hour, from: date)
        return (7 <= hour && hour < 19) ? .light : .dark
    }
}

/// Coordinates stored ON DEVICE ONLY for the System
/// appearance's sunrise/sunset (Patch 100 Delta 2). Written by
/// Settings via `UserDefaults` (keys `platonSolarLatitude`,
/// `platonSolarLongitude`, `platonSolarLocationStored`); read by
/// `PlatonApp` through `@AppStorage` on the same keys. Never
/// transmitted, never logged, no history kept — a new fix
/// overwrites the one stored pair.
struct PlatonSolarLocation: Equatable {
    let latitude: Double
    let longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

/// Sunrise/sunset from the standard NOAA solar-position
/// approximation (the low-precision algorithm published by
/// NOAA's Solar Calculator / Meeus): geometric mean longitude,
/// equation of center, apparent longitude, declination, and
/// equation of time, with the standard 90.833° zenith (solar
/// radius + atmospheric refraction). Pure arithmetic on the
/// stored coordinates, the device-local calendar day, and the
/// device timezone — no network, no new dependencies. Times
/// are absolute `Date`s, so no explicit UTC-offset handling is
/// needed beyond deriving the day from the device calendar.
/// Returns `nil` (caller falls back to the fixed window) when
/// the sun never rises or never sets that day (polar
/// day/night), the coordinates are invalid, or any intermediate
/// value is non-finite — never crashes, never leaves the theme
/// undefined. Accuracy is within a few minutes, which is all a
/// light/dark switch needs.
enum PlatonSolarCalculation {
    static func sunriseSunset(for date: Date, location: PlatonSolarLocation) -> (sunrise: Date, sunset: Date)? {
        guard location.isValid else { return nil }
        // The UTC midnight starting the device-local calendar
        // day: the NOAA formulas are defined from 0h UT.
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone.gmt
        let utcMidnight = utcCalendar.startOfDay(for: Calendar.current.startOfDay(for: date))
        let julianDay = utcMidnight.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let centuries = (julianDay - 2_451_545) / 36_525
        let meanLongitude = positiveRemainder(280.46646 + centuries * (36_000.76983 + centuries * 0.0003032), 360)
        let meanAnomaly = 357.52911 + centuries * (35_999.05029 - 0.0001537 * centuries)
        let eccentricity = 0.016708634 - centuries * (0.000042037 + 0.0000001267 * centuries)
        let center = sinDegrees(meanAnomaly) * (1.914602 - centuries * (0.004817 + 0.000014 * centuries))
            + sinDegrees(2 * meanAnomaly) * (0.019993 - 0.000101 * centuries)
            + sinDegrees(3 * meanAnomaly) * 0.000289
        let trueLongitude = meanLongitude + center
        let omega = 125.04 - 1934.136 * centuries
        let apparentLongitude = trueLongitude - 0.00569 - 0.00478 * sinDegrees(omega)
        let meanObliquity = 23 + (26 + (21.448 - centuries * (46.815 + centuries * (0.00059 - centuries * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cosDegrees(omega)
        let declination = asin(sinDegrees(obliquity) * sinDegrees(apparentLongitude)) * 180 / .pi
        let y = pow(tanDegrees(obliquity / 2), 2)
        let equationOfTime = 4 * (180 / .pi) * (
            y * sinDegrees(2 * meanLongitude)
            - 2 * eccentricity * sinDegrees(meanAnomaly)
            + 4 * eccentricity * y * sinDegrees(meanAnomaly) * cosDegrees(2 * meanLongitude)
            - 0.5 * y * y * sinDegrees(4 * meanLongitude)
            - 1.25 * eccentricity * eccentricity * sinDegrees(2 * meanAnomaly)
        )
        let zenith = 90.833
        let denominator = cosDegrees(location.latitude) * cosDegrees(declination)
        guard denominator != 0 else { return nil }
        let cosHourAngle = (cosDegrees(zenith) - sinDegrees(location.latitude) * sinDegrees(declination)) / denominator
        guard cosHourAngle.isFinite, (-1...1).contains(cosHourAngle) else { return nil }
        let hourAngle = acos(cosHourAngle) * 180 / .pi
        // Longitude is east-positive: Ridgefield Park is about
        // -74, which the signs below handle (verified by hand
        // against known December sunrise/sunset — see report).
        let sunriseMinutes = 720 - 4 * (location.longitude + hourAngle) - equationOfTime
        let sunsetMinutes = 720 - 4 * (location.longitude - hourAngle) - equationOfTime
        guard sunriseMinutes.isFinite, sunsetMinutes.isFinite, sunriseMinutes < sunsetMinutes else { return nil }
        return (
            sunrise: utcMidnight.addingTimeInterval(sunriseMinutes * 60),
            sunset: utcMidnight.addingTimeInterval(sunsetMinutes * 60)
        )
    }

    private static func positiveRemainder(_ value: Double, _ divisor: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }

    private static func sinDegrees(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
    private static func cosDegrees(_ degrees: Double) -> Double { cos(degrees * .pi / 180) }
    private static func tanDegrees(_ degrees: Double) -> Double { tan(degrees * .pi / 180) }
}

/// One-shot location access for sunrise/sunset (Patch 100
/// Delta 2). Asks for When-In-Use authorization only, fetches a
/// single fix, and never stores, logs, or transmits anything
/// itself — the caller saves the coordinates on device. No
/// background location, no location history, no Always
/// authorization. Coarse (3 km) accuracy is deliberate: it
/// shifts sunrise/sunset by seconds, and keeps the stored
/// coordinates vague.
final class PlatonSolarLocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    // Patch 108: default overwritten in init, before any
    // observer can attach (the static `authorizationStatus()`
    // is deprecated since iOS 14; the instance property
    // cannot be read before super.init).
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined

    /// Called once per granted location fix. The caller saves
    /// the coordinates on device; this provider never stores,
    /// logs, or transmits them.
    var onLocation: ((CLLocationCoordinate2D) -> Void)?

    private let manager = CLLocationManager()

    override init() {
        super.init()
        // Patch 108: instance property (see above).
        authorizationStatus = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    /// Re-reads the current authorization state (e.g. after the
    /// user returns from iPhone Settings). Read-only: never
    /// prompts.
    func refreshAuthorizationStatus() {
        authorizationStatus = manager.authorizationStatus
    }

    /// The single entry point for asking. Prompts only while the
    /// status is `.notDetermined`; a denied/restricted status is
    /// never re-prompted, and an already-authorized status just
    /// fetches one fresh fix. Never requests Always
    /// authorization.
    func requestLocationOnce() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        // A fresh grant fetches one fix immediately, so tapping
        // System once is enough: grant -> fix -> saved
        // coordinates, with no second tap.
        if manager.authorizationStatus == .authorizedWhenInUse
            || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate,
              coordinate.latitude.isFinite, coordinate.longitude.isFinite else { return }
        onLocation?(coordinate)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix (e.g. no signal): stay on the fixed-window
        // fallback. Nothing is stored and nothing is retried
        // automatically — the Update row re-runs the request.
    }
}

// MARK: - Shared field background

/// The Liquid Glass field every tab sits on: a 170deg gradient with
/// two radial glows, painted once over the whole window. Light: pale
/// blue (#a9cdf3 -> #c3def7 -> #d8ebfc). Dark: deep blue (#123058 ->
/// #0a1a2f -> #071426). Sheets keep their own opaque background and
/// do not use it.
/// The gradient-stop RGBs below (and in `PlatonCardBackground`)
/// are deliberate sampled values, not tokens (Patch 206,
/// W7-40): they are the field/card glass itself, scheme-
/// branched, and no surface reuses them as a fill color.
struct PlatonField: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    /// Patch 414: the status-bar strip in MainTabView paints
    /// a clipped top slice of a full-height field and needs
    /// exact sizing, so it opts out of the safe-area
    /// expansion every page background wants.
    var expandsIntoSafeArea = true

    var body: some View {
        if expandsIntoSafeArea {
            // Patch 434: window-anchored. Every page paints
            // its own field, and each copy used to stretch
            // the gradient across its HOST's frame — a tab
            // page ends above the floating tab bar / return
            // pill inset, so its gradient reached the
            // lightest bottom stop at the page edge and met
            // the root field's mid-gradient below it: the
            // hard seam / "card" strip behind the pill
            // (Dec 21 11:51 PM screenshot, still there after
            // Patches 413/427/428/432/433 resized the pill
            // and painted the strip). Now the field is
            // always drawn at WINDOW size, offset back to
            // the window origin, so every copy is the same
            // slice of one full-window gradient and copies
            // meet seamlessly wherever a host frame ends.
            // The drawing overflows the host frame (nothing
            // clips a background), staying opaque across
            // the whole window for push/pop/tab cuts.
            GeometryReader { geo in
                let window = UIScreen.main.bounds.size
                let origin = geo.frame(in: .global).origin
                // Patch 581 (ghost root): the window anchor
                // must never uncover the host. Mid-push the
                // incoming page's origin.x is positive
                // (~130pt in Michael's Dec 27 10:12 PM
                // video); offsetting by -origin.x shifted
                // the field off the page's right side,
                // leaving black nav background and the
                // outgoing page showing beside it — the
                // ghost. Anchor only against negative
                // origins (parallax-out / reserve strips);
                // a page entering from right/below keeps
                // its field covering it whole, and the
                // opaque base under it paints any residual
                // gap `bg`, never black, never see-through.
                ZStack {
                    PlatonColor.bg
                    field
                        .frame(width: window.width, height: window.height)
                        // Patch 591: x travels WITH the page.
                        // Window-pinning x made the outgoing
                        // background stand still while its
                        // content parallaxed, decoupling seam
                        // from content (Dec 27 11:54 PM video).
                        // Window-width frame still covers host.
                        .offset(x: 0, y: -min(origin.y, 0))
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        } else {
            field
        }
    }

    private var field: some View {
        ZStack {
            // Patch 272 (ghost round 3): opaque base under the
            // gradient, full-frame. A page background must be
            // opaque across the whole screen or the outgoing
            // screen shows through the incoming one during
            // push/pop/tab transitions (semi-transparent double
            // image in the Dec 16 video). The gradient stops
            // are alpha-1, but as a `.background` the field was
            // sized by its host's proposal; the base + max frame
            // guarantee coverage regardless of host.
            PlatonColor.bg
            LinearGradient(
                stops: fieldStops,
                startPoint: UnitPoint(x: 0.5, y: 0),
                endPoint: UnitPoint(x: 0.65, y: 1)
            )
            RadialGradient(
                colors: [glowTop, .clear],
                // Patch 73 (SH-15): governing `--field-bg` glow
                // centre (L197/L268): 88% across, −8% up. The
                // 320pt end radius stays a fixed approximation of
                // the reference's relative 115%×55% / 60% fade.
                center: UnitPoint(x: 0.88, y: -0.08),
                startRadius: 0,
                endRadius: 320
            )
            RadialGradient(
                colors: [glowLeft, .clear],
                // Patch 73 (SH-15): governing `--field-bg` glow
                // centre (L197/L268): −12% across, 4% down.
                center: UnitPoint(x: -0.12, y: 0.04),
                startRadius: 0,
                endRadius: 320
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fieldStops: [Gradient.Stop] {
        // Patch 561: under Increase Contrast the field
        // flattens away from the text — Light stops rise
        // one step (the top stop was the one surface
        // normal-mode text could not clear 4.5:1 on),
        // Dark stops sink one step.
        let increased = colorSchemeContrast == .increased
        if colorScheme == .dark {
            if increased {
                return [
                    .init(color: Color(red: 0.039, green: 0.102, blue: 0.184), location: 0),
                    .init(color: Color(red: 0.027, green: 0.078, blue: 0.149), location: 0.45),
                    .init(color: Color(red: 0.016, green: 0.051, blue: 0.102), location: 1),
                ]
            }
            return [
                .init(color: Color(red: 0.071, green: 0.188, blue: 0.345), location: 0),
                .init(color: Color(red: 0.039, green: 0.102, blue: 0.184), location: 0.45),
                .init(color: Color(red: 0.027, green: 0.078, blue: 0.149), location: 1),
            ]
        }
        if increased {
            return [
                .init(color: Color(red: 0.765, green: 0.871, blue: 0.969), location: 0),
                .init(color: Color(red: 0.843, green: 0.914, blue: 0.980), location: 0.45),
                .init(color: Color(red: 0.886, green: 0.938, blue: 0.986), location: 1),
            ]
        }
        return [
            .init(color: Color(red: 0.663, green: 0.804, blue: 0.953), location: 0),
            .init(color: Color(red: 0.765, green: 0.871, blue: 0.969), location: 0.45),
            .init(color: Color(red: 0.847, green: 0.922, blue: 0.988), location: 1),
        ]
    }

    private var glowTop: Color {
        // Patch 561: glows that lighten Dark / darken
        // Light pull back under Increase Contrast.
        let increased = colorSchemeContrast == .increased
        return colorScheme == .dark
            ? Color(red: 0.376, green: 0.647, blue: 0.980).opacity(increased ? 0.10 : 0.22)
            : Color.white.opacity(0.5)
    }

    private var glowLeft: Color {
        let increased = colorSchemeContrast == .increased
        return colorScheme == .dark
            ? Color(red: 0.290, green: 0.639, blue: 0.910).opacity(increased ? 0.07 : 0.16)
            : Color(red: 0.376, green: 0.647, blue: 0.980).opacity(increased ? 0.12 : 0.28)
    }
}

/// Patch 627 (user, Dec 29, 2026): the opaque pinned-header
/// band. A header pinned above a ScrollView (Exercise
/// Library search + All/Muscle/Health pill) left a thin
/// full-width sliver of the scrolling card visible in the
/// few points between the pill row's bottom edge and the
/// scroll clip — the card sliced at the clip, detached
/// under the pill. This band paints the exact slice of
/// the window field that belongs at its own frame (the
/// field drawn at window size, offset back to the window
/// origin), so it is invisible at rest in Light and Dark
/// and scrolling content disappears under it, the way
/// Apple's pinned list headers clip. Size it with
/// `.frame(height:)` at the call site; it never takes
/// touches.
///
/// Patch 640 (Dec 29, 2026, sliver mockup panel 3): the
/// band is now a fade band pinned to the ScrollView's own
/// top edge. 627's fully opaque band hung below the
/// header, moving the effective clip edge 12pt down to an
/// invisible edge 16pt below the visual pill — a scrolling
/// card's slice reappeared hard-edged there, full card
/// width (wider than the centred pill), a detached
/// floating strip. The band now stays opaque for its
/// first 12pt (the rest gap) and fades to clear over the
/// next 8pt, so slices dissolve into the field under the
/// pill — Apple's scroll-edge handling — instead of
/// reappearing at a hard invisible edge. The slice uses
/// the phone-proven large-title-bar shape (Patch 588):
/// explicit slice frame INSIDE the GeometryReader, then
/// `.clipped()`; no reliance on a call-site offset.
struct PlatonHeaderBand: View {
    var body: some View {
        GeometryReader { geo in
            let window = UIScreen.main.bounds.size
            let origin = geo.frame(in: .global).origin
            // Opaque through the 12pt rest gap, clear by
            // the band's bottom edge (20pt at the call
            // site): the fade is the last 8pt, whatever
            // height the caller gives the band.
            let height = max(geo.size.height, 1)
            let fadeStart = max(
                (height - PlatonLayout.space8) / height, 0)
            PlatonField(expandsIntoSafeArea: false)
                .frame(width: window.width, height: window.height)
                .offset(x: -origin.x, y: -origin.y)
                .frame(
                    width: geo.size.width,
                    height: geo.size.height,
                    alignment: .top)
                .clipped()
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: fadeStart),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Icon fill rule (Patch 736, HIG P3)
//
// One rule, written down so new surfaces cannot drift:
// outline glyph = action / navigation (chevron, pencil,
// trash, plus); filled glyph = earned / state (trophy.fill,
// star.fill, checkmark.circle.fill for a completed day).
// Selected tab = pill + accent colour, glyph stays outline
// (never double-signal with fill). `info.circle` stays the
// one technical-term affordance. System idioms keep their
// system form even when filled (search-field clear button,
// photo-remove badge). Philosopher avatar: brand / app
// icon / empty states only, never exercise cards.

/// Patch 736 (HIG color/material, option B — Michael
/// confirmed the ghost soft fade Jan 1, 2027): the soft
/// scroll-edge fade, CONTENT ONLY. A slice of the same
/// window-anchored `PlatonField` every page sits on
/// (the Patch 414/588/640 technique), masked by a
/// gradient so scrolling rows dissolve into the field
/// as they reach the chrome instead of being sliced
/// flat by it. The tab pill and title bars stay 100%
/// opaque `surfaceSolid`/field — no text can ever read
/// through them, so the 352/562/579 ghost-through class
/// cannot return; this strip sits in the content area
/// beside the chrome, never inside it. Named child view
/// (view-type-depth rule): callers add one overlay node,
/// the scroll content's type does not deepen. Pointer-
/// events none, no layout effect, no scroll writes —
/// place-keeping (525) is untouched. Reduce
/// Transparency drops it entirely (today's hard edge,
/// and an instant on-device A/B). Increase Contrast
/// shortens it (52 -> 32pt) and strengthens the ramp,
/// matching the HC token variants. `strength` lets a
/// caller tie it to scroll position (0 at rest, so a
/// resting page is pixel-identical to before); the
/// bottom shell fade passes the default 1 with a ramp
/// concentrated in its last stretch.
struct PlatonScrollEdgeFade: View {
    enum Edge { case top, bottom }
    let edge: Edge
    var strength: CGFloat = 1
    @Environment(\.accessibilityReduceTransparency)
    private var reduceTransparency
    @Environment(\.colorSchemeContrast)
    private var colorSchemeContrast

    private var increasedContrast: Bool {
        colorSchemeContrast == .increased
    }
    private var height: CGFloat {
        // Patch 737: bottom strip shorter (see the token
        // note) so resting last rows stay out of it.
        switch (edge, increasedContrast) {
        case (.top, false): return PlatonLayout.scrollEdgeFadeHeight
        case (.top, true): return PlatonLayout.scrollEdgeFadeHeightHC
        case (.bottom, false): return PlatonLayout.scrollEdgeFadeHeightBottom
        case (.bottom, true): return PlatonLayout.scrollEdgeFadeHeightBottomHC
        }
    }

    var body: some View {
        if reduceTransparency || strength <= 0 {
            Color.clear.frame(height: 0)
        } else {
            GeometryReader { geo in
                let window = UIScreen.main.bounds.size
                let origin = geo.frame(in: .global).origin
                PlatonField(expandsIntoSafeArea: false)
                    .frame(width: window.width,
                           height: window.height)
                    .offset(x: -origin.x, y: -origin.y)
                    .frame(width: geo.size.width,
                           height: geo.size.height,
                           alignment: .top)
                    .clipped()
                    .mask { ramp }
            }
            .frame(height: height)
            .opacity(strength)
            .allowsHitTesting(false)
        }
    }

    /// Opaque at the chrome edge, clear into the
    /// content. Patch 737: the top ramp softens — it now
    /// occupies the chrome-side 70% of the 52pt strip
    /// (~36pt, was 45%/~23pt), so rows dissolve gradually
    /// instead of still slicing hard in the last stretch
    /// (736 Simulator note). The bottom ramp occupies
    /// the chrome-side 75% of its shorter 28pt strip
    /// (~21pt). Increase Contrast keeps a shorter strip
    /// with a harder ramp in both cases.
    private var ramp: LinearGradient {
        let clearRun: CGFloat
        switch (edge, increasedContrast) {
        case (.top, false): clearRun = 0.30
        case (.top, true): clearRun = 0.45
        // Patch 740: bottom ramp clear through its
        // upper half — a resting last row's bottom
        // (one gap above the pill, mid-strip) sits in
        // the clear zone and is never washed; only
        // the last stretch before the pill dissolves.
        case (.bottom, false): clearRun = 0.55
        case (.bottom, true): clearRun = 0.40
        }
        let stops: [Gradient.Stop] = edge == .top
            ? [.init(color: .black, location: 0),
               .init(color: .clear, location: 1 - clearRun),
               .init(color: .clear, location: 1)]
            : [.init(color: .clear, location: 0),
               .init(color: .clear, location: clearRun),
               .init(color: .black, location: 1)]
        return LinearGradient(
            stops: stops, startPoint: .top, endPoint: .bottom)
    }
}

/// Patch 736: reports how far a scroll view has travelled
/// from its top edge, quantized to quarter steps so the
/// top fade re-renders at most four times per fade-in
/// instead of every scroll frame (the Patch 579/593
/// scroll-path lesson). Read-only: nothing writes back
/// into the scroll view, so place-keeping is untouched.
/// Below iOS 18 there is no report and the fade stays
/// off — today's hard edge, never a resting wash.
private struct PlatonScrollEdgeReporter: ViewModifier {
    @Binding var strength: CGFloat
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(
                for: CGFloat.self
            ) { geo in
                // Patch 740: full strength by 8pt of
                // travel, not 28. At 28 the fade was
                // only ~1/3 strength when content
                // reached the chrome edge, so rows
                // still sliced sharp under the bar
                // (Jan 2 Simulator: schedule title cut
                // mid-glyph). The spatial ramp does
                // the softening; strength must already
                // be full when content touches the edge.
                min(max((geo.contentOffset.y
                    + geo.contentInsets.top) / 8, 0), 1)
            } action: { _, value in
                let quantized = (value * 4).rounded() / 4
                if quantized != strength {
                    strength = quantized
                }
            }
        } else {
            content
        }
    }
}

// MARK: - Shared components (one primary + one secondary button hierarchy everywhere; the compact row size below shares the same fills)

/// The shared card gradient (`--card-bg`, §1.4) on its own, for
/// `PlatonCard`. The sheet-back circle does NOT use it: the
/// governing later unified rule L2619 gives `.sheet-back` a
/// surface-2 fill (Patch 67, V-04). Shadow, border, blur, and
/// padding live on `PlatonCard`, not here.
struct PlatonCardBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        LinearGradient(
            stops: [
                // Patch 293.1: flatter — near-solid, no nested-box sheen.
                // Patch 352 (ghost scroll, app-wide): OPAQUE
                // stops — the old translucent white (0.04 Dark /
                // 0.37-0.44 Light) composited over the moving
                // field on every scroll frame and left ghost
                // trails/doubling behind scrolling cards. These
                // stops are that composite precomputed over the
                // mid-field/sheetBg, so the resting look is the
                // same family and scrolling is a plain opaque
                // layer move.
                .init(color: colorScheme == .dark
                      ? Color(red: 0.110, green: 0.176, blue: 0.278)
                      : Color(red: 0.894, green: 0.937, blue: 0.984), location: 0),
                .init(color: colorScheme == .dark
                      ? Color(red: 0.102, green: 0.168, blue: 0.267)
                      : Color(red: 0.878, green: 0.925, blue: 0.980), location: 0.55),
                .init(color: colorScheme == .dark
                      ? Color(red: 0.098, green: 0.165, blue: 0.263)
                      : Color(red: 0.867, green: 0.918, blue: 0.976), location: 1),
            ],
            startPoint: UnitPoint(x: 0.35, y: 0),
            endPoint: UnitPoint(x: 0.65, y: 1)
        )
    }
}

/// Patch 206 (F165): the one card, three densities — surfaces
/// pick a density instead of hand-rolling card geometry
/// (the old `WkCard` / `ProgressFlatTile` clones were
/// migrated onto `.row` / `.flat` in Patch 206 and deleted).
/// - `regular`: the long-standing card — pad
///   `cardPadV`/`cardPadH`, `radiusL`, glass gradient +
///   material, glass-line border, `.card` shadow, top inset
///   highlight. Default; every existing call site unchanged.
/// - `row`: row-card form — pad `rowPadV`/`cardPadH`,
///   `radiusRow`, same glass/shadow (Dark 40/18 included);
///   `highlighted: true` swaps the border to volt at 0.45.
///   `verticalPadding` overrides the 9pt (expanded rows pass
///   16); `minHeight` floors the row.
/// - `flat`: flat tile — pad `cardPadV`/`cardPadH`,
///   `radiusS`, caller `flatFill` (default `surface`), NO
///   border/shadow/material/highlight. Padding overrides
///   exist for tiles that already carry their own values.
enum PlatonCardDensity {
    case regular
    case row
    case flat
}

struct PlatonCard<Content: View>: View {
    var density: PlatonCardDensity = .regular
    var highlighted: Bool = false
    var flatFill: Color? = nil
    var verticalPadding: CGFloat? = nil
    var horizontalPadding: CGFloat? = nil
    var minHeight: CGFloat? = nil
    let content: Content

    init(
        density: PlatonCardDensity = .regular,
        highlighted: Bool = false,
        flatFill: Color? = nil,
        verticalPadding: CGFloat? = nil,
        horizontalPadding: CGFloat? = nil,
        minHeight: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.density = density
        self.highlighted = highlighted
        self.flatFill = flatFill
        self.verticalPadding = verticalPadding
        self.horizontalPadding = horizontalPadding
        self.minHeight = minHeight
        self.content = content()
    }

    private var radius: CGFloat {
        switch density {
        case .regular: return PlatonLayout.radiusL
        case .row: return PlatonLayout.radiusRow
        case .flat: return PlatonLayout.radiusS
        }
    }

    private var padV: CGFloat {
        if let verticalPadding { return verticalPadding }
        return density == .row ? PlatonLayout.rowPadV : PlatonLayout.cardPadV
    }

    private var padH: CGFloat {
        horizontalPadding ?? PlatonLayout.cardPadH
    }

    var body: some View {
        content
            .padding(.vertical, padV)
            .padding(.horizontal, padH)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .modifier(PlatonCardChrome(
                density: density,
                highlighted: highlighted,
                flatFill: flatFill,
                radius: radius
            ))
    }
}

/// Card chrome (fill/clip/shadow/border) per density, split
/// out so `PlatonCard.body` stays one shallow chain.
private struct PlatonCardChrome: ViewModifier {
    let density: PlatonCardDensity
    let highlighted: Bool
    let flatFill: Color?
    let radius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if density == .flat {
            content
                .background(flatFill ?? PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                // Patch 59 (D-30): backdrop-blur/material
                // equivalent of `--card-blur: blur(22px)
                // saturate(1.5)`. The material sits BEHIND the
                // gradient (later backgrounds stack behind
                // earlier ones), so the verified-clean
                // gradient stops are unchanged and the field
                // behind the card is blurred through them.
                // SwiftUI has no saturate(1.5) equivalent —
                // the material's own saturation applies.
                // Patch 265 (P1-16): gated on the single
                // `PlatonGlass.usesBackdropMaterial` token,
                // defaulting to the lighter test value (no
                // backdrop blur; clear fill costs no pass).
                // Flip that token to A/B or revert — see
                // PlatonGlass for how to judge it on device.
                // Patch 352: material branch removed outright
                // (was gated off since Patch 265) — no backdrop
                // blur anywhere in card chrome.
                .background(Color.clear)
                .background(PlatonCardBackground())
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                // Patch 206 (W7-32): the shared `.card` shadow
                // (Light navy 0.13/34/14, Dark black
                // 0.35/40/18 — Patch 120 geometry, now named).
                .platonShadow(.card)
                // Patch 59 (D-30): SwiftUI has no inset
                // shadow, so the `--card-shadow` inset
                // `0 1px 0` highlight is a 1pt top-edge line
                // in the inset color (white 0.75 Light / 0.14
                // Dark), inset horizontally by the corner
                // radius so it spans exactly the straight top
                // edge. It is an approximation of the target
                // value, not a true inset shadow — device
                // check pending.
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: PlatonLayout.radius1, style: .continuous)
                        .fill(insetHighlightColor)
                        .frame(height: 1)
                        .padding(.horizontal, radius)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(borderColor, lineWidth: 1)
                )
        }
    }

    private var borderColor: Color {
        // Patch 206 (F165): the highlighted row-card border —
        // volt at 0.45, the value the row cards already used.
        highlighted ? PlatonColor.volt.opacity(0.45) : PlatonColor.line
    }

    private var insetHighlightColor: Color {
        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.75)
    }
}

struct PlatonButtonStyle: ButtonStyle {
    var isPrimary: Bool
    /// Patch 67 (V-01): the secondary split. `false` (default) is
    /// `.plainbtn` (surface + link text); `true` is
    /// `.logbtn.ghost` (surface + text). The background is surface
    /// in both variants — only the text color differs. Existing
    /// call sites pass no value and keep plain behavior.
    var isGhost: Bool = false
    /// Patch 558 (Apple-feel #3): the destructive split.
    /// `true` keeps the secondary surface capsule exactly
    /// and inks the label `danger` — Discard/Clear in a
    /// footer pair reads red like every other destructive
    /// verb, never accent-blue. Primary ignores it: a
    /// destructive action is never the blue primary.
    var isDanger: Bool = false

    // Patch 59 (D-31): the disabled state reads through the
    // environment — `ButtonStyleConfiguration` carries no enabled
    // flag. Disabled renders at 0.45 opacity (reference
    // `:disabled`); pressed stays 0.8. CI/device must confirm the
    // environment value reaches the style; there is no local
    // compile check for it here.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .platonFont(PlatonType.body, weight: .bold)
            // Patch 93.1 (G4): total height is 44pt — the user
            // asked for the pill smaller ("a bit too big"), and
            // the change lands here, at the shared source, so
            // every full-width primary/secondary pill in the
            // app shrinks together. 10pt vertical / 20pt
            // horizontal padding inside the frame, then
            // `minHeight: 44` (the 44pt floor governs: label
            // ~21pt + 20pt padding = ~41pt). The pre-Patch-59
            // construction put 12pt vertical padding AFTER a
            // 52pt frame, rendering 76pt tall. This
            // horizontal padding MUST stay before `.frame` /
            // `.background` / `.clipShape`: it insets the label
            // within the full-width capsule (20pt each side, the
            // page-margin token). Padding added AFTER
            // `.frame(maxWidth: .infinity)` would instead widen the
            // button past the margins. Callers must not add a
            // second horizontal inset on top of this style.
            .padding(.horizontal, PlatonLayout.margin)
            .padding(.vertical, PlatonLayout.space10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                Group {
                    if isPrimary {
                        PlatonGradient.primaryButton
                    } else {
                        // Patch 59 (D-31) as split by Patch 67
                        // (V-01): secondary is the `.plainbtn` /
                        // `.logbtn.ghost` pair — surface fill in
                        // both; link text for `.plainbtn`
                        // (`isGhost: false`, the default) and
                        // text for `.logbtn.ghost` (`isGhost:
                        // true`, L814) — NOT surface-2 +
                        // `.primary` text. (Patch 156 deleted
                        // `PlatonCompactButtonStyle`, zero call
                        // sites; Hydration's create-custom-drink
                        // row uses a plain button, not this style.)
                        PlatonColor.surface
                    }
                }
            )
            .foregroundStyle(isPrimary ? PlatonColor.buttonInk : (isDanger ? PlatonColor.danger : (isGhost ? PlatonColor.text : PlatonColor.accent)))
            .clipShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? PlatonOpacity.pressed : 1) : PlatonOpacity.disabled)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

extension Button {
    func platonPrimary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: true)) }
    func platonSecondary() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: false)) }
    /// Patch 558: secondary capsule, danger ink — the
    /// footer-pair destructive look (Discard beside Save,
    /// Clear date). Dialogs use `.platonDanger()` instead.
    func platonDangerPill() -> some View { buttonStyle(PlatonButtonStyle(isPrimary: false, isDanger: true)) }
}

extension View {
    /// Shared text-field styling (Patch 206, F227): restyled
    /// to the `PlatonTextInput` geometry — body semibold,
    /// `PlatonColor.text` ink, padding 13v/14h, `surface`
    /// fill, `radiusS`, no stock `.roundedBorder`. Name and
    /// API unchanged, so existing call sites pick up the one
    /// field look; new name/text fields still prefer
    /// `PlatonTextInput`, numbers `PlatonPInput`, search
    /// `PlatonSearchField`.
    func platonField() -> some View {
        platonFont(PlatonType.body, weight: .semibold)
            .foregroundStyle(PlatonColor.text)
            .padding(.vertical, PlatonLayout.space11)
            .frame(minHeight: PlatonLayout.hitTarget)
            .padding(.horizontal, PlatonLayout.pillPadH)
            .background(PlatonColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
    }
}

/// Patch 206 (F228): chip fill kinds — one capsule label for
/// every badge/pill surface (the old `ProgressPill` clone
/// migrates onto `.plain` / `.soft`).
/// - `soft`: ink at 0.15 fill, ink text (the long-standing
///   chip; explicit `background` still wins).
/// - `plain`: `surfaceSecondary` fill, `PlatonColor.text`
///   ink.
/// - `solid`: full ink fill, `buttonInk` text.
enum PlatonChipKind {
    case soft
    case plain
    case solid
}

/// Patch 726/724.1: the ONE info circle for technical
/// wording (Michael, Jan 1, 2027: explainer behind the
/// little "i" beside Recommendation). Small muted glyph
/// in a 44pt hit target; explanation is a native alert.
/// Rebuilt on the true 711 base — the 724 zip's Design
/// came from the stale pre-revert local tree and carried
/// Patch 681 fill helpers plus other reverted hunks;
/// 724.1 strips all of that, keeping only the TDEE
/// hunks and this component 726/727 call.
struct PlatonInfoButton: View {
    var title: String
    var message: String
    var accessibilityLabel: String
    var glyphAlignment: Alignment = .leading
    /// Patch 738: compact 20pt frame for inline-after-title
    /// placement (mesocycle card); default 44pt hit target.
    var compact: Bool = false
    @State private var showInfo = false

    var body: some View {
        Button {
            showInfo = true
        } label: {
            Image(systemName: "info.circle")
                .platonFont(PlatonType.caption, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .frame(width: compact ? 20 : PlatonLayout.hitTarget,
                       height: compact ? 20 : PlatonLayout.hitTarget,
                       alignment: compact ? .center : glyphAlignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel(accessibilityLabel)
        // Patch 728: scoped accent tint — Done blue
        // (the glyph's muted ink is explicit, unchanged).
        .tint(PlatonColor.accent)
        .alert(title, isPresented: $showInfo) {
            Button("Done", role: .cancel) {}
        } message: {
            Text(message)
        }
    }
}

struct PlatonChip: View {
    let text: String
    var color: Color = PlatonColor.accent
    /// Patch 67 (V-18): the shared chip now follows `.mchip`
    /// (L710) — NO letter-spacing, NO uppercase, tabular
    /// numerals. `uppercase` is kept (default `false`) only so
    /// the existing `uppercase: false` call sites keep compiling
    /// and a `.pill`-style (L618: uppercase + 0.04em tracking)
    /// consumer can opt back in explicitly; no call site in the
    /// tree passes `true` today. The single `color` is the text
    /// ink; the fill defaults to that color at 0.15 opacity.
    /// For the `.mchip.cal` pairing (L711: link-soft fill +
    /// link-light text), pass `background: PlatonColor.linkSoft`
    /// with `color: PlatonColor.linkLight` — the component
    /// cannot infer the Cal variant from the ink alone.
    var uppercase: Bool = false
    var background: Color? = nil
    /// Patch 206 (F228): optional leading SF Symbol, rendered
    /// at the chip's caption-bold size (the `ProgressPill`
    /// icon slot).
    var systemImage: String? = nil
    /// Patch 206 (F228): fill kind; default `.soft` preserves
    /// every existing call site exactly.
    var kind: PlatonChipKind = .soft
    /// Patch 216 (user, Dec 13, 2026): optional fixed column
    /// width for tabular chip rows (meal macro pills) — the
    /// capsule stretches to at least this width and the label
    /// centers, so columns align across rows instead of each
    /// pill sizing to its own text. Nil (default) preserves
    /// content-sized geometry at every existing call site.
    var minWidth: CGFloat? = nil
    /// Patch 216: horizontal padding, defaulting to the
    /// `.mchip` 9pt; tabular rows pass a tighter value so
    /// fixed columns fit beside a long meal name.
    var horizontalPadding: CGFloat = 12

    private var fill: Color {
        if let background { return background }
        switch kind {
        case .soft: return color.opacity(0.15)
        case .plain: return PlatonColor.surfaceSecondary
        case .solid: return color
        }
    }

    private var ink: Color {
        switch kind {
        case .soft: return color
        case .plain: return PlatonColor.text
        case .solid: return PlatonColor.buttonInk
        }
    }

    var body: some View {
        // Patch 67 (V-18): `.mchip` geometry — 11pt/700, 9pt
        // horizontal padding, 4pt vertical padding, Capsule,
        // tabular numerals, no letter-spacing, no uppercase.
        // (Patch 59's `.pill` reading — uppercase + 0.44pt
        // tracking — is superseded here for every consumer; see
        // the Patch 67 report flag on the `.pill` consumers.
        // Patch 206: the 0.44 survives as `trackingCaption`
        // for the explicit `uppercase: true` opt-in.)
        HStack(spacing: PlatonLayout.space6) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(uppercase ? text.uppercased() : text)
                .tracking(uppercase ? PlatonType.trackingCaption : 0)
        }
        .lineLimit(1) // Patch 40: a chip's label never wraps.
        // Patch 216: under squeeze the label shrinks slightly
        // instead of truncating ("110 Cal" read "110…").
        .minimumScaleFactor(0.8)
        .platonFont(PlatonType.caption, weight: .bold)
        .monospacedDigit()
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, PlatonLayout.space4)
        .frame(minWidth: minWidth)
        .background(fill)
        .foregroundStyle(ink)
        .clipShape(Capsule())
    }
}

struct PlatonSectionHeader: View {
    let title: String
    var trailing: String?
    /// Custom trailing view (Patch 107.2, F47): AnyView-erased so
    /// the String-trailing call sites are untouched.
    var trailingView: AnyView?
    /// Patch 206 (F222): space above the header, for surfaces
    /// whose stack gap does not already provide it (Settings /
    /// Hydration headings migrate onto this). Default 0 keeps
    /// every existing call site's geometry.
    var topPadding: CGFloat = 0
    init(title: String, trailing: String? = nil, topPadding: CGFloat = 0) {
        self.title = title
        self.trailing = trailing
        self.trailingView = nil
        self.topPadding = topPadding
    }

    /// Trailing-view initializer (Patch 107.2, F47): same
    /// `.card-head` spec; the view replaces the muted label.
    init<Content: View>(title: String, topPadding: CGFloat = 0, @ViewBuilder trailing: () -> Content) {
        self.title = title
        self.trailing = nil
        self.trailingView = AnyView(trailing())
        self.topPadding = topPadding
    }

    var body: some View {
        // Patch 59 (D-34): `.card-head` — title body bold with
        // `trackingSection`, trailing muted sub medium, `gap`
        // bottom margin. (Patch 206: the trailing ink is
        // `muted`; an earlier comment here wrongly said faint.)
        // Patch 314 (user, Dec 18, 2026): the row is ALWAYS
        // `hitTarget` (44pt) tall, title centred — the uniform
        // look. Patch 313 made this an opt-in for Dashboard
        // "Today" (text-only headers hugged the card's top
        // corners while "This week" centred in the 44pt row
        // its chevron hit frames imposed); the user asked for
        // it everywhere, so the height is the component's own
        // spec now, not a caller option. Headers whose
        // trailing control already carries a 44pt frame
        // (filter menus, week chevrons) are unchanged; every
        // text-only header gains the same centred row.
        HStack {
            Text(title)
                .platonFont(PlatonType.body, weight: .bold)
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
            Spacer()
            if let trailingView {
                trailingView
            } else if let trailing {
                Text(trailing)
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
            }
        }
        .frame(minHeight: PlatonLayout.hitTarget)
        .padding(.top, topPadding)
        .padding(.bottom, PlatonLayout.sectionHeaderBottomTuck)
        // Patch 352 (user video, Dec 20, 2026): NO built-in
        // bottom padding. The header row is 44pt with the
        // title centred, so the title already sits ~13pt
        // above the row's bottom edge; the old extra `gap`
        // bottom pad stacked on every caller's stack spacing
        // and made header-to-rows read far wider than
        // rows-to-next-header (Log recipe: Macros/Portion/
        // Ingredients/Instructions). Stack spacing alone now
        // governs both sides symmetrically. Call sites that
        // compensated with negative bottom padding had those
        // compensations removed/rebased in the same patch,
        // so their geometry is unchanged.
    }
}

extension View {
    /// Patch 206 (F222): the one eyebrow style — footnote
    /// bold, `trackingEyebrow`, `muted` ink by default (pass
    /// `color:` for the accent eyebrow). Callers own casing;
    /// eyebrows render verbatim, so pass already-uppercased
    /// text. Apply to a `Text`.
    func platonEyebrow(color: Color = PlatonColor.muted) -> some View {
        platonFont(PlatonType.footnote, weight: .bold)
            .tracking(PlatonType.trackingEyebrow)
            .foregroundStyle(color)
    }
}

/// "Back to today" pill button (Patch 93.3): the Dashboard
/// checklist day bar's button, extracted verbatim as the one
/// shared component. The Nutrition and Hydration day pagers
/// use this same button when the viewed day is not today —
/// never a restyled lookalike (gold rule: one component per
/// hierarchy). Label, type, padding, gradient fill, ink, and
/// capsule shape are the Dashboard button's exactly; the
/// action (return the pager to today) is supplied by the
/// caller.
///
/// Patch 206 (F166): this is THE one compact primary size —
/// 36pt min-height, sub bold — deliberately smaller than the
/// 44pt page/dialog primary (`PlatonButtonStyle` /
/// `PlatonPopStartButtonStyle`), because it sits inside pager
/// chrome, not as a page action. No other compact primary
/// exists; do not add one.
struct PlatonBackToTodayButton: View {
    let action: () -> Void

    var body: some View {
        Button("Back to today", action: action)
            .platonFont(PlatonType.sub, weight: .semibold)
            .padding(.vertical, PlatonLayout.gapRow)
            .padding(.horizontal, PlatonLayout.pillPadH)
            .frame(minHeight: PlatonLayout.hitTarget)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
    }
}

/// Patch 533: the ONE undo pill (Mail undo-send pattern,
/// approved Dec 26, 2026). A covered delete happens
/// immediately — no "are you sure?" dialog — and this
/// centre holds ONE pending undo for five
/// seconds: "Deleted <name>" with an Undo button that
/// re-inserts the exact snapshot the delete captured. A
/// second delete while the pill is up REPLACES it: the first
/// delete becomes permanent (its snapshot is dropped), the
/// pill names the newest delete, and the five seconds restart
/// — one pill, one undo, never a queue. The pill is hosted
/// once in MainTabView above the return pill and tab bar, so
/// it floats over tab roots and pushed pages alike; sheets
/// and full-screen covers present above it, so a covered
/// delete inside one must dismiss it as part of the delete
/// (Patch 558: weigh-in sheet — the pill is revealed as the
/// sheet leaves, still inside its five seconds) or sit on
/// a pushed page (Patch 558: activity editor, food-entry
/// editor, check-in history). Deletes that stay inside a sheet
/// or cover (custom food/saved meal in search, notes,
/// cycle starts, live workout sets) keep their red
/// confirmation instead — see the grammar on
/// `PlatonDangerButtonStyle`. Internal,
/// never private: Nutrition/Hydration/MainTabView use it.
/// Main-thread only: every entry point is a UI action, and
/// the timer hops back to the main actor before touching
/// `item`.
final class PlatonUndoCenter: ObservableObject {
    static let shared = PlatonUndoCenter()

    struct Item: Identifiable {
        let id = UUID()
        let message: String
        /// Re-inserts the deleted record; returns whether the
        /// restore saved (a failed save rolls back and the
        /// shared save-failure alert says so).
        let restore: () -> Bool
    }

    @Published private(set) var item: Item?
    private var dismissTask: Task<Void, Never>?
    /// Patch 614: when the current pill was shown, so a
    /// navigation dismissal can tell "the user left the
    /// page the delete happened on" from "the delete
    /// itself popped its editor" (see
    /// `dismissForNavigation`).
    private var shownAt: Date?

    private init() {}

    /// Shows the pill for a delete that has ALREADY saved.
    /// Callers snapshot before deleting and call this only on
    /// a successful save, so the pill never offers to undo a
    /// delete that rolled back.
    func show(message: String, restore: @escaping () -> Bool) {
        // Patch 565 (Apple-feel #10): VoiceOver hears the
        // delete and that Undo exists — the pill is visual
        // only otherwise, and its five seconds are a trap
        // for a VoiceOver user who never knew it appeared.
        PlatonFeedback.announce("\(message) Undo available.")
        // Patch 566 (Apple-feel #13): a delete landing is a
        // physical confirmation — one light tick, here in
        // the centre so every covered delete feels the same
        // and no caller adds its own.
        PlatonHaptics.light()
        dismissTask?.cancel()
        let newItem = Item(message: message, restore: restore)
        shownAt = Date()
        withAnimation(PlatonMotion.spring) { item = newItem }
        let newID = newItem.id
        dismissTask = Task { [weak self] in
            // Patch 566 (Apple-feel #16): five seconds is a
            // trap for a VoiceOver user, who must hear the
            // announcement, find the pill, and activate Undo
            // inside it. With VoiceOver running the pill
            // stays fifteen seconds; the visual timing for
            // everyone else is unchanged.
            let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? 15 : 5
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.item?.id == newID else { return }
                withAnimation(PlatonMotion.spring) { self.item = nil }
            }
        }
    }

    /// Undo tap: clear the pill first (it can never be tapped
    /// twice), then restore inside the shared spring so the
    /// row glides back the way it glided out (Patch 520).
    func undo() {
        guard let current = item else { return }
        dismissTask?.cancel()
        dismissTask = nil
        shownAt = nil
        withAnimation(PlatonMotion.spring) {
            item = nil
            _ = current.restore()
        }
    }

    /// Swipe-away: the delete stands, the pill goes now
    /// instead of at the five-second mark.
    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        shownAt = nil
        withAnimation(PlatonMotion.spring) { item = nil }
    }

    /// Patch 614 (Dec 28 video): the pill belongs to the
    /// page the delete happened on. It used to float in
    /// the root overlay for its full five seconds no
    /// matter where the user went — delete a coffee on
    /// Hydration, tap + into Add beverage, and "Deleted
    /// Coffee · Undo" followed, sitting over the tab
    /// pill and keyboard on a page it had nothing to do
    /// with. MainTabView calls this on tab change, on
    /// any tab's push/pop, and on keyboard show: leaving
    /// the page (or starting to type) ends the undo
    /// window early; staying put keeps the exact
    /// five-second behaviour.
    ///
    /// The half-second grace is load-bearing, not a
    /// fudge: two covered deletes pop their own editor
    /// as part of the delete and THEN show the pill
    /// (food-entry editor, activity editor — `dismiss()`
    /// then `show(...)` in the same runloop). That pop
    /// reports through the same push/pop signal a frame
    /// or two later, so an unconditional navigation
    /// dismissal would kill those pills the instant
    /// they appear. A pop that lands within half a
    /// second of `show` is the delete's own; a user
    /// navigating away after reading the pill is
    /// slower than that in practice. The one leak: a
    /// tap away inside the grace window lets the pill
    /// follow, and it still expires on its own timer.
    func dismissForNavigation() {
        guard item != nil, let shownAt,
              Date().timeIntervalSince(shownAt) > 0.5 else { return }
        dismiss()
    }
}

/// Patch 533: the undo pill itself — a named child view, so
/// MainTabView's body gains one line, not another overlay
/// expression (Patch 514.1 type-check family). One shared
/// look: `surfaceSolid` capsule, glass-line stroke, the Done
/// pill's lift shadow, body type, margin-12 side inset, a
/// 44pt Undo target. Long names truncate in the message;
/// Undo never shrinks off the pill.
struct PlatonUndoPill: View {
    @ObservedObject private var center = PlatonUndoCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Patch 566 (Apple-feel #12): the pill tracks the
    /// swipe-away finger instead of sitting still and
    /// vanishing past a threshold.
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        Group {
            if let item = center.item {
                HStack(spacing: PlatonLayout.gapRow) {
                    Text(item.message)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button { center.undo() } label: {
                        Text("Undo")
                            .platonFont(PlatonType.body, weight: .bold)
                            .foregroundStyle(PlatonColor.accent)
                            .padding(.horizontal, PlatonLayout.pillPadH)
                            .frame(minHeight: PlatonLayout.hitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    // Patch 648: generic — the pill now also
                    // undoes a program activation, not only
                    // deletes. The message beside it names
                    // what is being undone.
                    .accessibilityLabel("Undo")
                }
                .padding(.leading, PlatonLayout.pillPadH)
                .padding(.trailing, PlatonLayout.gapRow)
                .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
                .background(PlatonColor.surfaceSolid)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
                .padding(.horizontal, PlatonLayout.margin)
                .offset(dragOffset)
                .opacity(1 - min(abs(dragOffset.width) / 220, 0.6)
                         - min(max(dragOffset.height, 0) / 160, 0.6))
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            // Track 1:1 sideways and down;
                            // upward resists (the pill has
                            // nowhere to go up).
                            dragOffset = CGSize(
                                width: value.translation.width,
                                height: value.translation.height > 0
                                    ? value.translation.height
                                    : value.translation.height * 0.25)
                        }
                        .onEnded { value in
                            // Distance OR flick velocity
                            // dismisses, like Apple's
                            // swipe-away surfaces; anything
                            // less springs home.
                            let predicted = value.predictedEndTranslation
                            if value.translation.height > 24
                                || predicted.height > 90
                                || abs(value.translation.width) > 64
                                || abs(predicted.width) > 180 {
                                dragOffset = .zero
                                center.dismiss()
                            } else {
                                withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                                    dragOffset = .zero
                                }
                            }
                        }
                )
                .accessibilityElement(children: .contain)
            }
        }
        .animation(PlatonMotion.spring(reduceMotion: reduceMotion), value: center.item?.id)
    }
}

/// Patch 565 (Apple-feel #10): the ONE feedback grammar.
/// Success is the Saved pill (Patch 524's profile pill,
/// shared); a save failure is a non-modal banner in the
/// undo pill's chrome — never a modal "Couldn't save" with
/// an OK button to dismiss before retrying, which is not
/// how Apple's apps report a failed save. The banner sits
/// at the top of its surface, the page behind it stays
/// live, it dismisses itself (or by its ×), and VoiceOver
/// hears it the moment it appears. Validation under a
/// field is `PlatonInlineError`, one look everywhere.
/// Internal, never private: every tab and sheet uses these.
enum PlatonFeedback {
    /// VoiceOver announcement for transient feedback
    /// (banner, Saved pill, undo pill) — Patch 565. There
    /// were zero announcements in the app before this.
    static func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    /// Patch 571 (#20): a VoiceOver reorder move says
    /// where the row landed (1-based position of count),
    /// or that it stayed — the row-level step actions on
    /// the exercise surfaces share this wording with the
    /// hold-drag list's own move.
    static func announceReorder(
        name: String, position: Int, count: Int, moved: Bool
    ) {
        announce(moved
            ? "\(name) moved to position \(position) of \(count)."
            : "\(name) stayed at position \(position) of \(count).")
    }

    /// Patch 565: the checked-save failure banner for
    /// surfaces with no message surface of their own
    /// (Patch 265's notification). It presents in the key
    /// window, above sheets and covers — the exact reach
    /// the old topmost-view-controller alert had — but
    /// non-modally: nothing to dismiss before retrying,
    /// touches outside the banner pass through, and it
    /// leaves on its own. Main-thread only, like the undo
    /// centre: the notification posts from UI actions.
    private static var bannerHost: UIHostingController<PlatonFeedbackBanner>?
    private static var bannerDismissTask: Task<Void, Never>?

    static func showSaveFailureBanner(message: String) {
        // Patch 572: the banner buzzes as well as showing —
        // a failed save the user is not looking at was
        // silent. One error haptic per failure, here in the
        // centre so no caller adds its own.
        PlatonHaptics.error()
        // The banner announces itself on appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let scenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive }
            guard let window = scenes.first?.windows.first(where: { $0.isKeyWindow })
                    ?? scenes.first?.windows.first
            else { return }
            bannerDismissTask?.cancel()
            bannerHost?.view.removeFromSuperview()
            let host = UIHostingController(
                rootView: PlatonFeedbackBanner(message: message) {
                    bannerHost?.view.removeFromSuperview()
                    bannerHost = nil
                }
            )
            host.view.backgroundColor = .clear
            let width = window.bounds.width
            let height = host.sizeThatFits(
                in: CGSize(width: width, height: .greatestFiniteMagnitude)
            ).height
            host.view.frame = CGRect(
                x: 0,
                y: window.safeAreaInsets.top + PlatonLayout.gap,
                width: width,
                height: height
            )
            window.addSubview(host.view)
            bannerHost = host
            // The banner's own task also dismisses; this is
            // the window-level backstop so a banner can
            // never strand above a later sheet.
            bannerDismissTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                guard !Task.isCancelled else { return }
                bannerHost?.view.removeFromSuperview()
                bannerHost = nil
            }
        }
    }
}

/// Patch 565: the non-modal save-failure banner. Undo-pill
/// chrome (surfaceSolid, glass-line stroke, lift shadow,
/// margin-12 sides) so the floating feedback family reads
/// as one; danger icon, the plain sentence, a 44pt ×.
/// Appears on the shared spring (Reduce Motion: fade only),
/// announces to VoiceOver, auto-dismisses after six
/// seconds. Callers place it top-aligned in an overlay;
/// the surface behind stays tappable.
struct PlatonFeedbackBanner: View {
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
            Image(systemName: "exclamationmark.circle.fill")
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.danger)
                .accessibilityHidden(true)
            Text(message)
                .platonFont(PlatonType.sub, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle) { action() }
                    .platonFont(PlatonType.sub, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .frame(minHeight: PlatonLayout.hitTarget)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
                    .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, PlatonLayout.pillPadH)
        .padding(.trailing, PlatonLayout.gapRow)
        .padding(.vertical, PlatonLayout.gapRow)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        .padding(.horizontal, PlatonLayout.margin)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : -12)
        .onAppear {
            PlatonFeedback.announce(message)
            withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                shown = true
            }
        }
        .onChange(of: message) { _, newMessage in
            // Patch 572: a second banner replacing the first
            // in the same slot never re-appears, so it
            // announces here instead of staying silent.
            PlatonFeedback.announce(newMessage)
        }
        .task(id: message) {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            dismiss()
        }
        .accessibilityElement(children: .contain)
    }

    private func dismiss() {
        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
            shown = false
        }
        // Let the fade/slide finish before the caller
        // removes it; Reduce Motion removes at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.25)) {
            onDismiss()
        }
    }
}

/// Patch 565: the ONE success signal — Patch 524's profile
/// Saved pill, shared. Checkmark, "Saved", floats above
/// the bottom margin, touches pass through, announces to
/// VoiceOver. With `onDismiss` it leaves on its own after
/// about two seconds (the profile timing); without, the
/// caller owns removal. Nutrition targets' hold-to-save
/// now ends here instead of a modal "Confirmed" — the hold
/// is still the confirmation, the pill is the receipt.
struct PlatonSavedPill: View {
    var message: String = "Saved"
    var onDismiss: (() -> Void)? = nil
    @State private var shown = false

    var body: some View {
        HStack(spacing: PlatonLayout.space7) {
            Image(systemName: "checkmark.circle.fill")
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.volt)
                .accessibilityHidden(true)
            Text(message)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
        }
        .padding(.horizontal, PlatonLayout.pillPadH)
        .frame(minHeight: PlatonLayout.hitTarget)
        .background(PlatonColor.surfaceSolid)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        .padding(.bottom, PlatonLayout.margin)
        .allowsHitTesting(false)
        .opacity(shown ? 1 : 0)
        .onAppear {
            PlatonFeedback.announce(message)
            withAnimation(PlatonMotion.spring) { shown = true }
        }
        .task(id: message) {
            guard let onDismiss else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(PlatonMotion.spring) { shown = false }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            onDismiss()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Patch 565: validation / disabled-reason text, ONE way —
/// the settled error role (sub semibold, danger; Design
/// type-scale note) under the field or button it explains.
/// Surfaces do not hand-roll their own weight or size for
/// this sentence any more.
struct PlatonInlineError: View {
    let message: String

    var body: some View {
        Text(message)
            .platonFont(PlatonType.sub, weight: .semibold)
            .foregroundStyle(PlatonColor.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Patch 565 (Apple-feel #11): bottom bars slide up on the
/// shared spring normally and only fade under Reduce
/// Motion — the undo pill's transition, shared by the tab
/// bar and the selection bars instead of each hand-rolling
/// a move transition Reduce Motion could not reach.
private struct PlatonBottomTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(
            reduceMotion
                ? .opacity
                : .move(edge: .bottom).combined(with: .opacity)
        )
    }
}

/// Patch 565: a scale-in (the set-done check) fades only
/// under Reduce Motion.
private struct PlatonScaleTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(
            reduceMotion
                ? .opacity
                : .scale(scale: 0.5).combined(with: .opacity)
        )
    }
}

extension View {
    func platonBottomTransition() -> some View {
        modifier(PlatonBottomTransitionModifier())
    }

    func platonScaleTransition() -> some View {
        modifier(PlatonScaleTransitionModifier())
    }
}

/// Patch 206 (F167): the one picker option row — badge slot,
/// label (body bold, `trackingRow`), optional description
/// (sub medium, muted), trailing accent check (20pt bold)
/// when selected; padding 12, `radiusMD`, selected fill
/// `linkSoft` (pass `selectedFill:` for a surface's own tint,
/// e.g. the set-type picker's st-work wash). The set-type
/// picker migrates onto this; the effort dialog's
/// user-directed sizes are NOT this row and stay untouched.
/// The check keeps its slot (opacity) so rows never shift
/// when selection moves.
struct PlatonPickerOptionRow<Badge: View>: View {
    let label: String
    var description: String? = nil
    var isSelected: Bool
    var selectedFill: Color = PlatonColor.linkSoft
    let action: () -> Void
    private let badge: () -> Badge

    init(
        label: String,
        description: String? = nil,
        isSelected: Bool,
        selectedFill: Color = PlatonColor.linkSoft,
        action: @escaping () -> Void,
        @ViewBuilder badge: @escaping () -> Badge
    ) {
        self.label = label
        self.description = description
        self.isSelected = isSelected
        self.selectedFill = selectedFill
        self.action = action
        self.badge = badge
    }

    var body: some View {
        Button {
            // Patch 572: one tick per pick, fired here.
            // The old `.sensoryFeedback(trigger: isSelected)`
            // fired twice — once for the row turning on,
            // once for the row turning off.
            if !isSelected { PlatonHaptics.selection() }
            action()
        } label: {
            HStack(alignment: .top, spacing: PlatonLayout.space11) {
                badge()
                VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                    Text(label)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .tracking(PlatonType.trackingRow)
                        .foregroundStyle(PlatonColor.text)
                    if let description {
                        Text(description)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .lineSpacing(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .platonFont(PlatonType.title2, weight: .bold)
                    .foregroundStyle(PlatonColor.accent)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(!isSelected)
            }
            .padding(.vertical, PlatonLayout.gap)
            .padding(.horizontal, PlatonLayout.cardPadH)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.rowCardHeight, alignment: .leading)
            .background(isSelected ? selectedFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        // Patch 572: selected is a trait VoiceOver reads,
        // not colour/checkmark alone.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension PlatonPickerOptionRow where Badge == EmptyView {
    /// Badge-less form: label + description + check only.
    init(
        label: String,
        description: String? = nil,
        isSelected: Bool,
        selectedFill: Color = PlatonColor.linkSoft,
        action: @escaping () -> Void
    ) {
        self.init(
            label: label,
            description: description,
            isSelected: isSelected,
            selectedFill: selectedFill,
            action: action
        ) { EmptyView() }
    }
}

/// Patch 563 (Apple-feel #8): kebab menus are native
/// SwiftUI `Menu`s anchored on their trigger — the system
/// morph, drag-through selection, and dismissal — since
/// Patch 556 removed the presentation swizzle that kept
/// native menus from presenting on pushed pages. The
/// custom `PlatonMenuCard`/`PlatonMenuRow` popovers are
/// deleted; row descriptions survive as native menu-item
/// subtitles (a `Label` plus a second `Text` in the
/// button's label, per Apple's Menu documentation), and
/// danger rows use the destructive role.

/// Patch 206 (F224): the one kebab (⋯) glyph — three dots,
/// 3pt at 2.8 spacing, muted; `prominent` is 4.5pt dots at
/// 4 spacing in `text` ink. 20pt glyph box inside the 36pt
/// `iconButtonSize` hit frame. Pass `color:` to override ink.
struct PlatonKebabGlyph: View {
    var prominent: Bool = false
    var color: Color? = nil

    var body: some View {
        VStack(spacing: prominent ? 4 : 2.8) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(
                    width: prominent ? 4.5 : 3,
                    height: prominent ? 4.5 : 3
                )
            }
        }
        .frame(width: 20, height: 20)
        .foregroundStyle(color ?? (prominent ? PlatonColor.text : PlatonColor.muted))
        // Patch 206 (W3-11): 44pt hit target, glyph box stays 20.
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

/// Patch 685: conditional Apple press-and-hold menu.
/// Native `.contextMenu` anchors to the held card/row
/// (never screen-centre); when disabled the view is
/// untouched, so tap/scroll/text-selection keep their
/// exact behaviour. One shared modifier app-wide.
struct PlatonConditionalContextMenu<MenuContent: View>: ViewModifier {
    var isEnabled: Bool
    @ViewBuilder var menu: () -> MenuContent

    func body(content: Content) -> some View {
        if isEnabled {
            content.contextMenu { menu() }
        } else {
            content
        }
    }
}

extension View {
    func platonContextMenu<MenuContent: View>(
        isEnabled: Bool = true,
        @ViewBuilder menu: @escaping () -> MenuContent
    ) -> some View {
        modifier(PlatonConditionalContextMenu(isEnabled: isEnabled, menu: menu))
    }
}

/// Patch 206 (F225): the one day pager — 44pt surface circles
/// with `glyphChevron` semibold chevrons, centred title
/// (body bold, `trackingRow`, `text` ink) over the date
/// (footnote semibold, muted), chevron-down affordance (10pt
/// semibold, muted) on the title line. `canGoNext: false`
/// dims the next chevron (faint ink, 0.4 opacity) and
/// disables it; `canGoPrev` mirrors it. Tapping the centre
/// runs `onTitleTap` when given (the day-jump calendar;
/// callers attach their own popover to this view).
/// `showToday: true` adds the back-to-today row below the
/// pager (`PlatonBackToTodayButton`, trailing) running
/// `onToday`.
struct PlatonDayPager: View {
    let title: String
    let dateText: String
    var canGoPrev: Bool = true
    var canGoNext: Bool = true
    var showToday: Bool = false
    /// Patch 300: compact form for the tab-header trailing
    /// slot (Hydration/Nutrition) — chevrons hug the centre
    /// label instead of pinning to the screen edges, and
    /// the back-to-today row is NOT rendered here (callers
    /// place `PlatonBackToTodayButton` inside the first
    /// card, so the card's top edge never moves). Same
    /// 44pt chevron circles, same centre tap.
    var compact: Bool = false
    let onPrev: () -> Void
    let onNext: () -> Void
    var onToday: (() -> Void)? = nil
    var onTitleTap: (() -> Void)? = nil

    init(
        title: String,
        dateText: String,
        canGoPrev: Bool = true,
        canGoNext: Bool = true,
        showToday: Bool = false,
        compact: Bool = false,
        onPrev: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onToday: (() -> Void)? = nil,
        onTitleTap: (() -> Void)? = nil
    ) {
        self.title = title
        self.dateText = dateText
        self.canGoPrev = canGoPrev
        self.canGoNext = canGoNext
        self.showToday = showToday
        self.compact = compact
        self.onPrev = onPrev
        self.onNext = onNext
        self.onToday = onToday
        self.onTitleTap = onTitleTap
    }

    var body: some View {
        if compact {
            // Patch 300: header-slot form (see `compact`).
            HStack(spacing: PlatonLayout.space2) {
                chevronButton(
                    systemName: "chevron.left",
                    enabled: canGoPrev,
                    label: "Previous day",
                    action: onPrev
                )
                centerLabel
                chevronButton(
                    systemName: "chevron.right",
                    enabled: canGoNext,
                    label: "Next day",
                    action: onNext
                )
            }
        } else {
            VStack(spacing: PlatonLayout.gap) {
                HStack {
                    chevronButton(
                        systemName: "chevron.left",
                        enabled: canGoPrev,
                        label: "Previous day",
                        action: onPrev
                    )
                    Spacer()
                    centerLabel
                    Spacer()
                    chevronButton(
                        systemName: "chevron.right",
                        enabled: canGoNext,
                        label: "Next day",
                        action: onNext
                    )
                }
                if showToday, let onToday {
                    HStack {
                        Spacer()
                        PlatonBackToTodayButton(action: onToday)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var centerLabel: some View {
        if let onTitleTap {
            Button(action: onTitleTap) {
                // Patch 566 (Apple-feel #15): the centre
                // tap answers on the full 44pt height; the
                // two text lines keep their exact look.
                centerText
                    .frame(minHeight: PlatonLayout.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlatonPressOpacityStyle())
        } else {
            centerText
        }
    }

    private var centerText: some View {
        VStack(spacing: PlatonLayout.space2) {
            HStack(spacing: PlatonLayout.space3) {
                Text(title)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    .foregroundStyle(PlatonColor.text)
                    // Patch 300: one line in the header slot —
                    // a long weekday shrinks a touch instead
                    // of wrapping or squeezing the tab title.
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Image(systemName: "chevron.down")
                    .platonFont(PlatonType.micro, weight: .semibold)
                    .foregroundStyle(PlatonColor.muted)
            }
            Text(dateText)
                .platonFont(PlatonType.footnote, weight: .semibold)
                .foregroundStyle(PlatonColor.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        // Patch 573.1: the weekday/date centre keeps its
        // intrinsic width inside the pinned bar (see the
        // bar's trailing fixedSize) — one line each,
        // never truncated to fit beside the small title.
        .fixedSize(horizontal: true, vertical: false)
        // Patch 579: the centre sits on the same
        // `surface` as the chevron circles, as a
        // capsule — at rest (bar background faded out)
        // the bare weekday/date text floated over
        // scrolling card text and garbled (Dec 27
        // video); now the whole pager reads as one
        // control family, chevrons and centre alike.
        .padding(.horizontal, PlatonLayout.pillPadH)
        .padding(.vertical, PlatonLayout.space3)
        .background(PlatonColor.surface, in: Capsule())
    }

    private func chevronButton(
        systemName: String,
        enabled: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(enabled ? PlatonColor.text : PlatonColor.faint)
                .frame(width: 44, height: 44)
                .background(PlatonColor.surface)
                .clipShape(Circle())
        }
        // Patch 565: the press style owns the disabled dim.
        .buttonStyle(PlatonPressOpacityStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Patch 556 (Apple-feel #1, Michael Dec 27, 2026: "if it
/// doesnt feel apple like, we dont apply it"): native
/// navigation/sheet/tab motion is restored. Patches 324-364
/// made every push/pop, sheet and cover an instant cut (a
/// zero-duration nav animator behind a delegate proxy, plus
/// present/dismiss swizzles forcing animated:false) because
/// the Dec 19 ghost videos showed both pages together during
/// the system slide. That double image was page transparency,
/// and the opaque-page guards that fixed it stay exactly as
/// they are: full-frame opaque sheet/page backgrounds
/// (272/324, `PlatonSheet`, the sheet-top chrome), the opaque
/// field behind the TabView, and the opaque navigation-
/// controller background painted by
/// `PlatonOpaqueNavigationConfigurator` below. What goes is
/// only the motion suppression: the cut animator, the proxy,
/// both swizzles, and the animation=nil transaction this
/// helper used to apply, so pushes slide, swipe-back tracks
/// the finger, and sheets slide up and slide home on
/// drag-release, the system way. The helper and the stack
/// below keep their historical names so their 53 + 14 call
/// sites stay byte-untouched in this patch; both are now
/// pass-throughs to native behavior. Phone check owed in a
/// Release build: if a true double-image ghost returns (not
/// the normal slide, where the outgoing page parallaxes
/// behind the incoming one), that video is the evidence and
/// reverting this patch is the named way back.
extension View {
    func platonInstantTransition<Value: Equatable>(value: Value) -> some View {
        // Patch 556: identity. The value is kept in the
        // signature for the existing call sites; nothing is
        // cut any more (see above).
        self
    }
}

/// Patch 556: invisible background probe that keeps every
/// navigation controller's own view opaque (the Patch 363
/// ghost guard), and nothing else. It no longer installs a
/// delegate proxy or any swizzle, so SwiftUI's navigation
/// delegate, the system push/pop animator, interactive
/// swipe-back, and sheet/cover presentation all run native.
/// Idempotent; installs are coalesced per runloop turn
/// (Patch 377: `updateUIView` fires per keystroke in sheets,
/// and one queued walk sees every controller created before
/// it runs). Main-thread only (UIViewRepresentable).
struct PlatonOpaqueNavigationConfigurator: UIViewRepresentable {
    private static var installQueued = false

    // Patch 591: walk only when this probe lands in a new
    // window. updateUIView fires on transition turns; a
    // full VC-tree walk there steals frames from the slide.
    final class Coordinator {
        weak var installedWindow: UIWindow?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private static func queueInstall(from view: UIView) {
        guard !installQueued else { return }
        installQueued = true
        DispatchQueue.main.async {
            installQueued = false
            install(from: view)
        }
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        Self.queueInstall(from: view)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        guard let window = uiView.window,
              context.coordinator.installedWindow !== window
        else { return }
        context.coordinator.installedWindow = window
        Self.queueInstall(from: uiView)
    }
    private static func install(from view: UIView) {
        guard let window = view.window else { return }
        // Patch 581 (ghost root): the window itself is
        // opaque `sheetBg`, never system black. Any gap a
        // transition exposes — page edge, offset tab
        // swipe, sheet corner — paints the app's own
        // background instead of a black void beside the
        // outgoing screen (Dec 27 10:12 PM video).
        let windowBg = UIColor(PlatonColor.sheetBg)
        if window.backgroundColor != windowBg {
            window.backgroundColor = windowBg
        }
        var controllers: [UINavigationController] = []
        func walk(_ vc: UIViewController) {
            if let nav = vc as? UINavigationController { controllers.append(nav) }
            vc.children.forEach(walk)
            if let presented = vc.presentedViewController { walk(presented) }
        }
        if let root = window.rootViewController { walk(root) }
        for nav in controllers {
            // Patch 363 guard, kept by Patch 556: opaque
            // controller background, so no clear area of a
            // sliding page can show the page behind it.
            let sheetBg = UIColor(PlatonColor.sheetBg)
            if nav.view.backgroundColor != sheetBg {
                nav.view.backgroundColor = sheetBg
            }
        }
    }
}

/// Patch 324 stack, Patch 556 behavior: a plain
/// NavigationStack that owns its path (place-keeping is
/// unchanged); push/pop and swipe-back are the system's.
/// Historical name kept for its 14 call sites.
struct PlatonInstantNavigationStack<Content: View>: View {
    @State private var path = NavigationPath()
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        NavigationStack(path: $path) {
            content
        }
    }
}

/// Patch 562 (Apple-feel #7): re-tapping the selected tab does
/// what Apple's tab bar does — pop that tab to its root, or,
/// already at the root, scroll the root back to the top.
/// `PlatonFloatingTabBar` posts this with the tab tag as the
/// object; each tab root answers only its own tag through
/// `platonTabRetap(tag:action:)` below, so the other four
/// tabs keep their place exactly (place-keeping is settled).
/// Patch 570 (#10): the bar persists on pushed pages, so
/// the pop half is reachable in normal use. A page held
/// by `PlatonInteractivePopGuard` (dirty targets/profile/
/// editor/wizard/check-in) is never popped this way — the
/// handlers check the guard registry first, so re-tap
/// cannot discard what the guarded Back asks about.
/// No other tab, sheet, or cover is touched.
extension Notification.Name {
    static let platonTabRetapped = Notification.Name("platon.tabRetapped")
}

enum PlatonTabRetap {
    /// Scroll anchor each tab root puts on its scroll content.
    static let topAnchorID = "platon.tabRoot.top"

    /// Scroll a tab root to its top on the shared spring;
    /// Reduce Motion cuts, like every other travel here.
    static func scrollToTop(_ proxy: ScrollViewProxy, reduceMotion: Bool) {
        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
            proxy.scrollTo(topAnchorID, anchor: .top)
        }
    }
}

private struct PlatonTabRetapModifier: ViewModifier {
    let tag: Int
    let action: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.onReceive(
            NotificationCenter.default.publisher(for: .platonTabRetapped)
        ) { note in
            guard (note.object as? Int) == tag else { return }
            action(reduceMotion)
        }
    }
}

extension View {
    /// Answer a re-tap of tab `tag` (Patch 562, see
    /// `platonTabRetapped`): the tab root pops its own stack
    /// or scrolls to `PlatonTabRetap.topAnchorID`. The action
    /// receives the current Reduce Motion value.
    func platonTabRetap(tag: Int, action: @escaping (Bool) -> Void) -> some View {
        modifier(PlatonTabRetapModifier(tag: tag, action: action))
    }
}

/// Opaque sheet background: full-screen sheets are a solid pale
/// blue (Light) / deep blue (Dark), never translucent.
struct PlatonSheet<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            // Patch 324: full-frame, so a short sheet page is
            // opaque edge to edge and never a content-sized
            // card floating over the outgoing screen.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PlatonColor.sheetBg.ignoresSafeArea())
            // Patch 226 (Dec 14, 2026): pushed pages inside the
            // sheet paint no field of their own and relied on
            // this background showing through — it does not:
            // the NavigationStack's pushed page covers it with
            // the system sheet white, so in Light mode the
            // translucent white cards sat on white and the
            // form was nearly invisible (Custom food). The
            // presentation background makes the whole sheet,
            // pushed pages included, sheetBg.
            .presentationBackground(PlatonColor.sheetBg)
            .background(PlatonOpaqueNavigationConfigurator())
            // Patch 352: no scroll-edge ghost inside sheets.
            .platonNoScrollEdgeGhost()
            // Patch 557: interactive keyboard dismissal inside
            // sheets/covers too, stated here so a presented
            // hierarchy never depends on inheriting the app
            // root's value.
            .scrollDismissesKeyboard(.interactively)
            // Patch 733: a sheet sits over the tab pill,
            // so the shell-owned scroll clearance stands
            // down at this boundary (see
            // `platonPresentedBottomClearanceReset`).
            .platonPresentedBottomClearanceReset()
    }
}

/// Shared sheet chrome (Patch 59, D-39 — custom chrome, DECIDED):
/// the reference `.sheet-top` row — a 36pt back circle
/// (surface-2 fill per the governing unified rule L2619,
/// glass-line border) + a centered 16pt/700 title
/// (−0.01em tracking) — INSTEAD of the system navigation bar.
/// The `NavigationStack` is kept (pushed content inside a sheet
/// still needs it) but its bar is hidden (`.toolbar(.hidden)`),
/// so no system inline title or text Cancel/Done buttons render.
///
/// Behavior preserved from the system-bar version: the back circle
/// runs `onCancel` when one is given, otherwise `onDismiss` (the
/// same action the old Cancel button ran). The Done/Save button
/// appears only when BOTH `doneLabel` and `onDone` are given, as
/// a trailing text button balancing the 36pt back circle so the
/// title stays centered; when no Done is given, a clear 36pt
/// spacer balances the row. The Done placement is scaffold-API
/// preservation, not a reference value — the reference puts
/// sheet actions in content footers. Seven call sites use this
/// scaffold (CycleViews, WorkoutPreviewView, ProgramViews —
/// counted live for Patch 156); a consumer that passes no Done
/// label renders back circle + centered title + spacer, with
/// its Save behavior and `@Environment(\.dismiss)` handling
/// untouched. Content
/// must carry its own side padding (CycleViews pads 20pt); the
/// top row pads `margin` horizontally and `sheetHeaderTop`
/// (20pt, Patch 538) on top, clear of the sheet corner; the
/// system supplies the safe-area/grabber part.
///
/// - `onDismiss` is the dismiss action. Cancel runs `onCancel`
///   when one is given and otherwise falls back to `onDismiss`.
///   Patch 570 (#14): the circle carries an X (sheet-root
///   exit, Apple's grammar) and the label is its
///   accessibility label — "Cancel" by default, pass
///   `cancelLabel: nil` for a read-only sheet ("Close"),
///   or an explicit label. No Cancel text renders.
/// - The Done/Save button appears only when BOTH `doneLabel` and
///   `onDone` are given, so read-only sheets get no trailing
///   button by default. Pass e.g. `doneLabel: "Save"` for a
///   save-on-Done sheet.
/// - No dismiss policy is enforced here (no
///   `interactiveDismissDisabled`, no discard guard): callers
///   that save on Done must add their own guard, as today.
/// - Added in Patch 22 as an additive helper; no existing call
///   site was migrated, and no other worker should depend on
///   this name.
struct PlatonSheetScaffold<Content: View>: View {
    // Patch 737: top scroll-edge fade strength for the
    // sheet's scroll content (see PlatonSheetTopChromeModifier).
    @State private var edgeStrength: CGFloat = 0
    let title: String
    let onDismiss: () -> Void
    let cancelLabel: String?
    let onCancel: (() -> Void)?
    let doneLabel: String?
    let onDone: (() -> Void)?
    let content: Content

    init(
        title: String,
        onDismiss: @escaping () -> Void,
        cancelLabel: String? = "Cancel",
        onCancel: (() -> Void)? = nil,
        doneLabel: String? = nil,
        onDone: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.onDismiss = onDismiss
        self.cancelLabel = cancelLabel
        self.onCancel = onCancel
        self.doneLabel = doneLabel
        self.onDone = onDone
        self.content = content()
    }

    var body: some View {
        PlatonSheet {
            PlatonInstantNavigationStack {
                VStack(spacing: 0) {
                    sheetTopRow
                    // Patch 737: sheets/covers got no top
                    // fade in 736 (only tab roots and
                    // platonPushedPage pages did), so their
                    // rows still sliced flat at the scroll
                    // viewport's top edge under the bar.
                    // The shared chrome owns it now: same
                    // content-only fade, strength 0 at
                    // rest, reported by the scroll view
                    // inside `content`. A non-scrolling
                    // sheet never reports, so it stays
                    // pixel-identical at rest.
                    content
                        .overlay(alignment: .top) {
                            PlatonScrollEdgeFade(
                                edge: .top, strength: edgeStrength)
                        }
                        .modifier(
                            PlatonScrollEdgeReporter(
                                strength: $edgeStrength))
                }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    /// `.sheet-top`: 36pt exit circle + centered 16/700 title,
    /// shared with pushed pages through `PlatonSheetTopBar`
    /// (Patch 73, SH-02) — one bar, one set of values.
    /// Patch 570 (#14): a sheet root exits with an X, the
    /// way Apple's sheets do — Cancel for a form, Close
    /// for a read-only sheet (`cancelLabel: nil`). The
    /// circle, size, and action are unchanged; only the
    /// glyph and its label say "leave this sheet" instead
    /// of "go back a page".
    private var sheetTopRow: some View {
        PlatonSheetTopBar(
            title: title,
            onBack: { (onCancel ?? onDismiss)() },
            exit: .close(cancelLabel ?? "Close")
        ) {
            if let doneLabel, let onDone {
                Button(doneLabel, action: onDone)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.accent)
                    // Patch 562: 44pt hit height like the back
                    // circle opposite it (the bar is already
                    // 44 tall, so nothing moves).
                    .frame(minHeight: PlatonLayout.hitTarget)
            } else {
                EmptyView()
            }
        }
    }
}

/// The shared `.sheet-top` bar (Patch 73, SH-02): 36pt back
/// circle + centered 16/700 title, used by `PlatonSheetScaffold`
/// (sheets) and by `platonSheetTopChrome` (pushed pages) — one
/// bar, one set of values, no per-page copies. Values from the
/// reference `.sheet-top` (L738–745) + governing unified rules
/// (L2619 surface-2 fill, L2625 muted glyph): 36pt circle,
/// surface-2 fill, 1px glass-line border, muted 19pt semibold
/// arrow glyph, title 16/700, −0.16pt tracking, 6pt vertical
/// title padding, 12pt gap, page-margin horizontal + top
/// padding. The trailing slot keeps the title centred: it is
/// at least 36pt wide (the Done button, or an empty 36×36
/// spacer when there is no trailing action).
/// Patch 570 (#14): what the top bar's circle means.
/// Apple distinguishes the two exits by glyph: a pushed
/// page goes BACK (chevron), a sheet root CLOSES (X —
/// Cancel for a form, Close for a read-only sheet). The
/// circle itself — 36pt, surface-2, glass-line border,
/// 44pt hit target — is identical either way.
enum PlatonTopBarExit: Equatable {
    case back
    case close(String)

    var glyph: String {
        switch self {
        case .back: return "chevron.left"
        case .close: return "xmark"
        }
    }

    var label: String {
        switch self {
        case .back: return "Back"
        case .close(let label): return label
        }
    }
}

/// Patch 657: the shared exit circle itself, extracted
/// from `PlatonSheetTopBar` so a sheet root whose title
/// is a large in-content header (the exercise picker /
/// swap sheet) carries the exact same circle — same
/// glyph, size, fill, border, and 44pt hit target — in
/// its header row instead of a second hand-rolled copy.
/// One circle, one set of values, wherever it sits.
struct PlatonExitCircleButton: View {
    let exit: PlatonTopBarExit
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: exit.glyph)
                .platonFont(PlatonLayout.glyphIconButton, weight: .semibold, maxScale: 1.3)
                .foregroundStyle(PlatonColor.muted)
                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(Circle())
                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                // Patch 206 (W3-11): 44pt hit target,
                // visual circle stays iconButtonSize.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityLabel(exit.label)
    }
}

struct PlatonSheetTopBar<Trailing: View>: View {
    let title: String
    let onBack: () -> Void
    let exit: PlatonTopBarExit
    /// Patch 264: false hides the back circle (first-run wizard
    /// step 1, where back is a designed no-op). Default true —
    /// every existing caller is unchanged; the title stays
    /// centred either way (ZStack), and a same-size spacer
    /// keeps the trailing slot where it was.
    let showsBack: Bool
    let trailing: Trailing

    init(
        title: String,
        onBack: @escaping () -> Void,
        exit: PlatonTopBarExit = .back,
        showsBack: Bool = true,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.onBack = onBack
        self.exit = exit
        self.showsBack = showsBack
        self.trailing = trailing()
    }

    var body: some View {
        // Patch 99.11: the title is TRULY centered — a ZStack
        // with the title centered in the full row width and the
        // back circle + trailing slot overlaid at the edges.
        // The old HStack gave the title the space between the
        // back button and the trailing slot, so its center sat
        // right of true center. The title carries 48pt side
        // insets (button + spacing) so long titles never run
        // under the side slots.
        ZStack {
            Text(title)
                .platonFont(PlatonType.body, weight: .bold)
                .tracking(PlatonType.trackingRow)
                .foregroundStyle(PlatonColor.text)
                // Patch 295: long chrome titles shrink to
                // one line instead of wrapping the bar tall.
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.vertical, PlatonLayout.space6)
                .padding(.horizontal, 48)
                .frame(maxWidth: .infinity)
            HStack(spacing: PlatonLayout.gap) {
                if showsBack {
                // Patch 657: the circle is the shared
                // `PlatonExitCircleButton` (extracted above,
                // values unchanged).
                PlatonExitCircleButton(exit: exit, action: onBack)
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
                Spacer()
                trailing
                    // Patch 562: trailing slot floors at the
                    // 44pt hit target, matching the back
                    // circle's frame; the title is centred in
                    // the full row (ZStack), so it does not move.
                    .frame(minWidth: PlatonLayout.hitTarget, minHeight: PlatonLayout.hitTarget, alignment: .trailing)
            }
        }
        // Patch 100.6: NO frosted background — the Patch 100
        // beauty #4 `.ultraThinMaterial` fill + hairline read as
        // a grey box at the top of Settings and every other
        // pushed page, and the user hates it. The bar is
        // transparent again: the field gradient shows through,
        // as before Patch 100.
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 538: 20pt top clearance (was margin 12) so
        // the back circle clears the sheet corner curve;
        // pushed pages take the same bar, same values.
        .padding(.top, PlatonLayout.sheetHeaderTop)
    }
}

/// The `.sheet-top` chrome as a view modifier, for pushed pages
/// (Patch 73, SH-02). The page's own content sits below the bar.
/// `paintsField` (default true) paints the field background once,
/// behind bar + content — every main-stack pushed page. Pass
/// `false` for pages pushed INSIDE a sheet (the FoodSearchView
/// destinations + AddFoodView): the sheet's opaque `sheetBg`
/// (`PlatonSheet`) already governs there, and repainting the
/// field would cover it. With `false` the wrapper stays
/// transparent, so each context's own background shows through
/// exactly as before the migration — AddFoodView is pushed from
/// both the Nutrition stack (window field) and the search sheet
/// (sheetBg), and `false` preserves both. The system navigation
/// bar is hidden and the bar's back circle is the exit (default:
/// `dismiss()`).
private struct PlatonSheetTopChromeModifier<Trailing: View>: ViewModifier {
    let title: String
    let onBack: (() -> Void)?
    var showsBack: Bool = true
    let paintsField: Bool
    /// Patch 570 (#14): `.back` (chevron) for a pushed
    /// page, `.close` (X) for a sheet/cover root. The
    /// default is `.back` — most chrome pages are pushed;
    /// sheet roots opt in at their call site.
    var exit: PlatonTopBarExit = .back
    let trailing: Trailing

    @Environment(\.dismiss) private var dismiss
    // Patch 737: top scroll-edge fade strength (below).
    @State private var edgeStrength: CGFloat = 0

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            PlatonSheetTopBar(title: title, onBack: {
                if let onBack { onBack() } else { dismiss() }
            }, exit: exit, showsBack: showsBack) { trailing }
            // Patch 737: the top fade lives in the shared
            // chrome, not only in `platonPushedPage`.
            // Pushed pages with their own inline
            // ScrollView (Settings root + details, Legal,
            // Export, FoodSearch, AddFood, Philosopher,
            // CheckIn, Program, WorkoutPreview via the
            // scaffold, …) got NO top fade in 736 and
            // still sliced hard under the bar. One owner
            // here covers every chrome page exactly once;
            // `PlatonPushedPageModifier` no longer adds
            // its own, so pages using both never stack
            // two fades. Strength 0 at rest (resting page
            // unchanged), reported by the scroll view
            // inside `content`; the bar stays opaque and
            // untouched, clearance unchanged.
            content
                .overlay(alignment: .top) {
                    PlatonScrollEdgeFade(
                        edge: .top, strength: edgeStrength)
                }
                .modifier(
                    PlatonScrollEdgeReporter(strength: $edgeStrength))
        }
        // Patch 324: the pushed page itself is full-frame
        // (top-aligned) before its background paints. Without
        // this a short page (e.g. drink detail) was a
        // content-sized rounded card sliding over the
        // outgoing screen — the Dec 19 ghost video.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if paintsField {
                PlatonField()
            } else {
                // Patch 272 (ghost round 3): sheet-stack pages
                // used to paint NOTHING here, relying on the
                // sheet's presentationBackground showing
                // through. At rest it does — but during a
                // push/pop slide the incoming page is
                // transparent everywhere except its cards, so
                // the outgoing page shows through it: the
                // semi-transparent double image. Painting the
                // same opaque sheetBg the sheet already shows
                // changes nothing at rest and makes the page
                // opaque in transition. (AddFoodView pushed
                // from the Nutrition stack now sits on sheetBg
                // instead of the field — same pale family,
                // glass cards unchanged.)
                PlatonColor.sheetBg
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
            }
        }
        // Patch 591: Apple's leading-edge depth cue. A
        // 12pt gradient just off the page's leading edge
        // shades the outgoing page at the seam during
        // push, and travels over the revealed page on
        // pop. At rest it is off-screen: look unchanged.
        .overlay(alignment: .leading) {
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.18)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 12)
            .offset(x: -12)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .background(PlatonOpaqueNavigationConfigurator())
    }
}

/// Pushed-page chrome (Patch 24, the one pattern — SUPERSEDED
/// for pushed pages by `platonSheetTopChrome`, Patch 73, SH-02):
/// the inline title + opaque toolbar every pushed page used to
/// carry. Kept ONLY for the setup wizard (`ProfileSetupView`,
/// sheet/pushed hybrid with its own step-dependent back/discard
/// semantics — see its `isPushed` flag). Do NOT apply to pushed
/// pages: they use `platonSheetTopChrome` (36pt back circle +
/// centered title, pages stay pushed).
extension View {
    func platonPageTitle(_ title: String) -> some View {
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// Pushed-page `.sheet-top` chrome (Patch 73, SH-02): the
    /// shared `PlatonSheetTopBar` above the page's content, with
    /// the field background painted once behind both (unless
    /// `paintsField` is false — sheet-stack pages, see the
    /// modifier). Back pops via `dismiss()`; pass `onBack` only
    /// when back needs a guard (Mesocycle/Nutrition-targets
    /// discard warnings). Trailing actions (Done) use the
    /// scaffold's Done styling: 16/semibold, link accent, 36pt
    /// min-height.
    func platonSheetTopChrome(
        title: String,
        onBack: (() -> Void)? = nil,
        showsBack: Bool = true,
        paintsField: Bool = true,
        exit: PlatonTopBarExit = .back
    ) -> some View {
        // Patch 560.2: `onBack`/`showsBack` live here too, not
        // only on the trailing-view overload below. A guarded
        // back with no trailing action (FoodSearch's search
        // root) otherwise matched only the generic overload,
        // whose `Trailing` cannot be inferred without the
        // closure — "Generic parameter 'Trailing' could not
        // be inferred" + "Missing argument for parameter
        // 'trailing'". Calls WITH a trailing closure still
        // resolve to the generic overload; calls without one
        // resolve here. No look or behaviour change.
        modifier(PlatonSheetTopChromeModifier(title: title, onBack: onBack, showsBack: showsBack, paintsField: paintsField, exit: exit, trailing: EmptyView()))
    }

    /// Pushed-page `.sheet-top` chrome with a trailing action
    /// and/or a guarded back action (Patch 73, SH-02).
    /// Patch 570 (#14): pass `exit: .close("Cancel")` (form)
    /// or `.close("Close")` (read-only) when this page is a
    /// sheet/cover root; pushed pages keep the chevron.
    func platonSheetTopChrome<Trailing: View>(
        title: String,
        onBack: (() -> Void)? = nil,
        showsBack: Bool = true,
        paintsField: Bool = true,
        exit: PlatonTopBarExit = .back,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        modifier(PlatonSheetTopChromeModifier(title: title, onBack: onBack, showsBack: showsBack, paintsField: paintsField, exit: exit, trailing: trailing()))
    }

}

/// Patch 736: `platonPushedPage` as a named modifier so
/// the pushed-page top scroll-edge fade can hold its
/// quantized scroll strength in `@State` here instead of
/// deepening every pushed page's own body. Geometry,
/// clearance, and keyboard behaviour are byte-identical
/// to the inline version it replaces; the only addition
/// is the content-only fade overlay at the scroll
/// view's top edge (under the opaque chrome bar),
/// strength 0 at rest.
private struct PlatonPushedPageModifier: ViewModifier {
    // Patch 737: no fade state here any more — the
    // shared chrome (`PlatonSheetTopChromeModifier` /
    // `PlatonSheetScaffold`) owns the top fade for every
    // pushed/sheet page, inline-ScrollView pages
    // included, exactly once. Geometry below is 733's,
    // unchanged.
    func body(content: Content) -> some View {
        ScrollView {
            content
                // Patch 733 geometry (736 rebased onto
                // it): margin only — the shell owns the
                // 106pt scroll clearance, total 118pt.
                // Patch 736's fade composes with that
                // reserve in the shell, never replaces
                // or duplicates it (no bottomClearance
                // padding here — that would double to
                // 236pt on every pushed page).
                .padding(PlatonLayout.margin)
        }
        .platonNoScrollEdgeGhost()
        // Patch 557: drag-to-dismiss the keyboard on every
        // pushed page, interactively like the system.
        .scrollDismissesKeyboard(.interactively)
    }
}

extension View {
    /// The ONE shared pushed-page chrome (Patch 31, UH-1/UH-9):
    /// a `ScrollView` whose content carries the page margin.
    /// Patch 711 (Michael, Dec 31, 2026): the last row
    /// must scroll clear above the floating tab pill —
    /// margin-only bottom padding (Patch 206, restored
    /// by the Patch 693 visual revert of Patch 681)
    /// left the Muscle Coverage FRONT/BACK flip button
    /// trapped behind the pill with nowhere left to
    /// scroll. Patch 733 moves that clearance to its
    /// owner: the shell (MainTabView) applies
    /// `bottomClearance` as the scroll content margin
    /// for the whole tab window, so this helper
    /// carries the page `margin` only and the total
    /// is the same 118pt (margin + 106) Patch 711
    /// proved. A pushed page inside a sheet gets the
    /// presentation reset instead and rests at margin
    /// above the sheet's own bottom edge. Clearance
    /// only: no fill/spread, the page at rest is
    /// unchanged, it just scrolls further.
    /// The glass field
    /// background is painted by `platonSheetTopChrome`
    /// (Patch 73, SH-02), NOT here: painting it in both places
    /// would seam at the ScrollView's frame edge, so this helper
    /// paints nothing and MUST only be used under
    /// `.platonSheetTopChrome` (applied OUTSIDE this modifier, on
    /// the result). Apply it to the page's bare content (the
    /// `VStack` of cards), NOT to a view that already is a
    /// `ScrollView`: pages that already own a `ScrollView` use the
    /// identical inline pattern instead (margin inside it, no
    /// field background of their own), so no page ever nests two
    /// `ScrollView`s. Keep sheet chrome (Cancel/Done) out of
    /// pushed pages — Done lives in the chrome bar's trailing
    /// slot.
    func platonPushedPage() -> some View {
        // Patch 736: modifier form so the pushed page
        // can hold its top scroll-edge fade strength;
        // geometry inside is 733's (margin only, shell
        // owns clearance).
        modifier(PlatonPushedPageModifier())
    }

    /// Patch 352 (ghost scroll, app-wide): iOS 26+'s scroll
    /// edge effect fades/blurs scrolling content under chrome
    /// edges — on this app's opaque field it reads as a ghost
    /// double of the rows passing under the top bar / tab bar.
    /// Hidden everywhere: applied at the app root and on
    /// sheets (environment-propagated to contained scroll
    /// views), and directly on the shared pushed-page scroll
    /// view. No-op below iOS 26.
    @ViewBuilder
    func platonNoScrollEdgeGhost() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

/// One shared selectable option row (Patch 31, UM-32): label left
/// (+ optional `.td` subtitle, Patch 67 V-06), `.theme-check`
/// circle right (Patch 67 V-67), tinted fill when selected.
/// Previously a local helper in ProfileSetupView; now the shared
/// component so option rows cannot drift between pages.
///
/// Patch 59 (D-40): the selected-state colors are parameters with
/// defaults matching the governing `.pg-goal-opt.sel` rule (L2432:
/// link-soft-2 fill + link border). The reference selected state
/// VARIES by page (theme rows: glass-line border + surface-2;
/// sex rows: link-bg fill + volt check), so callers pass their
/// page's pattern instead of one hard-coded style serving all.
struct PlatonOptionRow: View {
    var label: String
    /// Patch 67 (V-06): `.td` subtitle slot — muted 14/500 with
    /// 1pt top margin, rendered only when non-nil. Consumers pass
    /// it by this exact name.
    var subtitle: String? = nil
    var isSelected: Bool
    var action: () -> Void
    var selectedFill: Color = PlatonColor.linkSoft2
    var selectedBorderColor: Color = PlatonColor.accent
    var unselectedFill: Color = PlatonColor.surface
    /// Patch 67 (V-67): check ink for the `.theme-check` circle.
    /// Default volt-ink: the selected circle is volt-filled, so
    /// its check reads in volt-ink (L1101/L2427).
    var checkmarkColor: Color = PlatonColor.voltInk
    /// Patch 73 (SH-06): the `.theme-check` glyph size for this
    /// row's context — 13pt for goal/pace rows (L6027/L42561),
    /// 15pt for activity rows (L5989). Theme rows (12pt) and sex
    /// rows (11pt) do not use this component; their sizes live
    /// in `themeOption` / the sex buttons.
    var checkmarkSize: CGFloat = 13
    /// Patch 73 (SH-07): the `.pg-goal-opt.sel` inset 1px link
    /// ring (L2432), on by default — every current consumer is
    /// a goal/pace/activity option row. Pass `false` for any
    /// future non-goal context.
    var showsInsetRing: Bool = true
    /// Patch 325: label weight; default bold unchanged.
    /// Profile passes semibold so every label/value on the
    /// page reads in one font (body semibold).
    var labelWeight: Font.Weight = .bold

    var body: some View {
        Button {
            // Patch 572: one tick per pick (see
            // PlatonPickerOptionRow — the isSelected
            // sensory trigger ticked twice).
            if !isSelected { PlatonHaptics.selection() }
            action()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                    Text(label)
                        .platonFont(PlatonType.body, weight: labelWeight)
                        .tracking(PlatonType.trackingRow)
                    if let subtitle {
                        Text(subtitle)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
                Spacer()
                // Patch 67 (V-67): `.theme-check` circle — 25×25,
                // 2px surface-3 ring when unselected; selected:
                // volt fill + volt border + volt-ink check
                // (L1097–1101). The ring renders in both states;
                // only the check hides when unselected. Glyph size
                // is per-context (Patch 73, SH-06): 13pt goal/
                // pace, 15pt activity — the old uniform 16pt
                // semibold checkmark read heavier than the
                // reference in every context.
                ZStack {
                    Circle()
                        .fill(isSelected ? PlatonColor.volt : .clear)
                        .frame(width: 25, height: 25)
                        .overlay(
                            Circle()
                                .stroke(isSelected ? PlatonColor.volt : PlatonColor.surface3, lineWidth: 2)
                        )
                    Image(systemName: "checkmark")
                        .platonFont(checkmarkSize, weight: .semibold)
                        .foregroundStyle(isSelected ? checkmarkColor : .clear)
                        // Patch 572: the unselected check is
                        // clear ink but was still in the
                        // VoiceOver tree.
                        .accessibilityHidden(!isSelected)
                }
            }
        }
        .buttonStyle(PlatonOptionRowStyle(
            isSelected: isSelected,
            selectedFill: selectedFill,
            selectedBorderColor: selectedBorderColor,
            unselectedFill: unselectedFill,
            showsInsetRing: showsInsetRing
        ))
        // Patch 572: selected is a trait, not colour alone;
        // the tick fires once in the action above.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .foregroundStyle(PlatonColor.text)
    }
}

/// ButtonStyle twin of `PlatonButtonStyle` for option rows
/// (Patch 37): the row visuals render inside the style — the
/// same construction as every button verified working on
/// device (sex buttons, Continue) — instead of a `.plain`
/// button whose label carries its own background/clip. The
/// look is unchanged: full-width rounded rect, tinted when
/// selected, plain surface when not. (Patch 37 context: the
/// `.plain` construction never once registered a tap on
/// device — goal/activity rows are this component's only
/// uses — while the `PlatonButtonStyle` construction worked
/// everywhere; the wiring around the rows — state, action,
/// validation — verified correct, so the construction itself
/// was the remaining suspect.)
struct PlatonOptionRowStyle: ButtonStyle {
    var isSelected: Bool
    /// Selected fill. Default link-soft-2 (governing L2432 rule);
    /// pass the consuming page's pattern (e.g. surface-2 for
    /// theme rows, link-bg for sex rows) — do not rely on one
    /// page's selection style for all.
    var selectedFill: Color = PlatonColor.linkSoft2
    /// Selected border. Default link (L2432: link border + inset
    /// link ring — the ring renders as the inset overlay stroke
    /// in `makeBody`, Patch 73, SH-07).
    var selectedBorderColor: Color = PlatonColor.accent
    /// Patch 67 (V-05): unselected fill is surface — the
    /// `.pg-goal-opt` base (L2417; the `.sel` surface-2 at L2419
    /// is the selected state, not the base).
    var unselectedFill: Color = PlatonColor.surface
    /// Patch 73 (SH-07): the `.pg-goal-opt.sel` inset 1px link
    /// ring (L2432), rendered as a second overlay stroke inset
    /// 1pt inside the border, same link color. On by default:
    /// the style's defaults already encode the L2432 selected
    /// pattern (link-soft-2 + link border), and the ring
    /// completes it.
    var showsInsetRing: Bool = true
    /// Patch 565 (Apple-feel #10): disabled dims and never
    /// shows press feedback, like every other press style.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Patch 59 (D-40): row-button geometry — min-height
            // 56, card padding, `radiusS`. Padding sits inside
            // the min-height (content ~20pt + 28pt padding = ~48pt,
            // so the 56pt floor governs).
            .padding(.horizontal, PlatonLayout.cardPadH)
            .padding(.vertical, PlatonLayout.cardPadV)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.rowCardHeight, alignment: .leading)
            // Patch 42: the label is an HStack with a Spacer, and
            // without an explicit content shape the Spacer middle
            // of the row never hit-tests — taps (and XCTest's
            // center-point hittability check) land on dead space,
            // so the row looks tappable but never fires. The
            // rectangle makes the whole row rect tappable. This
            // is the actual root cause behind the setup rows never
            // selecting (Patch 37's rebuild kept the same label,
            // so it kept the dead zone; the sim walk's own log
            // proved it: both step-2 rows "unavailable" —
            // present but never hittable).
            .contentShape(Rectangle())
            .background(isSelected ? selectedFill : unselectedFill)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .stroke(isSelected ? selectedBorderColor : .clear, lineWidth: 1)
            )
            .overlay {
                if isSelected && showsInsetRing {
                    // Geometry-derived: the inset ring sits 1pt
                    // inside the `radiusS` border, so its radius
                    // is `radiusS - 1` (Patch 206, F219).
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS - 1, style: .continuous)
                        .stroke(selectedBorderColor, lineWidth: 1)
                        .padding(PlatonLayout.space1)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? PlatonOpacity.pressed : 1) : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
            .animation(PlatonMotion.spring, value: isSelected)
    }
}

/// One shared label/value row (Patch 31, UM-32): the label on the
/// left, caller-supplied trailing content on the right. Replaces
/// the local `recommendedRow` / `customMacroField` / `pickerRow`
/// helpers in ProfileSetup/Settings, which differed only in their
/// trailing content.
///
/// Patch 59 (D-41): the label defaults to 600 weight (reference
/// `.prow` labels are 600). This component is still the bare
/// HStack only — callers must wrap it in the `.prow` container
/// (surface fill, radius 18, padding 14/16) or sit it inside a
/// card/row that carries that geometry; the container was NOT
/// added to this component, so existing call sites' geometry is
/// unchanged.
struct PlatonLabeledRow<Trailing: View>: View {
    var label: String
    var labelWeight: Font.Weight
    /// Patch 567 (Apple handling #3): when given, the whole
    /// label side of the row is the tap target — tapping
    /// the label or the empty space focuses the field (or
    /// flips the toggle) in `trailing`, the way Apple form
    /// rows behave, instead of only the small box answering.
    /// The trailing control keeps its own taps. Nil (the
    /// default) is the row exactly as before.
    var onRowTap: (() -> Void)? = nil
    let trailing: Trailing

    init(
        label: String,
        labelWeight: Font.Weight = .semibold,
        onRowTap: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.label = label
        self.labelWeight = labelWeight
        self.onRowTap = onRowTap
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            if let onRowTap {
                Button(action: onRowTap) {
                    labelText
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                labelText
                Spacer()
            }
            trailing
        }
    }

    private var labelText: some View {
        Text(label)
            .platonFont(PlatonType.body, weight: labelWeight)
            .tracking(PlatonType.trackingRow)
            .foregroundStyle(PlatonColor.text)
    }
}

/// One shared unit pill (Patch 31, UM-32): the small label shown
/// beside a field ("years", "ft", "in", "cm", "lb"/"kg").
/// Previously a local helper in ProfileSetupView.
///
/// Patch 59 (D-42): `.punit` — 16pt/700, radius 10, link-colored
/// text, surface-2 fill, padding 10/12. The ft/in variant pads
/// 10/9: pass `horizontalPadding: 9` for ft/in pills.
///
/// Patch 93.2: 1pt `line`-color border. The surface-2 fill alone
/// is near-invisible on a white Light-theme sheet (white 0.58
/// over white), so the pill read as bare blue text — the Add
/// Food Portion row's "tbsp" floated with no box. The border
/// uses the existing hairline token (visible in both themes),
/// adds no size (overlay), and lands everywhere this pill is
/// used — including every Menu label built on it.
struct PlatonUnitPill: View {
    var text: String
    var horizontalPadding: CGFloat = 14
    /// Patch 318: optional floor so a one-letter unit ("g")
    /// still reads as a balanced box beside the 84pt amount
    /// field instead of a narrow chip. Nil (the default)
    /// keeps every existing call site content-sized; the
    /// unit text stays centred inside the wider box.
    var minWidth: CGFloat? = nil
    /// Patch 325: see PlatonOptionRow.labelWeight.
    var fontWeight: Font.Weight = .semibold

    var body: some View {
        Text(text)
            .platonFont(PlatonType.body, weight: fontWeight)
            .multilineTextAlignment(.center)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, PlatonLayout.space10)
            // Patch 206 (F227): 44pt floor, matching
            // `PlatonPInput`, so field + unit pill align in a
            // row (previously ~41 vs ~39).
            .frame(minWidth: minWidth, minHeight: 44)
            .background(PlatonColor.surfaceSecondary)
            .foregroundStyle(PlatonColor.accent)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
    }
}

/// Patch 326: the ONE compact date/time field. The system
/// compact DatePicker renders its value in system type at
/// system size — `.font` does not reach it — so beside
/// Platón rows it read bigger and blacker (Mesocycle
/// "Cycle start", Dec 19 screenshot). The picker stays the
/// tap target and popover, rendered clear; the visible
/// value is Platón type (body semibold) in the shared
/// 44pt field geometry, same height as every pill/input.
struct PlatonDateField: View {
    @Binding var date: Date
    var components: DatePickerComponents = .date
    var range: ClosedRange<Date>? = nil

    private var label: String {
        components == .hourAndMinute
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .omitted)
    }

    @ViewBuilder private var picker: some View {
        if let range {
            DatePicker("", selection: $date, in: range, displayedComponents: components)
        } else {
            DatePicker("", selection: $date, displayedComponents: components)
        }
    }

    var body: some View {
        ZStack {
            picker
                .labelsHidden()
                .datePickerStyle(.compact)
                .colorMultiply(.clear)
                .frame(minHeight: PlatonLayout.hitTarget)
            Text(label)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .padding(.vertical, PlatonLayout.space10)
                .padding(.horizontal, PlatonLayout.pillPadH)
                .frame(minHeight: PlatonLayout.hitTarget)
                .background(PlatonColor.surfaceSecondary)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                        .stroke(PlatonColor.line, lineWidth: 1)
                )
                .allowsHitTesting(false)
        }
        .accessibilityLabel(label)
    }
}

/// The ONE search field (Patch 24): a pill with a magnifier, as on
/// the web build's picker pages. Plain rectangular
/// `.textFieldStyle(.roundedBorder)` search fields are not used
/// for picker search anywhere: pickers use this. The clear button
/// is assistant-chosen (standard search-field behaviour); the
/// pill + magnifier shape is the web pattern.
struct PlatonSearchField: View {
    var placeholder: String
    @Binding var text: String
    /// Magnifier ink. Patch 59 (D-09): the default is now the link
    /// color (reference `.searchbar` color), extended from the
    /// existing accent-magnifier parameter — no second parameter
    /// was added. The beverage picker passes the accent blue
    /// explicitly, as before, and is unaffected. The type stays
    /// optional so any `iconColor: nil` call site still compiles
    /// (nil resolves to the same link color).
    var iconColor: Color? = PlatonColor.accent
    /// Patch 567 (Apple handling #4) added opt-in
    /// auto-focus; Patch 683 retires its last callers —
    /// food (588), beverage (614), and now exercise
    /// pick/swap/live-Add all open keyboard-down, list
    /// first, tap search to type. No call site opts in;
    /// the flag stays only so a future surface can ask
    /// explicitly. Default off.
    var autoFocus: Bool = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        // Patch 67 (V-02): `.searchbar` (L756–764) — surface
        // background (not surface-2), padding 0/16 (no container
        // vertical padding; the input carries 13pt vertical),
        // gap 10, link-colored magnifier, NO border: the 1pt
        // capsule stroke overlay is removed. The clear button is
        // KEPT deliberately: it is assistant-chosen standard
        // search-field behavior with no reference counterpart;
        // removing it is optional and was not done.
        HStack(spacing: PlatonLayout.space10) {
            Image(systemName: "magnifyingglass")
                .accessibilityHidden(true)
                // Patch 120 (N-34): the reference searchbar
                // magnifier is 18pt (`glyphSearch`, Patch 206);
                // this shared field serves both the food search
                // and the beverage picker, so both read the
                // same size.
                .platonFont(PlatonLayout.glyphSearch, maxScale: 1.3)
                .foregroundStyle(iconColor ?? PlatonColor.accent)
            TextField(placeholder, text: $text)
                // Patch 572: VoiceOver names the field from
                // its placeholder ("Search foods"), not the
                // typed text alone.
                .accessibilityLabel(placeholder)
                .platonFont(PlatonType.body, weight: .semibold)
                .foregroundStyle(PlatonColor.text)
                .padding(.vertical, PlatonLayout.space11)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                // Patch 557: the return key says Search, like
                // every system search field. (`.searchable`
                // itself would replace this settled pill with
                // the system bar — a look change, not taken.)
                .submitLabel(.search)
                .focused($searchFocused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(PlatonColor.faint)
                        .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(minHeight: PlatonLayout.hitTarget)
        .background(PlatonColor.surface)
        .clipShape(Capsule())
        .onAppear {
            // Patch 567 (#4): focus on the next runloop so
            // the keyboard rises with the sheet instead of
            // fighting its first layout pass. Patch 683:
            // no caller passes autoFocus, so search fields
            // open keyboard-down everywhere.
            if autoFocus {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
    }
}

/// The ONE card row (Patch 24): a surface row with an optional
/// star (favorites), an optional icon tile, a title + subtitle,
/// and caller-supplied trailing content (value text, a Toggle, or
/// a chevron via `showChevron`). Tapping anywhere except an inner
/// control runs `onTap`.
/// Inner controls (star, Toggle, trailing buttons) are sibling
/// controls inside the row: a tap on one runs that control, not
/// `onTap` — the same control-precedence the old Settings rows
/// relied on for their toggles. That precedence is device-only
/// to confirm for the star/trailing-button rows.
///
/// Patch 59 (D-35): the row is now the reference `.set-row`
/// surface variant — surface fill, radius 18, padding 14/16,
/// min-height 56 — NOT a 28pt glass `PlatonCard`. The three call
/// sites (Settings rows, Hydration `DrinkRowView`, FoodSearch
/// saved-meal rows) all use the same initializer, so all still
/// compile unchanged; the geometry change is the intended shared
/// fix, but Settings rows must be verified on device after it.
/// Food/Hydration rows inherit the `.set-row` geometry (the
/// reference `.foodrow` pads 11/12/11/8 — no separate food-row
/// variant was built; Phase 2 may add one). Title/subtitle follow
/// `.set-row .tn/.td`: title 16/700, `trackingRow`; subtitle
/// muted 14/500. The icon tile is `.set-row .ric`: 46×46
/// (`tileLarge`), `radiusS`, link-soft fill, 1px glass-line
/// border, link glyph (glyph
/// size 20pt is carried over — no reference glyph size is quoted
/// for `.ric`). No call site passes an icon tile except Settings,
/// so no tile parameterization was needed.
struct PlatonCardRow<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    var isStarred: Bool? = nil
    var onStar: (() -> Void)? = nil
    var showChevron: Bool = false
    /// Nil when the row is wrapped in a `NavigationLink` (which owns
    /// the tap): an `onTapGesture` on a link label swallows the
    /// link's tap, so the gesture is attached only when a handler
    /// is actually supplied (Patch 35: Settings rows were dead
    /// because they relied on an unbound path array; the link now
    /// owns the tap and `onTap` stays nil there).
    var onTap: (() -> Void)? = nil
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        isStarred: Bool? = nil,
        onStar: (() -> Void)? = nil,
        showChevron: Bool = false,
        onTap: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.isStarred = isStarred
        self.onStar = onStar
        self.showChevron = showChevron
        self.onTap = onTap
        self.trailing = trailing()
    }

    var body: some View {
        if let onTap {
            card
                // Patch 566 (#13): the card highlights under
                // the finger like a plain Apple row.
                .platonPressHighlight()
                .onTapGesture(perform: onTap)
        } else {
            card
        }
    }

    private var card: some View {
        HStack(spacing: PlatonLayout.gap) {
            if let isStarred, let onStar {
                Button(action: onStar) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .platonFont(PlatonType.title2)
                        // Patch 67 (N-04): `.favbtn` (L770–774) —
                        // surface-3 when off, link when on. Glyph
                        // size is unquoted in the source, so the
                        // prior 20pt glyph is kept unchanged.
                        .foregroundStyle(isStarred ? PlatonColor.accent : PlatonColor.surface3)
                }
                .buttonStyle(PlatonPressOpacityStyle())
                // Patch 566 (Apple-feel #15): the star answers
                // on a 44pt width; the negative padding keeps
                // its layout slot (and the title's position)
                // exactly where the 31.5pt frame put it.
                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                .contentShape(Rectangle())
                .padding(.horizontal, -(PlatonLayout.hitTarget - PlatonLayout.iconButtonSize) / 2)
                .accessibilityLabel(isStarred ? "Unstar \(title)" : "Star \(title)")
            }
            if let systemImage {
                ZStack {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                        .fill(PlatonColor.linkSoft)
                        .frame(width: PlatonLayout.tileLarge, height: PlatonLayout.tileLarge)
                        .overlay(
                            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                                .stroke(PlatonColor.glassLine, lineWidth: 1)
                        )
                    Image(systemName: systemImage)
                        // Patch 73 (SH-08): `.ric` glyphs are
                        // 21×21 in the reference static HTML
                        // (L4356–4406), stroke 1.9 — the old 20pt
                        // read 1pt small on all 10 settings rows.
                        // (The star glyph above keeps its 20pt:
                        // `.favbtn` size is unquoted. Patch 206:
                        // 21 is `tileLargeGlyph`.)
                        .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.accent)
                }
            }
            VStack(alignment: .leading, spacing: PlatonLayout.space1) {
                Text(title)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    // Patch 67 (V-07): `.set-row` (L1112) title
                    // color is var(--text), not SwiftUI `.primary`.
                    .foregroundStyle(PlatonColor.text)
                if let subtitle {
                    Text(subtitle)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                        // Patch 295: cap at two lines — long
                        // subtitles wrapped rows very tall at
                        // the 293 scale.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
            if showChevron {
                Image(systemName: "chevron.right")
                    .platonFont(PlatonLayout.glyphChevron, weight: .semibold, maxScale: 1.3)
                    .foregroundStyle(PlatonColor.faint)
            }
        }
        .padding(.vertical, PlatonLayout.cardPadV)
        .padding(.horizontal, PlatonLayout.cardPadH)
        .frame(maxWidth: .infinity, minHeight: PlatonLayout.rowCardHeight, alignment: .leading)
        .background(PlatonColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        // Patch 73 (SH-11): `.set-row { border: 1px solid
        // transparent }` (L1108–1113) — border-box, no visible
        // size difference; the border is transparent, so this
        // overlay only records the rule.
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .stroke(.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

/// Pressed-state wash for card rows (Patch 73, SH-11): the
/// reference `.set-row:active { background: var(--surface-2) }`
/// (L1108–1113). Apply as the `ButtonStyle` of a `NavigationLink`
/// whose label is a `PlatonCardRow` (the Settings list rows) —
/// the wash overlays the row while pressed and vanishes on
/// release. It replaces `.plain` on those links; it changes no
/// activation behaviour, only the pressed rendering.
struct PlatonPressedWashStyle: ButtonStyle {
    /// Patch 565 (Apple-feel #10): a disabled row dims and
    /// never washes — press feedback only for live controls.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                    .fill(PlatonColor.surface2)
                    .opacity(configuration.isPressed && isEnabled ? 1 : 0)
            }
            .opacity(isEnabled ? 1 : PlatonOpacity.disabled)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

/// Patch 519: shared press feedback for plain buttons — the
/// label dims to the pressed token while held, identical at
/// rest, so headers/pills/icons answer the tap.
struct PlatonPressOpacityStyle: ButtonStyle {
    /// Patch 565 (Apple-feel #10): disabled dims to the one
    /// disabled token and never shows the pressed dim, the
    /// way Apple's plain buttons behave. The one exception
    /// is Patch 564's hold-drag: header controls disable
    /// while a card is lifted so they cannot fire, and that
    /// transient inertness must NOT dim (the lifted card's
    /// look is settled) — those call sites pass
    /// `dimsWhenDisabled: false` explicitly.
    var dimsWhenDisabled: Bool = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(
                !isEnabled && dimsWhenDisabled
                    ? PlatonOpacity.disabled
                    : (configuration.isPressed && isEnabled ? PlatonOpacity.pressed : 1)
            )
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

/// Width of the actions revealed by a swipe (Patch 156: the
/// shared `SwipeableRow` component was deleted — zero call sites —
/// and this helper is kept for its reveal-arithmetic tests):
/// the open/closed rest state blended with the live drag, clamped
/// to `[0, actionsWidth]`. A left drag is negative, so it increases
/// the revealed width; a right drag decreases it. Pure helper, kept
/// at file scope so tests can pin the clamping without views.
func swipeableRevealedWidth(isOpen: Bool, dragTranslation: CGFloat, actionsWidth: CGFloat) -> CGFloat {
    let base = isOpen ? actionsWidth : 0
    return min(actionsWidth, max(0, base - dragTranslation))
}

/// The one swipe Delete block (Patch 91.7): trash icon over the
/// "Delete" label, navy `deleteInk` in BOTH themes (Patch 561:
/// white on the salmon was 2.30:1; the salmon fill is the
/// user's settled softening and stays), `deleteFill` fill —
/// the reference `.swipe-act.del` form (v.126 L983–989: column
/// flex, 3px gap, footnote/600, white; L32627:
/// `TRASH_SVG + "<span>Delete</span>"`). Used by the Hydration
/// log row, the Hydration picker row, and the Nutrition Delete,
/// so the three can never drift apart again. Width is
    /// caller-supplied (all three pass the shared 76pt
/// `swipeActionWidth`); the disabled gate stays at the call
/// site, because each surface gates it differently. NOTE:
/// `deleteInk` deliberately, NOT `buttonInk` — `buttonInk`
/// flips with the theme, while the salmon fill does not,
/// so its ink must not either.
struct PlatonSwipeDeleteButton: View {
    var width: CGFloat
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: PlatonLayout.space3) {
                Image(systemName: "trash")
                    .platonFont(PlatonType.body, weight: .semibold)
                Text("Delete")
                    .platonFont(PlatonType.footnote, weight: .semibold)
            }
        }
        // Patch 520: label answers the press like every other
        // button; the deleteFill block behind it is outside
        // the button and does not dim.
        .buttonStyle(PlatonPressOpacityStyle())
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(PlatonColor.deleteFill)
        .foregroundStyle(PlatonColor.deleteInk)
    }
}

/// Patch 534: the one swipe positive-action block — swipe
/// RIGHT reveals this (Copy/Edit/Star/Rename, each surface's
/// existing action), mirroring `PlatonSwipeDeleteButton`
/// exactly: icon over label, solid `accent` fill,
/// `buttonInk` ink, same type tokens and press feedback.
/// Replaces the inline Copy/Edit blocks the food and recipe
/// rows each hand-built, so the positive side can never
/// drift from the Delete side.
struct PlatonSwipeActionButton: View {
    var title: String
    var systemImage: String
    var width: CGFloat
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: PlatonLayout.space3) {
                Image(systemName: systemImage)
                    .platonFont(PlatonType.body, weight: .semibold)
                Text(title)
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .tracking(PlatonType.trackingCaption)
            }
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(PlatonColor.accent)
        .foregroundStyle(PlatonColor.buttonInk)
    }
}

// MARK: - Hand-built UIKit swipe rows (Patch 110, F21)

/// Patch 559 (Apple-feel #4): ONE swipe rule on every tab.
/// The per-tab `SwipeRowLayout` (Hydration grow-slot vs
/// Nutrition translate) and `SwipeRowSettleRule` (hydration
/// vs food tie formulas, 0.2s+0.05s delay vs 0.22s) are
/// deleted: every row translates its content over fixed
/// action blocks (the Mail form), tracks the finger 1:1
/// once direction locks, rubber-bands past the end stop,
/// and settles on a velocity-aware spring to the detent
/// the finger's position AND velocity point at. Look at
/// rest, actions, colors, and widths are unchanged.

/// Hand-built UIKit swipe row (Patch 110, F21). The row's
/// `DragGesture` is gone: SwiftUI's gesture installs no UIKit
/// recogniser anywhere reachable (109.2/109.3 sweep evidence),
/// so its arbitration against the enclosing `ScrollView` happened
/// inside SwiftUI's black box and stuck vertical flicks through
/// five gating rounds. This component owns the swipe end to end
/// with ONE `UIPanGestureRecognizer` on a real `UIView`, so its
/// delegate IS consulted and vertical drags fail fast.
///
/// Structure: the row's SwiftUI content and its SwiftUI action
/// slot are hosted in two `UIHostingController`s inside one
/// wrapper view. The slot sits BEHIND the content; the wrapper
/// positions both imperatively (see `SwipeRowHostCoordinator`)
/// and clips to the row shape. No SwiftUI state is written
/// during a drag — the drag drives the layout directly, and
/// only the settled open/closed state is reported back through
/// the `isOpen` binding, so the row's tap handlers keep reading
/// the settled state exactly as before. The slot buttons are
/// the caller's own SwiftUI views, so the look, labels, icons,
/// colors, and callbacks are unchanged by construction.
///
/// Arbitration: the pan's delegate answers
/// `gestureRecognizerShouldBegin` with NO for a predominantly
/// vertical drag (`|dy| >= 12` and `|dy| > |dx| * 1.4` — the
/// app's own thresholds, reused verbatim), so the row pan fails
/// before it begins and the scroll view's pan takes the touch.
/// Anything else returns YES. Patch 266: the row pan and the
/// scroll view's pan recognize SIMULTANEOUSLY, because the
/// begin gate is consulted once with a small first sample — a
/// slow drag began the row pan, the scroll pan failed for that
/// touch, and the mid-gesture vertical yield then stranded the
/// drag (slow drag dead, flick free: the Dec 9 phone
/// signature). With simultaneous recognition a vertical drag
/// scrolls while the row yields, and a committed horizontal
/// swipe freezes the scroll view until gesture end. No failure
/// requirement is set against the scroll view's pan and its
/// recognisers and delegates are never touched. Patch 559:
/// direction locks on a 6pt sample (the old 24pt / 2.0x
/// commit gate was a dead zone, then the row jumped the
/// full 24pt to catch the finger); from the lock the row
/// tracks 1:1, rubber-bands past its end stop instead of
/// hitting a wall, and settles on one spring whose initial
/// velocity is the finger's release velocity — a flick
/// opens/shuts from a short travel, a slow drag decides by
/// position. Opening a row closes any other open row, and
/// scrolling the list closes an open row (Mail).
///
/// Patch 534: one shared swipe language on this host —
/// swipe RIGHT reveals the leading positive action, swipe
/// LEFT reveals Delete; dragging past
/// `PlatonLayout.swipeFullThreshold` (55% of the row width
/// at most) ticks haptically and releasing there fires
/// that side's action instead of settling open. A side
/// with no full-swipe action caps at its actions width,
/// exactly as before.
///
/// This type is intentionally NOT private: the Hydration and
/// Nutrition rows in other files construct it (the Patch 107
/// lesson — a private shared component is invisible to its
/// call sites).
struct SwipeRowHost<Content: View, Actions: View>: UIViewRepresentable {
    var actionsWidth: CGFloat
    var cornerRadius: CGFloat
    @Binding var isOpen: Bool
    /// Patch 534: the leading (swipe-RIGHT) side. Width 0 /
    /// nil actions = no leading side, exactly the pre-534
    /// row. Type-erased like the hosted roots already are,
    /// so the generic signature (and every existing call
    /// site) is unchanged.
    var leadingActionsWidth: CGFloat
    @Binding var isLeadingOpen: Bool
    var leadingActions: AnyView?
    /// Patch 534: full-swipe actions. Nil = that side never
    /// arms; the reveal caps at the actions width as before.
    var onFullSwipeLeading: (() -> Void)?
    var onFullSwipeTrailing: (() -> Void)?
    var content: Content
    var actions: Actions

    init(
        actionsWidth: CGFloat,
        cornerRadius: CGFloat,
        isOpen: Binding<Bool>,
        leadingActionsWidth: CGFloat = 0,
        isLeadingOpen: Binding<Bool> = .constant(false),
        leadingActions: AnyView? = nil,
        onFullSwipeLeading: (() -> Void)? = nil,
        onFullSwipeTrailing: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.actionsWidth = actionsWidth
        self.cornerRadius = cornerRadius
        self._isOpen = isOpen
        self.leadingActionsWidth = leadingActionsWidth
        self._isLeadingOpen = isLeadingOpen
        self.leadingActions = leadingActions
        self.onFullSwipeLeading = onFullSwipeLeading
        self.onFullSwipeTrailing = onFullSwipeTrailing
        self.content = content()
        self.actions = actions()
    }

    func makeCoordinator() -> SwipeRowHostCoordinator {
        SwipeRowHostCoordinator()
    }

    /// Patch 266.1: if the row leaves the hierarchy mid-swipe
    /// (sheet dismissed, entry deleted by another path), the
    /// gesture-end unfreeze may never run — restore scrolling
    /// here so a freeze can never outlive the row.
    static func dismantleUIView(_ uiView: SwipeRowHostView, coordinator: SwipeRowHostCoordinator) {
        coordinator.teardown()
    }

    func makeUIView(context: Context) -> SwipeRowHostView {
        let hostView = SwipeRowHostView()
        context.coordinator.attach(to: hostView)
        updateUIView(hostView, context: context)
        return hostView
    }

    func updateUIView(_ uiView: SwipeRowHostView, context: Context) {
        context.coordinator.update(
            hostView: uiView,
            content: AnyView(content),
            actions: AnyView(actions),
            actionsWidth: actionsWidth,
            cornerRadius: cornerRadius,
            isOpen: $isOpen,
            leadingActions: leadingActions,
            leadingActionsWidth: leadingActionsWidth,
            isLeadingOpen: $isLeadingOpen,
            onFullSwipeLeading: onFullSwipeLeading,
            onFullSwipeTrailing: onFullSwipeTrailing
        )
    }

    /// The row's height comes from its SwiftUI content: ask the
    /// content hosting view for its fitting height at the
    /// proposed width. A nil width proposal or a degenerate
    /// fitting height falls back to SwiftUI's default sizing.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SwipeRowHostView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        // Patch 470 (uneven spacing, Dec 22 screenshot): ask
        // the hosting CONTROLLER, not its view. The view's
        // sizeThatFits priced wrapped text at a narrower
        // width than the row finally gets, so a long food
        // name measured two lines, rendered one truncated
        // line centred in a two-line host, and left a double
        // gap above and below that row (17.3pt vs the 8.5pt
        // row gap everywhere else). The controller API
        // measures at the proposed width, so the host height
        // is the height the content actually renders at.
        let fitted = context.coordinator.contentHost.sizeThatFits(
            in: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        guard fitted.height > 0 else { return nil }
        return CGSize(width: width, height: fitted.height)
    }
}

/// The wrapper view: a plain `UIView` whose children are
/// positioned by its coordinator. It owns the row-shape clip
/// (the hosted content's own clip moves with the content while
/// translating, so the fixed wrapper clip is the binding one).
final class SwipeRowHostView: UIView {
    weak var layoutOwner: (any SwipeRowHostLayoutOwner)?

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutOwner?.layoutChildren(in: self)
    }
}

/// Layout source for `SwipeRowHostView`: the coordinator owns
/// the revealed width and positions the hosted children from
/// it, so `layoutSubviews` stays a pure function of
/// coordinator state.
protocol SwipeRowHostLayoutOwner: AnyObject {
    func layoutChildren(in hostView: SwipeRowHostView)
}

/// The UIKit half of `SwipeRowHost`: owns the two hosting
/// controllers, the one pan recogniser, the drag gates, the
/// settle animation, and the `isOpen` binding bridge.
///
/// The hosting controllers are type-erased (`AnyView` roots)
/// on purpose: a generic coordinator would put the pan action
/// and delegate methods on a generic `NSObject` subclass, which
/// cannot be verified without a compiler on this machine. The
/// erased roots are refreshed from the representable on every
/// update; the wrapped views diff inside their hosting
/// controllers exactly as they would unhosted.
///
/// State discipline: `revealedWidth` is the single layout
/// truth. During a drag it is written directly from the pan
/// handler and the wrapper lays out immediately — no SwiftUI
/// state write, no body invalidation, no animation. On settle,
/// the target open state is reported through the binding at
/// decision time (matching the old `onEnded`, which flipped
/// the open state inside its animation transaction) and the
/// layout animates to the settled position. `currentOpen`
/// mirrors the binding outside an interaction; while an
/// interaction runs, the coordinator owns it.
final class SwipeRowHostCoordinator: NSObject, UIGestureRecognizerDelegate, SwipeRowHostLayoutOwner {
    let contentHost = UIHostingController(rootView: AnyView(EmptyView()))
    let actionsHost = UIHostingController(rootView: AnyView(EmptyView()))
    /// Patch 534: leading (swipe-right) actions host, behind
    /// the content like the trailing one.
    let leadingHost = UIHostingController(rootView: AnyView(EmptyView()))

    private weak var hostView: SwipeRowHostView?
    private let pan = UIPanGestureRecognizer()

    private var actionsWidth: CGFloat = 0
    private var isOpenBinding: Binding<Bool>?
    private var leadingActionsWidth: CGFloat = 0
    private var isLeadingOpenBinding: Binding<Bool>?
    private var onFullSwipeLeading: (() -> Void)?
    private var onFullSwipeTrailing: (() -> Void)?

    private var currentOpen = false
    private var currentLeadingOpen = false
    private var lastAppliedOpen: Bool?
    private var lastAppliedLeadingOpen: Bool?
    private var revealedWidth: CGFloat = 0
    private var leadingRevealedWidth: CGFloat = 0
    private var isInteracting = false
    private var animationToken = 0

    private var gestureBaseOpen = false
    private var gestureBaseLeadingOpen = false
    private var verticalLocked = false
    /// Patch 559: direction lock. `horizontalLocked` once a
    /// 6pt sample proves horizontal intent; `lockOffsetX` is
    /// the signed 6pt sample subtracted from the translation
    /// so tracking starts at the settled position with no
    /// jump and no dead zone. `isDragging` is the pan itself
    /// (vs `isInteracting`, which also covers the settle
    /// animation) — outside closes may interrupt a settle
    /// but never a finger.
    private var horizontalLocked = false
    private var lockOffsetX: CGFloat = 0
    private var isDragging = false
    /// Patch 559: every live row, weakly held, so opening
    /// one row closes any other open row app-wide (Mail).
    private static let registry =
        NSHashTable<SwipeRowHostCoordinator>.weakObjects()
    /// Patch 559: scroll-close observation on the enclosing
    /// scroll view while this row sits open.
    private var scrollObservation: NSKeyValueObservation?
    private weak var observedScrollView: UIScrollView?
    private var scrollAnchorY: CGFloat = 0
    /// Patch 534: which full-swipe side is armed right now
    /// (-1 trailing, +1 leading, 0 none) — the haptic tick
    /// fires only on the crossing into armed.
    private var armedSide = 0
    /// Patch 585: last stand-down post to an enclosing
    /// pager/tab swipe, throttled — a slow row swipe
    /// can take over 0.6s to reach the tab swipe's
    /// 16pt start, outliving the one post at lock.
    private var lastInnerPostAt: Date?
    private let tickFeedback = UISelectionFeedbackGenerator()

    /// Patch 266 (F21): the enclosing scroll view, found lazily
    /// by walking the superview chain on first gesture (at
    /// `attach` time the row is not yet in the hierarchy, so the
    /// walk cannot run there). Weak: the scroll view owns the
    /// row, never the reverse. Nil-safe — if no scroll view is
    /// found, arbitration is exactly the pre-266 behavior.
    private weak var enclosingScrollView: UIScrollView?
    /// True only while this row has frozen the enclosing scroll
    /// view for a committed horizontal swipe, so the unfreeze
    /// restores exactly what this row changed and nothing else.
    private var didFreezeScroll = false

    override init() {
        super.init()
        contentHost.view.backgroundColor = .clear
        contentHost.view.isOpaque = false
        actionsHost.view.backgroundColor = .clear
        actionsHost.view.isOpaque = false
        leadingHost.view.backgroundColor = .clear
        leadingHost.view.isOpaque = false
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.delegate = self
    }

    func attach(to hostView: SwipeRowHostView) {
        self.hostView = hostView
        hostView.layoutOwner = self
        hostView.clipsToBounds = true
        // Actions first: behind the content.
        hostView.addSubview(leadingHost.view)
        hostView.addSubview(actionsHost.view)
        hostView.addSubview(contentHost.view)
        hostView.addGestureRecognizer(pan)
        Self.registry.add(self)
        hostView.setNeedsLayout()
    }

    /// Patch 559: dismantle path — restore scrolling, stop
    /// watching it, and leave the open-row registry, so no
    /// freeze, observation, or stale row outlives the view.
    func teardown() {
        unfreezeScroll()
        stopScrollObservation()
        Self.registry.remove(self)
    }

    deinit {
        scrollObservation?.invalidate()
    }

    func update(
        hostView: SwipeRowHostView,
        content: AnyView,
        actions: AnyView,
        actionsWidth: CGFloat,
        cornerRadius: CGFloat,
        isOpen: Binding<Bool>,
        leadingActions: AnyView?,
        leadingActionsWidth: CGFloat,
        isLeadingOpen: Binding<Bool>,
        onFullSwipeLeading: (() -> Void)?,
        onFullSwipeTrailing: (() -> Void)?
    ) {
        self.actionsWidth = actionsWidth
        self.isOpenBinding = isOpen
        self.leadingActionsWidth = leadingActionsWidth
        self.isLeadingOpenBinding = isLeadingOpen
        self.onFullSwipeLeading = onFullSwipeLeading
        self.onFullSwipeTrailing = onFullSwipeTrailing
        hostView.layer.cornerRadius = cornerRadius
        contentHost.rootView = content
        actionsHost.rootView = actions
        leadingHost.rootView = leadingActions ?? AnyView(EmptyView())
        let open = isOpen.wrappedValue
        let leadingOpen = isLeadingOpen.wrappedValue
        // While a drag or settle animation runs, the coordinator
        // owns the open state; a stray update carrying the stale
        // pre-settle value must not clobber it.
        if !isInteracting {
            currentOpen = open
            currentLeadingOpen = leadingOpen
        }
        guard !isInteracting else { return }
        if let applied = lastAppliedOpen, applied == open,
           let appliedLeading = lastAppliedLeadingOpen, appliedLeading == leadingOpen {
            return
        }
        if lastAppliedOpen == nil {
            // First layout: apply the settled position without
            // animating (a row never animates in on appear).
            lastAppliedOpen = open
            lastAppliedLeadingOpen = leadingOpen
            revealedWidth = open ? actionsWidth : 0
            leadingRevealedWidth = leadingOpen ? leadingActionsWidth : 0
            hostView.setNeedsLayout()
            return
        }
        // A SwiftUI-side open change (the tap-to-close path):
        // settle on the one spring, from rest.
        if open || leadingOpen {
            Self.closeOtherRows(except: self)
        }
        animateSettled(trailing: open, leading: leadingOpen, velocity: 0)
    }

    // MARK: Layout

    func layoutChildren(in hostView: SwipeRowHostView) {
        let bounds = hostView.bounds
        let revealed = revealedWidth
        // Patch 211 (user video, Dec 13, 2026): reset the
        // transform BEFORE setting frames. A view's frame is
        // undefined while a non-identity transform is applied —
        // setting `frame = bounds` mid-swipe shifted the
        // content's center by the current reveal on every
        // layout pass, so the row drifted and ghosted against
        // the actions instead of tracking the finger. Identity
        // first, frames second, transform last: the layout is
        // then a pure function of `revealedWidth` again.
        contentHost.view.transform = .identity
        // Patch 352 (swipe bars leaking, Dec 20 video): the
        // host can be taller than the content's fitted height
        // (tall wrapped instruction step: sizeThatFits priced
        // more lines than the final width wraps to), and the
        // actions filled the full host height — Edit/Delete
        // bars peeked out above and below the card while
        // closed. Actions and content now share the content's
        // FITTED height, centred in the host, and the actions
        // are hidden outright while nothing is revealed, so
        // no bar can show outside the card at any height.
        let fittedHeight = min(
            bounds.height,
            max(0, contentHost.sizeThatFits(
                in: CGSize(width: bounds.width, height: .greatestFiniteMagnitude)
            ).height)
        )
        let rowHeight = fittedHeight > 0 ? fittedHeight : bounds.height
        let rowY = (bounds.height - rowHeight) / 2
        actionsHost.view.isHidden = revealed <= 0.5
        leadingHost.view.isHidden = leadingRevealedWidth <= 0.5
        // Patch 534: past the actions width (full-swipe
        // overshoot) the fixed-width action block leaves a
        // gap beside it; the host paints that gap the
        // action's own solid color, so the block reads as
        // one expanding Mail-style fill — never a see-through
        // strip, never a ghost of the card behind.
        if revealed > actionsWidth, actionsWidth > 0 {
            hostView.backgroundColor = UIColor(PlatonColor.deleteFill)
        } else if leadingRevealedWidth > leadingActionsWidth, leadingActionsWidth > 0 {
            hostView.backgroundColor = UIColor(PlatonColor.accent)
        } else {
            hostView.backgroundColor = .clear
        }
        // Patch 559: the one layout — action blocks fixed at
        // their edges beneath the content, content translates
        // over them (Mail). Hydration's grow-slot form, which
        // shrank the content and re-wrapped its text mid-drag,
        // is gone; at rest and fully open every row renders
        // exactly as before.
        let trailingFrameWidth = max(actionsWidth, revealed)
        actionsHost.view.frame = CGRect(
            x: bounds.width - trailingFrameWidth, y: rowY, width: trailingFrameWidth, height: rowHeight
        )
        let leadingFrameWidth = max(leadingActionsWidth, leadingRevealedWidth)
        leadingHost.view.frame = CGRect(x: 0, y: rowY, width: leadingFrameWidth, height: rowHeight)
        contentHost.view.frame = CGRect(x: 0, y: rowY, width: bounds.width, height: rowHeight)
        contentHost.view.transform = CGAffineTransform(
            translationX: leadingRevealedWidth - revealed, y: 0
        )
        ensureScrollObservation()
    }

    private func settledRevealed() -> CGFloat {
        currentOpen ? actionsWidth : 0
    }

    private func settledLeadingRevealed() -> CGFloat {
        currentLeadingOpen ? leadingActionsWidth : 0
    }

    /// Patch 534: the full-swipe arm point for this row —
    /// the shared threshold, capped at 55% of the row width
    /// so a narrow row arms proportionally.
    private func fullSwipeThreshold() -> CGFloat {
        let width = hostView?.bounds.width ?? 0
        guard width > 0 else { return PlatonLayout.swipeFullThreshold }
        return min(PlatonLayout.swipeFullThreshold, width * 0.55)
    }

    /// Patch 559: free 1:1 travel for one side — the actions
    /// width, or — when that side has a full-swipe action —
    /// past the arm point by the same 48pt overshoot Patch
    /// 534 allowed, so full-swipe finger travel is unchanged.
    /// Past free travel the row rubber-bands (below) instead
    /// of stopping dead against a wall.
    private func freeTravel(actionsWidth sideWidth: CGFloat, fullAction: (() -> Void)?) -> CGFloat {
        guard sideWidth > 0 else { return 0 }
        guard fullAction != nil else { return sideWidth }
        return fullSwipeThreshold() + 48
    }

    /// Patch 559: displayed offset for a raw signed finger
    /// offset (positive = swiped right, leading revealed;
    /// negative = swiped left, trailing revealed). 1:1 up to
    /// free travel; past it, UIScrollView's rubber-band
    /// curve (coefficient 0.55 over the row width) so the
    /// row keeps yielding with diminishing travel and
    /// springs back on release. A side with no actions
    /// (set-row right, bundled-drink left) never moves —
    /// there is no block to reveal and a blank peek would
    /// read as a ghost.
    private func displayedOffset(_ rawOffset: CGFloat) -> CGFloat {
        let sideWidth = rawOffset > 0 ? leadingActionsWidth : actionsWidth
        guard sideWidth > 0 else { return 0 }
        let fullAction = rawOffset > 0 ? onFullSwipeLeading : onFullSwipeTrailing
        let free = freeTravel(actionsWidth: sideWidth, fullAction: fullAction)
        let magnitude = abs(rawOffset)
        guard magnitude > free else { return rawOffset }
        let excess = magnitude - free
        let dimension = max(hostView?.bounds.width ?? 0, 1)
        let rubber = (excess * dimension * 0.55) / (dimension + 0.55 * excess)
        return (free + rubber) * (rawOffset > 0 ? 1 : -1)
    }

    /// Applies a signed row offset through the rubber band.
    /// One signed value, so the two sides can never show at
    /// once mid-drag.
    private func applyOffset(_ offset: CGFloat) {
        let displayed = displayedOffset(offset)
        let trailing = max(0, -displayed)
        let leading = max(0, displayed)
        guard trailing != revealedWidth || leading != leadingRevealedWidth else { return }
        revealedWidth = trailing
        leadingRevealedWidth = leading
        hostView?.setNeedsLayout()
        hostView?.layoutIfNeeded()
    }

    private func applySettledOffset() {
        applyOffset(settledLeadingRevealed() - settledRevealed())
    }

    /// Animates the layout to a settled open/closed position
    /// on the one spring (Patch 559): 0.35s response matching
    /// `PlatonMotion.spring`, damping 0.9 so the row lands
    /// on its detent without bouncing past it into the
    /// opposite blank, and initial velocity inherited from
    /// the finger (release velocity over remaining distance,
    /// clamped) so a flick settles fast and a slow drag
    /// settles gently — the same motion on every tab, for
    /// gesture settles and tap-to-close alike. Reduce Motion
    /// cuts straight to the detent. The completion only
    /// clears the interaction flag for the animation it
    /// started (a newer gesture invalidates the token) and
    /// re-reports the state, which is a no-op when the
    /// decision-time report already landed.
    private func animateSettled(trailing open: Bool, leading leadingOpen: Bool, velocity: CGFloat) {
        animationToken += 1
        let token = animationToken
        lastAppliedOpen = open
        lastAppliedLeadingOpen = leadingOpen
        if !open, !leadingOpen {
            stopScrollObservation()
        }
        let target = open ? actionsWidth : 0
        let leadingTarget = leadingOpen ? leadingActionsWidth : 0
        if UIAccessibility.isReduceMotionEnabled {
            revealedWidth = target
            leadingRevealedWidth = leadingTarget
            hostView?.setNeedsLayout()
            hostView?.layoutIfNeeded()
            isInteracting = false
            reportOpen(open)
            reportLeadingOpen(leadingOpen)
            ensureScrollObservation()
            return
        }
        isInteracting = true
        let currentOffset = leadingRevealedWidth - revealedWidth
        let targetOffset = leadingTarget - target
        let distance = targetOffset - currentOffset
        let springVelocity = abs(distance) > 1
            ? min(max(velocity / distance, -1), 1.5)
            : 0
        UIView.animate(
            withDuration: 0.35,
            delay: 0,
            usingSpringWithDamping: 0.9,
            initialSpringVelocity: springVelocity,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: {
                self.revealedWidth = target
                self.leadingRevealedWidth = leadingTarget
                self.hostView?.setNeedsLayout()
                self.hostView?.layoutIfNeeded()
            },
            completion: { [weak self] _ in
                guard let self, token == self.animationToken else { return }
                self.isInteracting = false
                self.reportOpen(open)
                self.reportLeadingOpen(leadingOpen)
                // Re-anchor scroll-close at the resting offset,
                // so drift during the settle cannot close the
                // row on the next 1pt of scroll.
                self.stopScrollObservation()
                self.ensureScrollObservation()
            }
        )
    }

    /// Patch 559: close this row because something outside
    /// it happened — another row opening, or the list
    /// scrolling (Mail). Interrupts a settle animation, never
    /// a finger: a row being dragged owns itself.
    private func closeIfOpenFromOutside() {
        guard currentOpen || currentLeadingOpen, !isDragging else { return }
        reportOpen(false)
        reportLeadingOpen(false)
        animateSettled(trailing: false, leading: false, velocity: 0)
    }

    /// Patch 559: one open row at a time, app-wide.
    private static func closeOtherRows(except row: SwipeRowHostCoordinator) {
        for other in registry.allObjects where other !== row {
            other.closeIfOpenFromOutside()
        }
    }

    /// Patch 559: while this row sits open, watch the
    /// enclosing scroll view; scrolling the list more than
    /// 2pt from where the row settled closes it (Mail).
    /// Started from layout (the row is in the hierarchy
    /// there) and re-anchored when a settle lands; stopped
    /// on close, teardown, and deinit. The row's own
    /// committed swipe freezes scrolling, and the callback
    /// also ignores this row's drag, so a swipe can never
    /// close itself.
    private func ensureScrollObservation() {
        guard currentOpen || currentLeadingOpen, !isDragging else { return }
        guard let scrollView = resolveEnclosingScrollView() else { return }
        if observedScrollView === scrollView, scrollObservation != nil { return }
        stopScrollObservation()
        observedScrollView = scrollView
        scrollAnchorY = scrollView.contentOffset.y
        scrollObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
            guard let self, !self.isDragging, !self.didFreezeScroll else { return }
            guard abs(scrollView.contentOffset.y - self.scrollAnchorY) > 2 else { return }
            self.stopScrollObservation()
            self.closeIfOpenFromOutside()
        }
    }

    private func stopScrollObservation() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
    }

    /// Reports a settled open state to SwiftUI. The coordinator's
    /// mirror updates synchronously so a gesture starting on the
    /// next runloop turn reads the decided state; the binding
    /// write hops to the next runloop turn (the in-tree
    /// `KeyboardOverlapReader` precedent) so SwiftUI never sees
    /// state change mid-update.
    private func reportOpen(_ open: Bool) {
        guard open != currentOpen else { return }
        currentOpen = open
        guard let binding = isOpenBinding else { return }
        DispatchQueue.main.async {
            if binding.wrappedValue != open {
                binding.wrappedValue = open
            }
        }
    }

    /// Patch 534: leading twin of `reportOpen`.
    private func reportLeadingOpen(_ open: Bool) {
        guard open != currentLeadingOpen else { return }
        currentLeadingOpen = open
        guard let binding = isLeadingOpenBinding else { return }
        DispatchQueue.main.async {
            if binding.wrappedValue != open {
                binding.wrappedValue = open
            }
        }
    }

    private func cancelInFlightAnimation() {
        animationToken += 1
        contentHost.view.layer.removeAllAnimations()
        actionsHost.view.layer.removeAllAnimations()
        leadingHost.view.layer.removeAllAnimations()
        hostView?.layer.removeAllAnimations()
    }

    // MARK: Arbitration

    /// The gate the SwiftUI gesture could never provide: this
    /// recogniser is ours and its delegate is consulted. A
    /// predominantly vertical drag — past the app's own 12pt
    /// floor and 1.4x ratio, the same numbers the old SwiftUI
    /// gates used — fails the row pan before it begins, so the
    /// scroll view's pan takes the touch at once. Anything
    /// else, including a drag too small to judge yet, defers
    /// (returns true) and is decided by the drag handler.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let view = pan.view else { return true }
        let translation = pan.translation(in: view)
        let vertical = abs(translation.y) >= 12 && abs(translation.y) > abs(translation.x) * 1.4
        if vertical {
            return false
        }
        return true
    }

    /// Patch 266 (F21, the Dec 9 phone signature: slow vertical
    /// drag from a row does nothing, a flick unfreezes it).
    /// Root cause by code + signature: `shouldBegin` above is
    /// consulted ONCE, with the drag's first small sample. A
    /// slow drag's first sample is under the 12pt floor, so the
    /// row pan begins; under UIKit's default non-simultaneous
    /// arbitration the scroll view's pan then FAILS for that
    /// touch. When a later sample proves vertical, the yield in
    /// `handlePan` cancels the row pan — but the scroll pan is
    /// already failed, so nobody owns the touch and the drag is
    /// dead. A flick's first sample is already past the floor,
    /// `shouldBegin` refuses, and the scroll pan wins at once.
    /// That is exactly slow-dead / flick-free, on both tabs,
    /// because both share this host.
    ///
    /// Fix: let the row pan and the enclosing scroll view's pan
    /// recognize SIMULTANEOUSLY (the candidate design recorded
    /// in the Patch 110.3 companion). Both track the touch: a
    /// vertical drag scrolls while the row's vertical lock
    /// parks the slot and yields; a horizontal drag reveals,
    /// and once it commits (24pt / 2.0x, unchanged) the scroll
    /// view is frozen for the rest of that touch so the content
    /// cannot drift under the reveal. This mirrors the
    /// reference stack's `activeOffsetX` / `failOffsetY`
    /// arbitration (BWS: react-native-gesture-handler +
    /// ReanimatedSwipeable): direction decides ownership, and
    /// neither recogniser can strand the touch. No
    /// `require(toFail:)` — that reintroduces the ordering
    /// problem in the other direction. The scroll view's
    /// recognisers, delegate, and touch-delay settings are
    /// never touched; only `isScrollEnabled` toggles, and only
    /// between commit and gesture end.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Only with a scroll view's own pan. Everything else
        // (taps, the day-swipe, navigation pans) keeps the
        // default exclusive arbitration.
        otherGestureRecognizer.view is UIScrollView
    }

    /// Finds (and caches) the enclosing scroll view by walking
    /// the superview chain. Called lazily from the gesture
    /// handler, when the row is guaranteed in the hierarchy.
    private func resolveEnclosingScrollView() -> UIScrollView? {
        // Patch 266.1: trust the cache only while it is still an
        // ancestor — a reparented row must freeze its new scroll
        // view, not the old one.
        if let enclosingScrollView, let hostView,
           hostView.isDescendant(of: enclosingScrollView) {
            return enclosingScrollView
        }
        enclosingScrollView = nil
        var ancestor = hostView?.superview
        while let view = ancestor {
            if let scrollView = view as? UIScrollView {
                enclosingScrollView = scrollView
                return scrollView
            }
            ancestor = view.superview
        }
        return nil
    }

    /// Freezes the enclosing scroll view for a committed
    /// horizontal swipe (Patch 266). Setting `isScrollEnabled`
    /// false cancels the scroll pan for this touch and stops
    /// any momentum, so the reveal cannot fight a drifting
    /// content offset.
    private func freezeScrollForSwipe() {
        // Patch 266.1: zero-width rows reveal nothing — never
        // freeze their scroll view. Patch 534: a row with
        // only a leading side (bundled drink-picker rows,
        // Star) does reveal, so it freezes like any other.
        guard actionsWidth > 0 || leadingActionsWidth > 0, !didFreezeScroll,
              let scrollView = resolveEnclosingScrollView() else { return }
        didFreezeScroll = true
        scrollView.isScrollEnabled = false
    }

    /// Restores scrolling after a freeze. Safe to call on every
    /// gesture-end path: it only acts if this row froze it.
    func unfreezeScroll() {
        guard didFreezeScroll else { return }
        didFreezeScroll = false
        enclosingScrollView?.isScrollEnabled = true
    }

    // MARK: Drag handling

    /// Patch 559 drag handling — immediate tracking, one
    /// rule. Direction locks on the first 6pt sample that
    /// proves intent: vertical-dominant yields to the scroll
    /// view (and closes this row if it was open — scrolling
    /// closes, Mail), horizontal-dominant locks the swipe,
    /// freezes scrolling (Patch 266), closes any other open
    /// row, and from there the row tracks the finger 1:1
    /// with the 6pt lock sample subtracted, so there is no
    /// dead zone and no catch-up jump. The old gates — 24pt
    /// / 2.0x to commit, then 1.4x / 12pt to track, snapping
    /// shut between them — are deleted. A held press never
    /// moves the pan, so hold-and-drag reorder (Patch 553,
    /// long-press sequenced into a vertical drag) arbitrates
    /// exactly as before: hold still, lift, drag vertical
    /// and this pan yields; swipe horizontal and it locks.
    /// Release decides by position AND velocity (below) and
    /// settles on the one spring carrying the finger's
    /// velocity. Flags are re-initialised in `.began`, so a
    /// cancelled gesture cannot latch.
    @objc func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let hostView else { return }
        switch pan.state {
        case .began:
            cancelInFlightAnimation()
            gestureBaseOpen = currentOpen
            gestureBaseLeadingOpen = currentLeadingOpen
            verticalLocked = false
            horizontalLocked = false
            lockOffsetX = 0
            isDragging = true
            armedSide = 0
            tickFeedback.prepare()
            isInteracting = true
            applySettledOffset()
        case .changed:
            let translation = pan.translation(in: hostView)
            if verticalLocked {
                return
            }
            if !horizontalLocked {
                if abs(translation.y) >= 6, abs(translation.y) >= abs(translation.x) {
                    verticalLocked = true
                    isDragging = false
                    isInteracting = false
                    // Patch 266: with simultaneous recognition
                    // the scroll pan is still alive and
                    // already driving the content; cancelling
                    // the row pan here no longer strands the
                    // touch. Patch 559: the list is scrolling,
                    // so an open row closes (Mail) instead of
                    // parking open under the scroll.
                    unfreezeScroll()
                    closeIfOpenFromOutside()
                    pan.isEnabled = false
                    pan.isEnabled = true
                    return
                }
                guard abs(translation.x) >= 6,
                      abs(translation.x) > abs(translation.y) else {
                    return
                }
                horizontalLocked = true
                lockOffsetX = translation.x > 0 ? 6 : -6
                // Patch 569 (#6): the row owns this touch —
                // any enclosing whole-page pager (Nutrition/
                // Hydration) stands down, so revealing Copy/
                // Delete never also turns the day. Posted at
                // the 6pt lock, before the pager's 12pt start.
                NotificationCenter.default.post(
                    name: .platonInnerHorizontalDragged, object: nil)
                lastInnerPostAt = Date()
                // Patch 266: the swipe owns this touch now —
                // freeze the scroll view so simultaneous
                // recognition cannot drift the content offset
                // under the reveal. Restored on gesture end.
                freezeScrollForSwipe()
                // Patch 559: opening this row closes any
                // other open row (Mail), at the lock — not
                // after it settles.
                Self.closeOtherRows(except: self)
            }
            // Patch 585: keep the enclosing tab swipe
            // stood down for the whole row swipe, not
            // just its first 0.6s (the hold-drag rule,
            // Patch 575). Throttled to 4/s.
            if lastInnerPostAt.map({
                Date().timeIntervalSince($0) > 0.25
            }) ?? true {
                lastInnerPostAt = Date()
                NotificationCenter.default.post(
                    name: .platonInnerHorizontalDragged, object: nil)
            }
            // One signed offset from the settled base, so
            // dragging an open row back across centre hands
            // over to the other side cleanly (Patch 534),
            // tracking 1:1 from the lock sample (Patch 559).
            let baseOffset = (gestureBaseLeadingOpen ? leadingActionsWidth : 0)
                - (gestureBaseOpen ? actionsWidth : 0)
            let offset = baseOffset + translation.x - lockOffsetX
            applyOffset(offset)
            // Haptic tick on crossing INTO armed (either
            // side); dragging back below the threshold
            // disarms silently and re-arms on the next cross.
            let threshold = fullSwipeThreshold()
            let side = offset >= threshold && onFullSwipeLeading != nil
                ? 1
                : (offset <= -threshold && onFullSwipeTrailing != nil ? -1 : 0)
            if side != 0, side != armedSide {
                tickFeedback.selectionChanged()
                tickFeedback.prepare()
            }
            armedSide = side
        case .ended, .cancelled, .failed:
            // Patch 266: every gesture-end path restores
            // scrolling, including a system-cancelled swipe —
            // a frozen scroll view must never outlive the
            // touch that froze it.
            unfreezeScroll()
            isDragging = false
            let translation = pan.translation(in: hostView)
            let baseOffset = (gestureBaseLeadingOpen ? leadingActionsWidth : 0)
                - (gestureBaseOpen ? actionsWidth : 0)
            let endOffset = horizontalLocked
                ? baseOffset + translation.x - lockOffsetX
                : baseOffset
            // Patch 559: release velocity, the input the old
            // settle ignored. A system-cancelled or failed
            // gesture carries no velocity — interruption
            // settles by position, never flicks.
            let velocity = pan.state == .ended && horizontalLocked
                ? pan.velocity(in: hostView).x
                : 0
            let threshold = fullSwipeThreshold()
            // Patch 534, preserved: released past the arm
            // point — fire the full-swipe action instead of
            // settling open. Position only: a fast flick that
            // never reached the arm point opens the row, it
            // does not fire. The row reports closed and
            // settles shut on the spring, carrying the
            // finger's velocity; the action itself hops one
            // runloop turn so it never runs inside the
            // gesture callback (a delete removing this row
            // included).
            if pan.state == .ended, horizontalLocked, endOffset >= threshold, let fire = onFullSwipeLeading {
                reportOpen(false)
                reportLeadingOpen(false)
                animateSettled(trailing: false, leading: false, velocity: velocity)
                DispatchQueue.main.async { fire() }
                break
            }
            if pan.state == .ended, horizontalLocked, endOffset <= -threshold, let fire = onFullSwipeTrailing {
                reportOpen(false)
                reportLeadingOpen(false)
                animateSettled(trailing: false, leading: false, velocity: velocity)
                DispatchQueue.main.async { fire() }
                break
            }
            // Patch 559: the one settle rule, every tab. A
            // flick (450pt/s or faster) steps to the next
            // detent in the flick's direction — flick left
            // from closed opens Delete, flick right from
            // Delete open shuts it (never flips straight to
            // the other side unless the finger already
            // dragged past that side's halfway). Below flick
            // speed, position decides with velocity projected
            // 0.1s ahead, so a short drag thrown gently still
            // opens and a drag past halfway pulled back
            // toward centre still shuts. A side with no
            // actions can never settle open.
            let target: Bool
            let leadingTarget: Bool
            if !horizontalLocked {
                // Never proved horizontal: park exactly as
                // settled, open state unchanged.
                target = currentOpen
                leadingTarget = currentLeadingOpen
            } else if velocity <= -450 {
                leadingTarget = false
                target = actionsWidth > 0
                    && !(gestureBaseLeadingOpen && endOffset > -actionsWidth / 2)
                    && !(leadingActionsWidth > 0 && endOffset > leadingActionsWidth / 2
                         && !gestureBaseOpen)
            } else if velocity >= 450 {
                target = false
                leadingTarget = leadingActionsWidth > 0
                    && !(gestureBaseOpen && endOffset < leadingActionsWidth / 2)
                    && !(actionsWidth > 0 && endOffset < -actionsWidth / 2
                         && !gestureBaseLeadingOpen)
            } else {
                var projected = endOffset + velocity * 0.1
                // Projection alone never flips an open row to
                // the opposite side; only the finger crossing
                // centre does.
                if gestureBaseOpen, endOffset < 0 {
                    projected = min(projected, 0)
                }
                if gestureBaseLeadingOpen, endOffset > 0 {
                    projected = max(projected, 0)
                }
                if leadingActionsWidth > 0, projected > leadingActionsWidth / 2 {
                    target = false
                    leadingTarget = true
                } else if actionsWidth > 0, projected < -actionsWidth / 2 {
                    target = true
                    leadingTarget = false
                } else {
                    target = false
                    leadingTarget = false
                }
            }
            // Report at decision time, as the old `onEnded`
            // did, so taps during the settle animation read
            // the settled state.
            if target || leadingTarget {
                Self.closeOtherRows(except: self)
            }
            reportOpen(target)
            reportLeadingOpen(leadingTarget)
            animateSettled(
                trailing: target,
                leading: leadingTarget,
                velocity: velocity
            )
        default:
            break
        }
    }
}

/// Patch 535 (Apple idea 6, approved Dec 26, 2026): the ONE
/// proper empty state — the iOS 17 ContentUnavailableView
/// pattern in Platón tokens instead of the stock view, so
/// every empty surface reads as one app (gold rule): icon in
/// a soft `linkSoft` circle, a plain title, one plain line,
/// and an optional action pill (44pt, opaque `surfaceSecondary`
/// fill so it never ghosts over scrolling content — the
/// Patch 527 lesson). The philosopher-avatar form keeps the
/// 64pt avatar circle (brand mark, settled); every SF Symbol
/// now sits in the soft circle instead of floating bare.
/// The compact message-only form (`showsIcon: false`) is
/// unchanged for in-card notes, where a full empty state
/// would bloat the card. Dark follows the tokens. No
/// animation of its own: empty/results swaps stay the
/// instant cuts Patch 527 settled, so the empty state can
/// never cross-fade over incoming results.
/// Patch 566 (Apple-feel #16): the ONE busy button label —
/// a spinner beside the verb while work the user started
/// is running, the way Apple's buttons report it. Before
/// this, Peloton's Connect/Sync simply dimmed with no
/// sign anything was happening. The label keeps the
/// button's own type/colour from its style; VoiceOver
/// hears the busy state in the label itself.
struct PlatonBusyLabel: View {
    var title: String
    var busyTitle: String
    var isBusy: Bool

    var body: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            if isBusy {
                SwiftUI.ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }
            Text(isBusy ? busyTitle : title)
        }
        .accessibilityLabel(isBusy ? busyTitle : title)
    }
}

struct PlatonEmptyState: View {
    let message: String
    var systemImage: String = "tray"
    /// Compact variant (Dashboard fresh-profile note, Patch 75):
    /// smaller text/icon/padding so the Dashboard fits one screen.
    /// Default false preserves the geometry at every other call site.
    var compact: Bool = false
    /// Patch 100 (beauty #11): title for the
    /// `init(icon:title:message:)` form. Empty by default, so the
    /// long-standing `init(message:systemImage:compact:)` call
    /// sites render exactly as before — no title line appears
    /// unless a caller supplies one.
    var title: String = ""
    /// Patch 206 (F223): message-only form for in-card use —
    /// `showsIcon: false` (with `compact: true`) is the
    /// migration target for the text-only empty states
    /// (Progress/Nutrition clones): no icon, no title, just
    /// the centred message. Default true preserves every
    /// existing call site.
    var showsIcon: Bool = true
    /// Patch 535: optional action pill under the message
    /// (e.g. "Clear search"). Both must be supplied for the
    /// pill to render; nil (the default) preserves every
    /// existing call site exactly. The action must stay on
    /// the same surface (clear the query, show all results)
    /// — never an invented destination.
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: compact ? 6 : PlatonLayout.gapRow) {
            if showsIcon {
                emptyStateIcon
            }
            if !title.isEmpty {
                Text(title)
                    .platonFont(compact ? PlatonType.body : PlatonType.title3, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                    .multilineTextAlignment(.center)
            }
            Text(message)
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button {
                    action()
                } label: {
                    Text(actionTitle)
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.accent)
                        .padding(.horizontal, PlatonLayout.pillPadH)
                        .frame(minHeight: PlatonLayout.hitTarget)
                        .background(PlatonColor.surfaceSecondary)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(PlatonColor.glassLine, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .padding(.top, PlatonLayout.gapRow)
            }
        }
        .frame(maxWidth: .infinity)
        // Patch 535: the proper (icon) form carries the
        // margin-12 inset itself, so it never touches a sheet
        // edge; the compact message-only in-card form keeps
        // its exact pre-535 geometry (its card already pads).
        .padding(.horizontal, showsIcon ? PlatonLayout.margin : 0)
        .padding(.vertical, compact ? PlatonLayout.gap : PlatonLayout.margin)
    }

    /// The icon for the empty state. The verified philosopher
    /// avatar asset (`"philosopher"`, in the asset catalog and
    /// already loaded by the launch screen and the Dashboard
    /// philosopher button) renders as a 64pt circle when the
    /// caller passes that asset name; every other name renders
    /// as an SF Symbol in the Patch 535 soft circle. No asset
    /// name is invented here, and no image file is added. If
    /// the avatar asset ever fails to load at runtime, the
    /// avatar form degrades to the `person.crop.circle`
    /// SF Symbol in the same soft circle rather than
    /// rendering nothing.
    private var emptyStateIcon: some View {
        Group {
            if systemImage == "philosopher", let uiImage = UIImage(named: "philosopher") {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(PlatonColor.linkSoft)
                        .frame(
                            width: compact ? PlatonLayout.hitTarget : PlatonLayout.emptyStateIconCircle,
                            height: compact ? PlatonLayout.hitTarget : PlatonLayout.emptyStateIconCircle
                        )
                    Image(systemName: systemImage == "philosopher" ? "person.crop.circle" : systemImage)
                        .platonFont(compact ? PlatonLayout.glyphIconButton : PlatonLayout.tileLargeGlyph, weight: .semibold, maxScale: 1.3)
                        .foregroundStyle(PlatonColor.accent)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// Patch 100 (beauty #11): the avatar empty-state form. This init
// lives in an extension DELIBERATELY — a custom init inside the
// struct body would suppress the synthesized memberwise init
// that the existing `PlatonEmptyState(message:systemImage:)`
// call sites use. As an extension init, both forms coexist:
// existing call sites are untouched, and new empty states are
// built as `PlatonEmptyState(icon:title:message:)`. `icon` is an
// SF Symbol name, or `"philosopher"` for the verified avatar
// asset (see `emptyStateIcon`). Patch 535 adds the optional
// action pill (`actionTitle:`/`action:`, both defaulted nil);
// callers that need no action pass neither, exactly as before.
extension PlatonEmptyState {
    init(icon: String, title: String, message: String, compact: Bool = false, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.message = message
        self.systemImage = icon
        self.title = title
        self.compact = compact
        self.showsIcon = true
        self.actionTitle = actionTitle
        self.action = action
    }
}

// MARK: - Completion check (Patch 100 Delta 3, beauty #3)

/// The reference checklist check (v.126 check SVG, 12×12
/// viewBox: M2 6.5 L4.8 9 L10 3), shared so the draw-on
/// moment renders identically everywhere. Previously a
/// private duplicate lived in DashboardView.swift; the one
/// definition is here now.
struct PlatonCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 12
        var path = Path()
        path.move(to: CGPoint(x: 2 * s, y: 6.5 * s))
        path.addLine(to: CGPoint(x: 4.8 * s, y: 9 * s))
        path.addLine(to: CGPoint(x: 10 * s, y: 3 * s))
        return path
    }
}

/// A completion moment (beauty #3): the volt circle with the
/// check drawing itself on, reusing the launch screen's
/// `trim` technique (`LaurelWreathView` in PlatonApp.swift)
/// at small size, on the shared spring, with a light success
/// haptic. Subtle by design — no confetti, no scale bounce.
///
/// Firing rule: the draw + haptic fire only when the view
/// goes from incomplete to complete while mounted, or on
/// appear when `animateOnAppear` is set (the wrap-up page,
/// which mounts at the completion moment). A view that
/// mounts already complete renders complete silently — no
/// haptic for work done in an earlier session. Reduced
/// motion renders the completed state with no draw
/// animation. Defaults reproduce the Dashboard checklist
/// box exactly (29pt circle, 13pt check, 2.4pt stroke).
struct PlatonCompletionCheck: View {
    var isComplete: Bool
    /// Patch 481 (mockup 5C): complete but over range —
    /// the check still shows, filled amber not volt.
    var isOverRange: Bool = false
    var animateOnAppear: Bool = false
    var diameter: CGFloat = 29
    var checkSize: CGFloat = 13
    var lineWidth: CGFloat = 2.4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawProgress: Double = 0
    @State private var mounted: Bool = false
    @State private var hapticPulse: Int = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(isComplete ? (isOverRange ? PlatonColor.amber : PlatonColor.volt) : Color.clear)
            Circle()
                .stroke(isComplete ? (isOverRange ? PlatonColor.amber : PlatonColor.volt) : PlatonColor.surface3, lineWidth: 2)
            PlatonCheckmarkShape()
                .trim(from: 0, to: drawProgress)
                .stroke(PlatonColor.voltInk, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                .frame(width: checkSize, height: checkSize)
        }
        .frame(width: diameter, height: diameter)
        .sensoryFeedback(.success, trigger: hapticPulse)
        .onAppear {
            guard !mounted else { return }
            mounted = true
            guard isComplete else { return }
            if animateOnAppear, !reduceMotion {
                withAnimation(PlatonMotion.spring) { drawProgress = 1 }
                hapticPulse += 1
            } else {
                drawProgress = 1
            }
        }
        .onChange(of: isComplete) { _, newValue in
            if newValue {
                if reduceMotion {
                    drawProgress = 1
                } else {
                    drawProgress = 0
                    withAnimation(PlatonMotion.spring) { drawProgress = 1 }
                }
                hapticPulse += 1
            } else {
                drawProgress = 0
            }
        }
    }
}

// MARK: - Shared field variants, switches, segment control, dialogs (Patch 59)
//
// New shared components from the reference §3 values. NONE of them
// is wired to a call site by this patch — Phase 2 workers wire
// call sites. Nothing here changes existing call sites' behavior.

/// `.textin`-style field (reference §3.4, D-38): surface fill, no
/// border, `radiusS`, 16pt/600 text, padding 13 vertical / 14
/// horizontal, muted placeholder. Single-line input. Patch
/// 206 (F227): `platonField()` now carries this same geometry
/// for its legacy call sites; new fields use this component
/// (names/text), `PlatonPInput` (numbers), or
/// `PlatonSearchField` (search). The `.rcp-name` variant (same +
/// glass-line border, padding 15/16) was NOT built: no §7 item
/// orders it; compose it from this component + a border if a
/// call site needs it.
struct PlatonTextInput: View {
    var placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default
    /// Patch 557: the return key's label. Lookup/sign-in
    /// callers pass `.go` / `.continue`. Patch 571 (#17):
    /// nil (the default) means Done, or Next inside a
    /// `platonReturnAdvances()` form. Declared before
    /// `fitsContent` so existing call sites (which never
    /// pass either) are unchanged.
    var submitLabel: SubmitLabel? = nil
    /// Patch 325 (user, Dec 19, 2026): box width follows the
    /// typed text — a long name gets a wider box, a short
    /// name a narrower one — with the text centred. Empty
    /// sizes to the placeholder. Capped so a very long name
    /// cannot push the row label off the card; the field
    /// itself scrolls internally past the cap.
    /// Patch 325.1: width is measured from the text itself
    /// and set explicitly. The 325 hidden-sizing-text ZStack
    /// never shrank the box on device: a TextField expands
    /// to fill the width it is offered, so the stack (and
    /// its min/max frame) stretched to the 230pt cap beside
    /// the row's Spacer regardless of the hidden text.
    var fitsContent: Bool = false
    /// Patch 572: the VoiceOver name. Nil reads the
    /// placeholder, which names most text fields already
    /// ("Saved meal name"); pass this where the placeholder
    /// is an example instead of a name.
    var accessibilityName: String? = nil
    /// Patch 725 (mockup D, Michael Jan 1, 2027): Apple-list
    /// plain row — no box, value right-aligned. Default
    /// false; every existing call site unchanged.
    var plain: Bool = false

    /// Patch 571 (#17): Next inside a multi-field form,
    /// Done everywhere else, explicit label always wins.
    @Environment(\.platonReturnAdvances) private var returnAdvances

    private var field: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
            .accessibilityLabel(accessibilityName ?? placeholder)
            .platonFont(PlatonType.body, weight: .semibold)
            .foregroundStyle(PlatonColor.text)
            .keyboardType(keyboardType)
            // Patch 679: a non-text keyboard (height,
            // measurements, barcode, email) never gets
            // autocorrect/smart punctuation — iOS turning
            // 6'1" into smart quotes must not change what
            // the field means. Name fields (.default)
            // keep the system behaviour.
            .autocorrectionDisabled(keyboardType != .default)
            .submitLabel(submitLabel ?? (returnAdvances ? .next : .done))
    }

    /// Patch 325.1: exact fitted width — measured text at
    /// the field's own font plus the horizontal padding on
    /// both sides, floored at 84 and capped at 230.
    private var fittedWidth: CGFloat {
        let shown = text.isEmpty ? placeholder : text
        // Patch 619: locked type — measure at the locked size.
        let font = UIFont.systemFont(ofSize: PlatonType.body, weight: .semibold)
        let textWidth = (shown as NSString).size(withAttributes: [.font: font]).width
        return min(max(ceil(textWidth) + PlatonLayout.pillPadH * 2, 84), 230)
    }

    var body: some View {
        if plain {
            field
                .multilineTextAlignment(.trailing)
                .frame(minHeight: PlatonLayout.hitTarget)
        } else if fitsContent {
            field
                .multilineTextAlignment(.center)
                .padding(.vertical, PlatonLayout.space11)
                .padding(.horizontal, PlatonLayout.pillPadH)
                .frame(width: fittedWidth)
                .frame(minHeight: PlatonLayout.hitTarget)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                .animation(PlatonMotion.spring, value: text) // Patch 565: shared spring, Reduce Motion cuts
        } else {
            field
                .padding(.vertical, PlatonLayout.space11)
                .padding(.horizontal, PlatonLayout.pillPadH)
                .frame(minHeight: PlatonLayout.hitTarget)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        }
    }
}

/// `.pinput`-style field (reference §3.4, D-38): surface-2 fill,
/// radius 10, link-colored 16pt/700 centered input, padding
/// 10/4, 84pt total width, tabular numbers. Pair it with
/// `PlatonUnitPill` (`.punit`) for the unit label beside it.
/// The 84pt width is the TOTAL width including padding; pass
/// `width` for the full-width (`.grow`) form.
///
/// Patch 93.2: 1pt `line`-color border, for the same reason as
/// `PlatonUnitPill` — the fill alone vanishes on a white
/// Light-theme sheet, so the amount read as bare blue text
/// with no box. Overlay stroke: no size change, no behaviour
/// change (focus, keyboard, and editing are untouched).
struct PlatonPInput: View {
    var placeholder: String = ""
    @Binding var text: String
    var width: CGFloat = 84
    var keyboardType: UIKeyboardType = .decimalPad
    /// Patch 325: see PlatonOptionRow.labelWeight.
    var fontWeight: Font.Weight = .semibold
    /// Patch 571 (#17): explicit Return label; nil means
    /// Done, or Next inside a `platonReturnAdvances()`
    /// form (only the numbers-and-punctuation form has a
    /// Return key to label). Last and defaulted, so every
    /// existing call site is unchanged.
    var submitLabel: SubmitLabel? = nil
    /// Patch 572: the VoiceOver name ("Portion amount").
    /// A filled number field announced just "100" before
    /// this; the placeholder is usually an example number,
    /// so callers name the field. Last + defaulted: every
    /// existing call site is unchanged until it passes one.
    var accessibilityName: String? = nil
    /// Patch 725 (mockup D): Apple-list plain row — no box
    /// or border, value right-aligned, unit as plain text
    /// by the caller. Default false; existing sites unchanged.
    var plain: Bool = false

    @Environment(\.platonReturnAdvances) private var returnAdvances

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(PlatonColor.muted))
            .accessibilityLabel(accessibilityName ?? placeholder)
            .platonFont(PlatonType.body, weight: fontWeight)
            .monospacedDigit()
            .foregroundStyle(PlatonColor.accent)
            .multilineTextAlignment(plain ? .trailing : .center)
            .keyboardType(keyboardType)
            // Patch 679: numeric field — no autocorrect
            // or smart punctuation (see PlatonTextInput).
            .autocorrectionDisabled(true)
            // Patch 557: pads have no return key; the
            // numbers-and-punctuation form does. Patch 571
            // (#17): it says Next inside a multi-field
            // form and advances, Done everywhere else.
            .submitLabel(submitLabel ?? (returnAdvances ? .next : .done))
            .padding(.vertical, PlatonLayout.space10)
            .padding(.horizontal, PlatonLayout.space4)
            // Patch 206 (F227): 44pt floor, matching
            // `PlatonUnitPill`, so field + unit pill align in
            // a row (previously ~39 vs ~41).
            .frame(width: width)
            .frame(minHeight: 44)
            .background(plain ? Color.clear : PlatonColor.surfaceSecondary)
            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous)
                    .stroke(plain ? Color.clear : PlatonColor.line, lineWidth: 1)
            )
    }
}

/// THE switch (Patch 563, Apple-feel #8): Apple's own
/// switch — native drag-to-flip, knob physics, and haptic
/// — tinted with Platón's volt token for the on-state, the
/// same on-colour the custom 46x28 capsule used. The
/// custom tap-only style is deleted; every Toggle in the
/// app still goes through `.platonMesoSwitch()`, so there
/// is one switch look. The native switch is a touch larger
/// than the old capsule (51x31 vs 46x28) and its off track
/// is the system grey instead of surface-3 — the Apple
/// look, kept deliberately.
extension View {
    /// Apply the one switch look: native switch, volt tint.
    func platonMesoSwitch() -> some View {
        toggleStyle(.switch)
            .tint(PlatonColor.volt)
    }
}

/// Patch 206 (F168): segment sizes — `regular` is the
/// long-standing control; `compact` is the same control
/// with tighter horizontal padding and a shorter pill for
/// dense rows (no caller uses it today). Patch 563
/// (Apple-feel #8): both sizes answer on the full 44pt
/// `hitTarget` height while the pill keeps its settled
/// 36/32pt visual height, so the regular track stays
/// exactly 44pt tall as before. Active ink is `accent` on
/// `linkSoft2` in both; inactive is `muted`; the track and
/// segments are Capsules.
enum PlatonSegmentSize {
    case regular
    case compact
}

/// `.seg` pill-group control (reference §3.3, D-44): surface-2
/// Capsule container, 4pt padding, 2pt gap; segments sub
/// semibold, active `linkSoft2` fill + `accent` text,
/// inactive muted text. Patch 206 (F168): optional per-option
/// icon (`icon:` returns an SF Symbol name, rendered before
/// the label at the segment's type size) and a `size:`
/// parameter — the Progress/Exercise segment clones migrate
/// onto this one control. Options size to content
/// (inline-flex) by default; Patch 303.1: `fillsWidth`
/// stretches the track to the proposed width with equal
/// segments (the weight full view's range pill spans the
/// chart instead of cramming to the left).
struct PlatonSegmentControl<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var icon: ((Value) -> String?)? = nil
    var size: PlatonSegmentSize = .regular
    var fillsWidth: Bool = false

    init(
        options: [Value],
        selection: Binding<Value>,
        icon: ((Value) -> String?)? = nil,
        size: PlatonSegmentSize = .regular,
        fillsWidth: Bool = false,
        title: @escaping (Value) -> String
    ) {
        self.options = options
        self._selection = selection
        self.icon = icon
        self.size = size
        self.fillsWidth = fillsWidth
        self.title = title
    }

    /// String options use the string itself as the label.
    init(
        options: [String],
        selection: Binding<String>,
        icon: ((String) -> String?)? = nil,
        size: PlatonSegmentSize = .regular,
        fillsWidth: Bool = false
    ) where Value == String {
        self.options = options
        self._selection = selection
        self.icon = icon
        self.size = size
        self.fillsWidth = fillsWidth
        self.title = { $0 }
    }

    private var padV: CGFloat { size == .regular ? 8 : 6 }
    // Patch 375: regular segments take pillPadH (14), not
    // cardPadH (15) — content-sized segments widen less,
    // protecting the Patch 211 squeeze beside other pills.
    private var padH: CGFloat { size == .regular ? PlatonLayout.pillPadH : PlatonLayout.gap }
    /// Patch 563: the pill's settled visual height. The
    /// tappable segment is `hitTarget` (44) tall; the pill
    /// is inset inside it, so the look at rest is unchanged.
    private var segmentMinHeight: CGFloat { size == .regular ? 36 : 32 }
    @Namespace private var segmentNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Patch 563: each segment's frame in the control's own
    /// coordinate space, so a finger sliding across the
    /// track selects the segment under it — Apple's
    /// segmented-control drag. Content-sized segments are
    /// unequal, so the frames are measured, not divided.
    @State private var segmentFrames: [Value: CGRect] = [:]
    /// Patch 563: a mostly-vertical drag starting on the
    /// track is a scroll, not a slide — once it reads
    /// vertical it never selects for the rest of that drag.
    @State private var dragIsScroll = false

    var body: some View {
        HStack(spacing: PlatonLayout.space2) {
            ForEach(options, id: \.self) { option in
                let isActive = selection == option
                Button {
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) { selection = option }
                } label: {
                    HStack(spacing: PlatonLayout.space6) {
                        if let iconName = icon?(option) {
                            Image(systemName: iconName)
                        }
                        Text(title(option))
                            // Patch 211 (user video, Dec 13, 2026):
                            // a segment label never wraps — squeezed
                            // beside the Full Breakdown pill,
                            // "Consumed" broke onto two lines
                            // ("Consume / d"). One line always,
                            // shrinking slightly under pressure,
                            // mirroring the pill beside it.
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .padding(.vertical, padV)
                    .padding(.horizontal, padH)
                    // Patch 303.1: equal segments when the
                    // track fills the width; nil keeps the
                    // content-sized segment everywhere else.
                    // Patch 563: the segment answers on the
                    // full 44pt hit height; the pill below
                    // keeps its 36/32pt visual height.
                    .frame(
                        maxWidth: fillsWidth ? .infinity : nil,
                        minHeight: PlatonLayout.hitTarget
                    )
                    .background {
                        if isActive {
                            Capsule().fill(PlatonColor.linkSoft2)
                                .padding(.vertical, (PlatonLayout.hitTarget - segmentMinHeight) / 2)
                                .matchedGeometryEffect(id: "segmentPill", in: segmentNamespace)
                        }
                    }
                    .foregroundStyle(isActive ? PlatonColor.accent : PlatonColor.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlatonPressOpacityStyle())
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .accessibilityAddTraits(isActive ? .isSelected : [])
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: PlatonSegmentFrameKey<Value>.self,
                            value: [option: proxy.frame(in: .named("PlatonSegment"))]
                        )
                    }
                }
            }
        }
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        // Patch 563: horizontal inset only — the segments
        // themselves carry the 44pt height now, so the
        // regular track's total height is unchanged (44).
        .padding(.horizontal, PlatonLayout.space4)
        .background(PlatonColor.surfaceSecondary)
        .clipShape(Capsule())
        .coordinateSpace(name: "PlatonSegment")
        .onPreferenceChange(PlatonSegmentFrameKey<Value>.self) { frames in
            segmentFrames = frames
        }
        // Patch 563: press and slide across the segments,
        // like Apple's segmented control — the pill follows
        // the finger segment by segment. Simultaneous with
        // the buttons, so a plain tap still selects on
        // touch-up exactly as before; a slide ending on
        // another segment never fires the first button
        // (touch-up lands outside it).
        .simultaneousGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("PlatonSegment"))
                .onChanged { value in
                    if dragIsScroll { return }
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if dy > dx, dy > 8 {
                        dragIsScroll = true
                        return
                    }
                    guard dx > dy else { return }
                    // Patch 569 (#6): tell any enclosing
                    // paging unit this touch is a segment
                    // slide, not a page turn.
                    NotificationCenter.default.post(
                        name: .platonInnerHorizontalDragged, object: nil)
                    guard let option = segmentOption(atX: value.location.x),
                          option != selection else { return }
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                        selection = option
                    }
                }
                .onEnded { _ in dragIsScroll = false }
        )
        // Patch 100 Delta 3 (beauty #9): light selection tap
        // when the active segment changes.
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Patch 563: the segment under a track x-position,
    /// clamped to the nearest segment past either end, so
    /// sliding off the track's edge keeps the end segment
    /// selected instead of dropping the drag.
    private func segmentOption(atX x: CGFloat) -> Value? {
        let measured = options.compactMap { option in
            segmentFrames[option].map { (option: option, frame: $0) }
        }
        guard !measured.isEmpty else { return nil }
        if let hit = measured.first(where: { $0.frame.minX <= x && x <= $0.frame.maxX }) {
            return hit.option
        }
        return measured.min(by: {
            abs($0.frame.midX - x) < abs($1.frame.midX - x)
        })?.option
    }
}

/// Patch 563: segment frames for `PlatonSegmentControl`'s
/// drag-slide, keyed by option value.
private struct PlatonSegmentFrameKey<Value: Hashable>: PreferenceKey {
    static var defaultValue: [Value: CGRect] { [:] }
    static func reduce(value: inout [Value: CGRect], nextValue: () -> [Value: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 569 (Apple handling #18): the check-in option
/// rows (soreness 1–5, sleep, effort) and the mesocycle %
/// rows slide and tick like the segment control now does
/// (Patch 563) — press and slide across the row and the
/// selected fill travels cell to cell under the finger,
/// one selection tick per cell crossed, the way Apple's
/// segmented control answers. Before this each cell was a
/// plain button whose fill cut from cell to cell in
/// silence. The look at rest is each caller's settled
/// look, unchanged: the caller passes its selected text
/// colour, fill, weight, and cell floor (check-in cells
/// are taller than mesocycle % cells), and the travelling
/// fill is that same fill + glass-line border, matched-
/// geometry moved between cells. Tap behaviour is
/// preserved exactly: a plain tap selects; where
/// `allowsDeselect` is true (the daily check-in) a plain
/// tap on the selected cell deselects, while a slide that
/// leaves and returns to the starting cell never
/// deselects — sliding is selecting, not toggling.
/// Re-tapping the selected cell where deselect is not
/// allowed (mesocycle %) never re-runs `onSelect` (the
/// Patch 295 rule). A mostly-vertical drag is a scroll
/// and never selects. Reduce Motion cuts the fill travel
/// (the shared spring is nil), ticks unchanged.
struct PlatonSlideSelectRow: View {
    var labels: [String]
    var selectedIndex: Int?
    var allowsDeselect: Bool = false
    var selectedTextColor: Color
    var selectedFill: Color
    var textWeight: Font.Weight
    /// Cell floor before the shared vertical padding:
    /// 44 for check-in cells (63pt tall with padding),
    /// 25 for mesocycle % cells (44pt tall with padding) —
    /// each caller's settled height, stated once here.
    var cellMinHeight: CGFloat
    var onSelect: (Int) -> Void

    @Namespace private var fillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cellFrames: [Int: CGRect] = [:]
    /// Patch 569: a mostly-vertical drag is a scroll, not
    /// a slide — once it reads vertical it never selects
    /// for the rest of that drag (the segment rule).
    @State private var dragIsScroll = false
    /// Patch 569: the slide selected a different cell at
    /// some point in this touch, so the button tap that
    /// may still fire on release (finger back over the
    /// starting cell) must not deselect or re-select.
    @State private var slideChangedSelection = false

    var body: some View {
        HStack(spacing: PlatonLayout.gapRow) {
            ForEach(labels.indices, id: \.self) { index in
                cell(index)
            }
        }
        .coordinateSpace(name: "PlatonSlideSelect")
        .onPreferenceChange(PlatonSlideSelectFrameKey.self) { frames in
            cellFrames = frames
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named("PlatonSlideSelect"))
                .onChanged { value in
                    if dragIsScroll { return }
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if dy > dx, dy > 8 {
                        dragIsScroll = true
                        return
                    }
                    guard dx > dy else { return }
                    // Patch 575: a slide-select owns this
                    // touch — an enclosing tab swipe stands
                    // down (the segment rule, Patch 569).
                    NotificationCenter.default.post(
                        name: .platonInnerHorizontalDragged, object: nil)
                    guard let index = cellIndex(atX: value.location.x),
                          index != selectedIndex else { return }
                    slideChangedSelection = true
                    withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                        onSelect(index)
                    }
                }
                .onEnded { _ in
                    dragIsScroll = false
                    // The release tap, if any, fires in the
                    // same touch cycle; clear on the next
                    // runloop so it still sees the flag.
                    DispatchQueue.main.async {
                        slideChangedSelection = false
                    }
                }
        )
        // Patch 569 (#18): one tick per selection change —
        // tap, slide crossing, and deselect alike; never
        // on appear, never twice for one change.
        .sensoryFeedback(.selection, trigger: selectedIndex)
    }

    private func cell(_ index: Int) -> some View {
        let isSelected = selectedIndex == index
        return Button {
            if slideChangedSelection { return }
            if isSelected, !allowsDeselect { return }
            withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
                onSelect(index)
            }
        } label: {
            Text(labels[index])
                .platonFont(PlatonType.body, weight: textWeight)
                .foregroundStyle(isSelected ? selectedTextColor : PlatonColor.muted)
                .frame(maxWidth: .infinity, minHeight: cellMinHeight)
                .padding(.vertical, PlatonLayout.cardPadV)
                .padding(.horizontal, PlatonLayout.margin)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                            .fill(selectedFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                                    .stroke(PlatonColor.glassLine, lineWidth: 1)
                            )
                            .matchedGeometryEffect(id: "slideSelectFill", in: fillNamespace)
                    } else {
                        RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                            .fill(PlatonColor.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: PlatonLayout.radiusMD, style: .continuous)
                                    .stroke(PlatonColor.line, lineWidth: 1)
                            )
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PlatonPressOpacityStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: PlatonSlideSelectFrameKey.self,
                    value: [index: proxy.frame(in: .named("PlatonSlideSelect"))]
                )
            }
        }
    }

    /// Patch 569: the cell under a row x-position, clamped
    /// to the nearest cell past either end, so sliding off
    /// the row's edge keeps the end cell selected (the
    /// segment rule).
    private func cellIndex(atX x: CGFloat) -> Int? {
        let measured = labels.indices.compactMap { index in
            cellFrames[index].map { (index: index, frame: $0) }
        }
        guard !measured.isEmpty else { return nil }
        if let hit = measured.first(where: { $0.frame.minX <= x && x <= $0.frame.maxX }) {
            return hit.index
        }
        return measured.min(by: {
            abs($0.frame.midX - x) < abs($1.frame.midX - x)
        })?.index
    }
}

/// Patch 569: cell frames for `PlatonSlideSelectRow`'s
/// drag-slide, keyed by cell index.
private struct PlatonSlideSelectFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] { [:] }
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Patch 568 (Apple handling #5): native dialogs. Every
/// confirm/info that used to be a custom centered pop is now
/// Apple's own alert: truly modal (the tab bar is neither
/// painted above it nor tappable), no scrim tap can silently
/// cancel a destructive confirm, VoiceOver focus moves into
/// it, and the buttons animate with the dialog. Destructive
/// confirms are red (`role: .destructive`, the Patch 558
/// red-or-Undo rule); the cancel side keeps its exact label
/// ("Cancel" / "Keep editing") with `role: .cancel`.
/// `clear` runs AFTER the chosen action, so an action that
/// reads the staged value (a pending index/plan) still sees
/// it, and the presentation state always ends cleared — a
/// native alert dismisses on tap even when the action's save
/// fails, so no site can be left staged-but-invisible.
/// Attach to an always-present host (a clear 0pt view in the
/// old overlay slot); one alert per host.

/// Patch 651: fit-content picker sheet body. The old
/// `.medium` detent left half the effort sheet empty
/// (Michael Dec 29, 2026). Content height is measured
/// (preference), the detent is top bar (64) + measured
/// content + bottom safe area, capped so tall content
/// still scrolls and can pull to large. Every
/// `platonPickerSheet` caller gets it: effort, set type,
/// rest timer, copy-to-meal, import summary, TDEE.
private struct PlatonPickerSheetBody<Content: View>: View {
    let title: String
    let subtitle: String?
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 320

    private var detentHeight: CGFloat {
        min(max(64 + contentHeight + 34, 220), 560)
    }

    var body: some View {
        PlatonSheetScaffold(title: title, onDismiss: onClose) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let subtitle {
                        Text(subtitle)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                            .padding(.bottom, PlatonLayout.gap)
                    }
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.top, PlatonLayout.space8)
                .padding(.bottom, PlatonLayout.space15)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: PlatonPickerSheetHeightKey.self,
                            value: proxy.size.height)
                    }
                }
            }
        }
        .onPreferenceChange(PlatonPickerSheetHeightKey.self) { height in
            if height > 0, abs(height - contentHeight) > 1 {
                contentHeight = height
            }
        }
        .presentationDetents([.height(detentHeight), .large])
        .presentationDragIndicator(.visible)
    }
}

private struct PlatonPickerSheetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    func platonNativeConfirm(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        confirmLabel: String,
        destructive: Bool,
        cancelLabel: String = "Cancel",
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void = {},
        clear: @escaping () -> Void
    ) -> some View {
        // Patch 728 (visual decisions 2-3, ex-663/678):
        // scoped accent tint on the dialog host, so
        // Cancel/Keep editing (and a non-destructive
        // confirm) read accent blue, Apple's alert read,
        // instead of the global volt tint (MainTabView,
        // untouched — it still owns switches/cursors/the
        // rest of the app). Destructive confirms keep red
        // via `role: .destructive`, which outranks tint.
        tint(PlatonColor.accent)
        .alert(title, isPresented: isPresented) {
            Button(confirmLabel, role: destructive ? .destructive : nil) {
                onConfirm()
                clear()
            }
            Button(cancelLabel, role: .cancel) {
                onCancel()
                clear()
            }
        } message: {
            Text(message)
        }
    }

    /// Patch 568: one-button native info alert (the old
    /// OK/Done pops). Same modal rules as
    /// `platonNativeConfirm`; `onDismiss` runs before
    /// `clear` for sites whose OK also closes a host.
    func platonNativeInfo(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        buttonLabel: String = "OK",
        onDismiss: @escaping () -> Void = {},
        clear: @escaping () -> Void
    ) -> some View {
        // Patch 728: scoped accent tint, the confirm rule
        // above — Done/OK reads Apple's blue, not the
        // global volt. Hosts are dialog hosts, so the
        // tint reaches the alert only.
        tint(PlatonColor.accent)
        .alert(title, isPresented: isPresented) {
            Button(buttonLabel) {
                onDismiss()
                clear()
            }
        } message: {
            Text(message)
        }
    }

    /// Patch 568: a true picker/editor/rich-content dialog
    /// becomes a detent sheet — Apple's container for
    /// choosing or editing, modal over the tab bar, swipe or
    /// the scaffold back circle to close (the old X/scrim
    /// `onClose`). Opens at medium, pulls to large (the
    /// Patch 567 detent rule). Content keeps its exact rows,
    /// copy, and actions; side margin stays 12.
    func platonPickerSheet<Content: View>(
        isPresented: Binding<Bool>,
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        sheet(isPresented: isPresented) {
            PlatonPickerSheetBody(title: title, subtitle: subtitle, onClose: onClose) {
                content()
            }
        }
    }

    /// Patch 568: item-based twin of `platonPickerSheet` —
    /// the sheet keeps its target through the dismissal
    /// animation instead of flashing empty when the staged
    /// indices clear.
    func platonPickerSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        title: String,
        subtitle: String? = nil,
        onClose: @escaping () -> Void,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        sheet(item: item) { presented in
            PlatonPickerSheetBody(title: title, subtitle: subtitle, onClose: onClose) {
                content(presented)
            }
        }
    }

    /// Patch 568: alert presentation from a staged optional.
    /// The setter deliberately does nothing: the alert's own
    /// buttons run the action first and then `clear` the
    /// staged value (see `platonNativeConfirm`), so the
    /// action can still read it whichever order the system
    /// dismisses in. There is no scrim tap to cancel by.
    func platonAlertBinding<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue != nil },
            set: { _ in })
    }

    /// Patch 568: sheet presentation from a staged optional.
    /// Unlike the alert binding, the setter clears: swipe-
    /// down dismissal has no button, and clearing the staged
    /// value is exactly the old X/scrim `onClose`.
    func platonSheetBinding<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue != nil },
            set: { if !$0 { value.wrappedValue = nil } })
    }

    /// Patch 568: the always-present, never-tappable host a
    /// native alert/sheet attaches to in the old overlay
    /// slot. 0pt and hit-test-free, so it paints nothing
    /// and blocks nothing; presentation is the system's.
    func platonDialogHost() -> some View {
        frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// `.pop-start` action button (reference §3.5, D-45): full
/// width, Capsule, link-bg gradient + link-ink text, body
/// bold. Apply with `.platonPopStart()`. The 14pt top margin
/// is the caller's (content spacing), not part of this style.
///
/// Patch 206 (F166): min-height 44 and padding 10v/20h —
/// identical geometry to the page primary
/// (`PlatonButtonStyle`), so a dialog's main button and a
/// page's main button are the same pill. (Was 48 / padding
/// 13: every dialog button stood 4pt taller than every page
/// button.)
struct PlatonPopStartButtonStyle: ButtonStyle {
    /// Patch 565 (Apple-feel #10): disabled dims, no press
    /// scale — same grammar as `PlatonButtonStyle`.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .platonFont(PlatonType.body, weight: .bold)
            .padding(.horizontal, PlatonLayout.pillPadH)
            .padding(.vertical, PlatonLayout.space10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(PlatonGradient.primaryButton)
            .foregroundStyle(PlatonColor.buttonInk)
            .clipShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? PlatonOpacity.pressed : 1) : PlatonOpacity.disabled)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

extension Button {
    @MainActor func platonPopStart() -> some View { buttonStyle(PlatonPopStartButtonStyle()) }
}

/// Patch 206 (W7-34): the one dialog danger button — sub
/// semibold `danger` ink, padding 11, min-height 44,
/// `radiusM`, 1px `line` border, full width. Previously the
/// same construction copied inside dialogs ("Mark set not
/// done" and kin). Apply with `.platonDanger()`.
///
/// Patch 558 (Apple-feel #3) — the ONE destructive grammar,
/// app-wide: a Delete/Discard/Remove/Replace that destroys
/// data is ALWAYS red, never the blue primary
/// (`.platonPopStart()` / `.platonPrimary()`). In a sheet
/// it is this style; in a footer pair `.platonDangerPill()`;
/// in a menu, a native `Menu` item with
/// `role: .destructive` (Patch 563); native alerts
/// (Patch 568, every confirm) use `role: .destructive`.
/// A reversible single-record delete whose snapshot
/// restores exactly (food/drink rows, saved meal, activity,
/// weigh-in, check-in, food-entry editor) does not confirm
/// at all — it deletes and offers Undo on `PlatonUndoPill`.
/// Everything else confirms first, red: recorded
/// workout/set/exercise edits, program/accessory/custom
/// exercise, progress/DEXA entries, unsaved-change discards,
/// and deletes that stay inside a sheet (the pill hosts at
/// the tab root, under sheets, so Undo there would be
/// invisible). Unlinking ("Remove from superset") destroys
/// nothing and stays neutral.
struct PlatonDangerButtonStyle: ButtonStyle {
    /// Patch 565 (Apple-feel #10): disabled dims, no press
    /// scale — same grammar as `PlatonButtonStyle`.
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .platonFont(PlatonType.body, weight: .bold)
            .foregroundStyle(PlatonColor.danger)
            .padding(PlatonLayout.dialogButtonPad)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(
                RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous)
                    .stroke(PlatonColor.line, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusM, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? PlatonOpacity.pressed : 1) : PlatonOpacity.disabled)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.98 : 1)
            .animation(PlatonMotion.press, value: configuration.isPressed)
    }
}

extension Button {
    @MainActor func platonDanger() -> some View { buttonStyle(PlatonDangerButtonStyle()) }
}

/// A bar whose fill is value / top-of-range, plus one contrasting
/// remainder segment. No range-band shading.
struct PlatonBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var value: Double
    var topOfRange: Double
    var fillColor: Color
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let fill = barFill(value: value, topOfRange: topOfRange)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(PlatonColor.remainder)
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(0, geometry.size.width * CGFloat(fill)))
            }
        }
        .frame(height: height)
        .animation(PlatonMotion.spring(reduceMotion: reduceMotion), value: value)
    }
}

// MARK: - Date helpers shared by the views

extension Calendar {
    func startOfWeek(for date: Date, weekStart: WeekStart) -> Date {
        var calendar = self
        calendar.firstWeekday = (weekStart == .sunday) ? 1 : 2
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? startOfDay(for: date)
    }
}

extension Date {
    func isSameDay(as other: Date) -> Bool {
        Calendar.current.isDate(self, inSameDayAs: other)
    }

    var dayStart: Date { Calendar.current.startOfDay(for: self) }

    var greetingPeriod: String {
        // Reference `updateGreeting` (index.html L6083–6086): h < 12
        // morning, h < 17 afternoon, else evening — 00:00–04:59 is
        // morning (not evening) and 17:00–17:59 is evening (not
        // afternoon). Patch 78 (D-13).
        let hour = Calendar.current.component(.hour, from: self)
        switch hour {
        case 0..<12: return "morning"
        case 12..<17: return "afternoon"
        default: return "evening"
        }
    }
}

extension Double {
    var cleanNumber: String {
        // Non-finite values must never reach Int(...) (which traps
        // on infinity) or format as "nan"/"inf": show the "—"
        // placeholder callers already use for missing values. All
        // call sites interpolate the result into display text or
        // an editable field, where "—" is inert (it parses to nil
        // wherever a field is parsed back). Non-finite stored
        // values cannot arise from UI-validated input in practice;
        // this guard is defence against the trap, not a data path.
        guard isFinite else { return "—" }
        if let whole = Int(exactly: self) { return String(whole) }
        // Patch 443: -0.04 formatted to "-0.0" — signed zero
        // reads as a real negative. Normalise to "0.0".
        let text = String(format: "%.1f", self)
        return text == "-0.0" ? "0.0" : text
    }

    /// Patch 263 (Dec 16, 2026, superseding Patch 106/F22):
    /// macro displays show whole numbers rounded to NEAREST
    /// (half away from zero), never decimals and never rounded
    /// up. The old ceil inflated every fractional total by up
    /// to 1 — meal chips, entry rows, day totals — and
    /// disagreed with the Add Food stat grid, which already
    /// rounded to nearest via `cappedInt`. Standard rule now:
    /// store raw, sum raw, round once at display. Display-only:
    /// stored values and CSV keep full precision, and editable
    /// field texts keep `cleanNumber` so a save never writes
    /// the rounded value. Weights, servings, paces, and
    /// micronutrients keep `cleanNumber`. Non-finite values
    /// show "—", like `cleanNumber`; absurd magnitudes fall
    /// back to "—" rather than trapping in Int(...).
    var macroWholeNumber: String {
        guard isFinite else { return "—" }
        let rounded = self.rounded()
        guard rounded < Double(Int.max), rounded > Double(Int.min) else { return "—" }
        // Patch 737: thousands separators in the ONE shared
        // formatter. Patch 735 grouped only Nutrition's day
        // summary (a local helper), so Dashboard / Full
        // Breakdown still read "1930–2030" beside Nutrition's
        // "1,930–2,030". Grouping here fixes every surface
        // that renders through this property at once; values
        // under 1,000 render exactly as before. Display-only:
        // nothing parses this text back (editable fields keep
        // `cleanNumber` / plain field text).
        return Int(rounded).formatted()
    }
}

/// Crash-safe `Int` conversion for display (Patch 93.4): `Int()`
/// TRAPS when a Double is out of range, and amount fields are
/// uncapped plain text, so a very large typed amount (for example
/// 1e20 grams) scaled into a displayed total crashed the render.
/// In-range values are bit-identical to `Int(value.rounded())`;
/// out-of-range values clamp to `Int.max`/`Int.min` instead of
/// trapping, and non-finite values read 0. Use this everywhere a
/// user-scaled value is rendered as an integer.
func cappedInt(_ value: Double) -> Int {
    guard value.isFinite else { return 0 }
    let rounded = value.rounded()
    if let exact = Int(exactly: rounded) { return exact }
    return rounded > 0 ? Int.max : Int.min
}

// MARK: - Shared profile helper

/// Calorie / macro targets from Logic (free functions in the Logic
/// module), from the profile only. Returns nil whenever the profile
/// is incomplete, so views show honest empty states instead of
/// invented targets.
///
/// TDEE follows the delegated blended model: Mifflin-St Jeor BMR x
/// activity-level picker, raised (never lowered, Patch 374) by
/// measured activity above the picker activity — logged cardio
/// calories + steps at 0.0004 kcal/step/kg — capped at +15%
/// (plus the per-day caps in TDEE.swift). Below 7
/// measured active days in the trailing 28, measured is nil and
/// the picker value is used.
///
/// Steps feed the blend (Patch 265, P1-20): every current caller
/// passes `stepsByDay: [:]` (Dashboard / Progress / Nutrition /
/// ProgressAnalysis), so when no steps are passed this helper
/// reads the logged `StepEntry` day totals itself through the
/// profile's model context, together with the step-generating
/// cardio split (treadmill / soccer / other cardio) TDEE.swift
/// needs to avoid double-counting workout steps. Bike calories
/// are not overlap: cycling makes no steps, so bike + walking
/// add. A caller that passes its own steps keeps full control —
/// overlap is then unknown and Logic assumes the conservative
/// max(cardio, steps) per day. When no cardio is passed either
/// (Settings recommendation), the same fetch supplies cardio so
/// the recommendation matches the live tabs instead of silently
/// being picker-only. No context (tests, previews, detached
/// profile) or a failed fetch degrades to exactly the old
/// behaviour: caller data only, picker fallback below 7 days.
///
/// `weightLbs` is supplied by the caller from logged weigh-ins (see
/// `tdeeWeight`): the weight entered once at profile setup never
/// feeds this math.
enum PlatonTargets {
    /// 5-second memo for the measured-inputs fetch: target
    /// helpers are called several times per render burst
    /// (centre + macros + ranges), and each would otherwise
    /// re-fetch the same 28 days. Keyed by context identity and
    /// calendar day; a step logged a moment ago appears within
    /// 5 seconds, and the next day never serves yesterday's
    /// window. The context is held in the memo so its identity
    /// cannot be reused by a different context while cached.
    private struct MeasuredInputsMemo {
        let context: ModelContext
        let dayStart: Date
        let fetchedAt: Date
        let stepsByDay: [Date: Int]
        let cardioByDay: [Date: Double]
        let stepOverlapByDay: [Date: Double]
    }

    private static let measuredInputsLock = NSLock()
    private static var measuredInputsMemo: MeasuredInputsMemo?

    /// Patch 419 (speed list #3): signature memo for the
    /// whole TDEE chain. One Nutrition snapshot asked for
    /// centre + macros + ranges, and each re-ran tdee()
    /// (measured-inputs fetch + blend) — 3x per snapshot on
    /// the most-opened tab. The signature covers every input
    /// tdee() reads (profile fields, weight, caller cardio/
    /// steps, calendar day, context identity); expiry matches
    /// the measured-inputs memo's existing 5s staleness, so
    /// no number can be staler than it already could be.
    private struct TDEEMemo {
        let signature: Int
        let context: ModelContext?
        let fetchedAt: Date
        let tdee: Double
    }
    private static var tdeeMemo: TDEEMemo?

    /// Logged steps + cardio split for the trailing 28 days,
    /// or nil when there is no context to read from / the fetch
    /// fails. Step entries are whole-day totals: duplicates for
    /// one day take the max, never the sum.
    static func fetchedMeasuredInputs(
        profile: Profile
    ) -> (steps: [Date: Int], cardio: [Date: Double], overlap: [Date: Double])? {
        guard let context = profile.modelContext else { return nil }
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())

        measuredInputsLock.lock()
        if let memo = measuredInputsMemo,
           memo.context === context,
           memo.dayStart == todayStart,
           Date().timeIntervalSince(memo.fetchedAt) < 5 {
            measuredInputsLock.unlock()
            return (memo.stepsByDay, memo.cardioByDay, memo.stepOverlapByDay)
        }
        measuredInputsLock.unlock()

        guard let cutoff = calendar.date(byAdding: .day, value: -28, to: todayStart)
        else { return nil }
        do {
            let stepEntries = try context.fetch(FetchDescriptor<StepEntry>(
                predicate: #Predicate { $0.date >= cutoff }
            ))
            let activities = try context.fetch(FetchDescriptor<ActivityLog>(
                predicate: #Predicate { $0.date >= cutoff }
            ))
            var steps: [Date: Int] = [:]
            for entry in stepEntries where entry.steps > 0 {
                let day = calendar.startOfDay(for: entry.date)
                steps[day] = max(steps[day] ?? 0, entry.steps)
            }
            var cardio: [Date: Double] = [:]
            var overlap: [Date: Double] = [:]
            for activity in activities {
                // Same cardio-kind set as groupCardioCaloriesByDay;
                // full/accessory workouts never enter measured
                // cardio, so lifting steps count once, via steps.
                guard activity.kind == .bike || activity.kind == .treadmill
                        || activity.kind == .soccer || activity.kind == .otherCardio,
                      let calories = activity.calories,
                      calories.isFinite, calories > 0 else { continue }
                let day = calendar.startOfDay(for: activity.date)
                cardio[day, default: 0] += calories
                // Step-generating kinds: their calories already
                // include the steps they produced. Other-cardio
                // is counted here conservatively (it may be a
                // walk); bike is not.
                if activity.kind != .bike {
                    overlap[day, default: 0] += calories
                }
            }
            measuredInputsLock.lock()
            measuredInputsMemo = MeasuredInputsMemo(
                context: context,
                dayStart: todayStart,
                fetchedAt: Date(),
                stepsByDay: steps,
                cardioByDay: cardio,
                stepOverlapByDay: overlap
            )
            measuredInputsLock.unlock()
            return (steps, cardio, overlap)
        } catch {
            // Honest degradation, no crash, no invented data:
            // caller-supplied inputs and the picker fallback.
            return nil
        }
    }

    /// Patch 482/724: logged TDEE from the store — trailing
    /// 28 COMPLETE days of food logs minus 500 x the 28-day trend
    /// rate. Nil until 10+ complete-enough food days
    /// spanning 13+ days and 10+ weigh-in days exist; the
    /// formula estimate below is only the starting point
    /// until then, never a HIGH CONF. number beside logs
    /// that contradict it.
    private struct LoggedTDEEMemo {
        let context: ModelContext
        let dayStart: Date
        let fetchedAt: Date
        let logged: LoggedTDEE?
    }
    private static var loggedTDEEMemo: LoggedTDEEMemo?

    static func loggedTDEE(profile: Profile) -> LoggedTDEE? {
        guard let context = profile.modelContext else { return nil }
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        // Same 5-second staleness the measured-inputs memo
        // already allows; tiles ask on every render.
        measuredInputsLock.lock()
        if let memo = loggedTDEEMemo,
           memo.context === context,
           memo.dayStart == todayStart,
           Date().timeIntervalSince(memo.fetchedAt) < 5 {
            measuredInputsLock.unlock()
            return memo.logged
        }
        measuredInputsLock.unlock()
        guard let cutoff = calendar.date(byAdding: .day, value: -28, to: todayStart),
              let weighCutoff = calendar.date(byAdding: .day, value: -34, to: todayStart)
        else { return nil }
        do {
            let entries = try context.fetch(FetchDescriptor<FoodEntry>(
                predicate: #Predicate { $0.date >= cutoff }
            ))
            var totals: [Date: Double] = [:]
            for entry in entries where entry.calories.isFinite {
                totals[calendar.startOfDay(for: entry.date), default: 0] += entry.calories
            }
            // Patch 724: today is a partial intake day and
            // a spike-prone weigh-in; both sides end
            // yesterday so intake and rate cover the same
            // 28 complete days (daysAgo re-based 1...28 -> 0...27).
            let dailyIntake: [(daysAgo: Int, kcal: Double)] = totals.compactMap { day, kcal in
                guard day < todayStart,
                      let daysAgo = calendar.dateComponents([.day], from: day, to: todayStart).day,
                      (1...28).contains(daysAgo)
                else { return nil }
                return (daysAgo: daysAgo - 1, kcal: kcal)
            }
            let weighIns = try context.fetch(FetchDescriptor<WeighIn>(
                predicate: #Predicate { $0.date >= weighCutoff }
            ))
            let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            let rate = checkInRegressionRate(
                weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
                endingOn: yesterday
            )
            let logged = Platon.loggedTDEE(dailyIntake: dailyIntake, ratePerWeek: rate)
            measuredInputsLock.lock()
            loggedTDEEMemo = LoggedTDEEMemo(
                context: context, dayStart: todayStart,
                fetchedAt: Date(), logged: logged
            )
            measuredInputsLock.unlock()
            return logged
        } catch {
            return nil
        }
    }

    static func tdee(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        // Patch 343: inputs are validated, not just present — an
        // imported age/height/weight outside sane bounds yields
        // no recommendation instead of a confident wrong one.
        guard let sex = profile.sex,
              let age = profile.effectiveAgeYears, (1...120).contains(age),
              let height = profile.heightInches, height.isFinite, (24...96).contains(height),
              let weight = weightLbs, weight.isFinite, (50...600).contains(weight) else { return nil }
        // Patch 419: only the trailing 28-day window is ever
        // read, but callers pass all-history dicts — trim
        // first so hashing/normalizing stays bounded as
        // history grows. One spare day keeps the window
        // identical to `measuredActivityCalories`.
        let windowFloor = Calendar.current.date(
            byAdding: .day, value: -28,
            to: Calendar.current.startOfDay(for: Date())) ?? .distantPast
        let cardioCaloriesByDay = cardioCaloriesByDay.filter { $0.key >= windowFloor }
        let callerSuppliedSteps = !stepsByDay.isEmpty
        let stepsByDay = stepsByDay.filter { $0.key >= windowFloor }
        // Patch 419: serve the signature memo when every
        // input matches and it is inside the same 5s window
        // the measured-inputs memo already allows.
        var hasher = Hasher()
        hasher.combine(sex)
        hasher.combine(age)
        hasher.combine(height)
        hasher.combine(weight)
        hasher.combine(profile.activityLevel)
        hasher.combine(Calendar.current.startOfDay(for: Date()))
        for day in cardioCaloriesByDay.keys.sorted() {
            hasher.combine(day)
            hasher.combine(cardioCaloriesByDay[day])
        }
        for day in stepsByDay.keys.sorted() {
            hasher.combine(day)
            hasher.combine(stepsByDay[day])
        }
        let signature = hasher.finalize()
        measuredInputsLock.lock()
        if let memo = tdeeMemo,
           memo.signature == signature,
           memo.context === profile.modelContext,
           Date().timeIntervalSince(memo.fetchedAt) < 5 {
            measuredInputsLock.unlock()
            return memo.tdee
        }
        measuredInputsLock.unlock()

        // Patch 482: logs beat the picker. Once intake +
        // trend support it, the estimate IS the logged
        // number (eating ~1,850, trend flat = ~1,850),
        // not BMR x activity (~2,842). Target pricing,
        // goal preview and every TDEE card read this one
        // path, so they can no longer disagree.
        if let logged = loggedTDEE(profile: profile) {
            measuredInputsLock.lock()
            tdeeMemo = TDEEMemo(
                signature: signature,
                context: profile.modelContext,
                fetchedAt: Date(),
                tdee: logged.tdee
            )
            measuredInputsLock.unlock()
            return logged.tdee
        }

        let bmr = bmrMifflin(sex: sex, ageYears: age, heightInches: height, weightLbs: weight)
        let factor = activityFactor(profile.activityLevel)

        var cardio = cardioCaloriesByDay
        var steps = stepsByDay
        var overlap: [Date: Double]? = nil
        if !callerSuppliedSteps, steps.isEmpty, let fetched = fetchedMeasuredInputs(profile: profile) {
            steps = fetched.steps
            overlap = fetched.overlap
            if cardio.isEmpty {
                cardio = fetched.cardio
            }
        }
        let measured = measuredActivityCalories(
            cardioCaloriesByDay: cardio,
            stepsByDay: steps,
            weightLbs: weight,
            endDate: Date(),
            windowDays: 28,
            stepOverlapCaloriesByDay: overlap
        )
        let result = blendedTDEE(bmr: bmr, pickerFactor: factor, measured: measured).tdee
        measuredInputsLock.lock()
        tdeeMemo = TDEEMemo(
            signature: signature,
            context: profile.modelContext,
            fetchedAt: Date(),
            tdee: result
        )
        measuredInputsLock.unlock()
        return result
    }

    /// User-picked targets win when all four are set (the "Pick my
    /// own" path); otherwise the computed recommendation applies.
    static func calorieCenter(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> Double? {
        // Patch 343: an override must be finite and sane to
        // win; a zero/NaN imported override falls back to the
        // recommendation instead of a 0-Cal target.
        if let custom = profile.customCalorieCenter, custom.isFinite,
           (800...8000).contains(custom),
           let protein = profile.customProteinTop, protein.isFinite, protein > 0,
           let carbs = profile.customCarbsTop, carbs.isFinite, carbs > 0,
           let fat = profile.customFatTop, fat.isFinite, fat > 0 {
            return custom
        }
        guard let tdee = tdee(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek, weightLbs: weightLbs, sex: profile.sex))
    }

    /// Macro targets = ONE coherent point summing to the centre
    /// (Patch 374: protein/fat at range midpoints, carbs the
    /// remainder — the three range tops summed ~360 Cal over
    /// the centre, so filling every bar overshot the target).
    /// Custom centre wins when all four custom values are
    /// set; its macros derive live (Patch 727).
    static func macroTargets(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: Double, carbs: Double, fat: Double)? {
        if let protein = profile.customProteinTop, protein.isFinite, protein > 0,
           let carbs = profile.customCarbsTop, carbs.isFinite, carbs > 0,
           let fat = profile.customFatTop, fat.isFinite, fat > 0,
           let custom = profile.customCalorieCenter, custom.isFinite,
           (800...8000).contains(custom) {
            // Patch 727 (Michael, Jan 1, 2027): macros are
            // ALWAYS derived from the custom centre + the
            // current rule when a trend weight exists — a
            // stored split priced by an older rule (124 g
            // beside the correct 147 g at 1,900 Cal) can
            // never be the live target again. Stored tops
            // remain only as the no-weight fallback and
            // the all-four-set validity gate.
            if let weight = weightLbs, weight.isFinite, weight > 0 {
                let point = recommendedMacroTargets(
                    calorieCenter: cappedInt(custom), weightLbs: weight, goal: profile.goal)
                return (protein: Double(point.protein),
                        carbs: Double(point.carbs),
                        fat: Double(point.fat))
            }
            return (protein: protein, carbs: carbs, fat: fat)
        }
        guard let center = calorieCenter(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
              let weight = weightLbs else { return nil }
        let point = recommendedMacroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
        return (
            protein: Double(point.protein),
            carbs: Double(point.carbs),
            fat: Double(point.fat)
        )
    }

    /// Full macro RANGES (Patch 99, for the Full Breakdown's
    /// low–high display; Patch 526, the Nutrition card's
    /// range caption under each macro). Patch 526.1 (user,
    /// Dec 25, 2026): shown even when the user picked their
    /// own tops — his screenshot read 1853 / 1750–1850 Cal
    /// with Protein 155g / Carbs 200g / Fat 47g and no range
    /// line, and he said show them. The ranges come from the
    /// effective centre (`calorieCenter`, so a sane custom
    /// centre wins), the trend weight, and the goal — the
    /// same wider Patch 526 logic either way. User-picked
    /// tops still win for the point target in
    /// `macroTargets` above; only the range display stops
    /// being suppressed. Nil only when no centre or no trend
    /// weight is available (the setup weight never feeds
    /// this math — Dec 6, 2026 decision).
    static func macroRanges(
        profile: Profile,
        weightLbs: Double?,
        cardioCaloriesByDay: [Date: Double] = [:],
        stepsByDay: [Date: Int] = [:]
    ) -> (protein: ClosedRange<Int>, carbs: ClosedRange<Int>, fat: ClosedRange<Int>)? {
        // Patch 526.1: no custom-tops suppression here — a
        // sane custom centre flows through `calorieCenter`
        // and the ranges are computed around it; an invalid
        // imported override falls back to the recommendation
        // centre the same way (Patch 374).
        guard let center = calorieCenter(profile: profile, weightLbs: weightLbs, cardioCaloriesByDay: cardioCaloriesByDay, stepsByDay: stepsByDay),
              let weight = weightLbs else { return nil }
        let ranges = Platon.macroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
        // Patch 108: construct the (protein:carbs:fat:) tuple
        // explicitly — returning the Logic tuple directly
        // triggered an implicit-reordering deprecation warning.
        // Labels stay attached to the same values; no math change.
        return (
            protein: ranges.protein,
            carbs: ranges.carbs,
            fat: ranges.fat
        )
    }
    /// Recommendation helpers: the computed values bypassing the
    /// `custom*` override fields entirely (`calorieTargetCenter`
    /// + macro ranges over `tdee`). Patch 265: `tdee` here now
    /// fetches logged steps/cardio like the live tabs, so the
    /// Settings recommendation matches the targets it would
    /// replace; below 7 measured days it is still the picker
    /// value. Profile setup's picker-only number is unaffected —
    /// it composes `pickerOnlyTDEE` (TDEE.swift) directly. They
    /// return nil when the profile inputs are incomplete.
    /// `calorieCenter`/`macroTargets` above
    /// intentionally keep returning the user's customs first when
    /// all four are set; do not change that behaviour — callers
    /// that need the true recommendation use these helpers.
    static func recommendationCalorieCenter(profile: Profile, weightLbs: Double?) -> Double? {
        // Patch 732: with logs + a current centre, price the
        // recommendation like the check-in (blend/bound/
        // intake floor), never raw observed TDEE — maintain
        // read 1,740 at a 1,900 centre eating ~1,950.
        if let logged = loggedTDEE(profile: profile),
           let current = profile.customCalorieCenter,
           let centre = calibratedRecommendationCentre(
               logged: logged, currentCentre: current,
               goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek,
               sex: profile.sex) {
            return Double(centre)
        }
        guard let tdee = tdee(profile: profile, weightLbs: weightLbs) else { return nil }
        return Double(calorieTargetCenter(tdee: tdee, goal: profile.goal, paceLbsPerWeek: profile.paceLbsPerWeek, weightLbs: weightLbs, sex: profile.sex))
    }

    static func recommendationMacroTargets(profile: Profile, weightLbs: Double?) -> (protein: Double, carbs: Double, fat: Double)? {
        guard let center = recommendationCalorieCenter(profile: profile, weightLbs: weightLbs),
              let weight = weightLbs else { return nil }
        // Patch 374: coherent point, not range tops.
        let point = recommendedMacroTargets(calorieCenter: cappedInt(center), weightLbs: weight, goal: profile.goal)
        return (
            protein: Double(point.protein),
            carbs: Double(point.carbs),
            fat: Double(point.fat)
        )
    }
}

/// Returns the single Profile, inserting a blank one (no personal
/// values) when none exists yet.
@MainActor
func ensureProfile(in context: ModelContext, existing: [Profile]) -> Profile {
    if let profile = existing.first { return profile }
    let profile = Profile()
    context.insert(profile)
    context.platonSaveChecked()
    return profile
}

// MARK: - One-time tips (Patch 530, Apple ideas #1)
//
// TipKit teach-in-place tips: Apple's own pattern (Tips,
// Freeform, Journal) for a hidden gesture. Each tip shows
// once, is dismissible, and never returns after dismissal
// or after the user performs the taught action (the call
// site invalidates it). TipKit is configured once in
// `PlatonApp.init`. Reusable pattern for later hidden
// gestures (tap Previous, swipe set delete): add one tip
// struct here, anchor it with `.popoverTip` at the surface
// it teaches, and invalidate it where that action happens.
// Patch 536 took that app-wide: five more tips below
// (tap Previous, swipe set delete, food swipes,
// long-press exercise preview, chart scrub), anchored
// through the shared `platonTipAnchor` gate so a tip
// only appears when its surface and data are present.
// Deliberately NO tip for the Undo pill, the Repeat
// pill, or the favourite star: all three are labelled
// or visible on screen, so a tip would teach nothing.
// Copy and type follow the locked scale; the popover
// chrome itself is Apple's, so it reads native in both
// appearances with no layout change at rest.

/// Patch 530: teaches Patch 529's drag reorder on first
/// Schedule visit. Anchored to the first workout day card
/// in `WorkoutView`; invalidated there when the user
/// hold-drags a day (Patch 553), and by TipKit itself
/// when dismissed (close button
/// or "Got it").
struct ScheduleReorderTip: Tip {
    var title: Text {
        Text("New: drag to reorder")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Hold any day, then drag it to its new spot. Let go and it stays.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "arrow.up.arrow.down")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 536: the shared conditional tip anchor (gold
/// rule — one mechanism for every first-use tip after
/// Patch 530). `isActive` is the surface/data gate (the
/// tip only anchors when the thing it teaches is really
/// on screen); inactive rows render untouched, so there
/// is no layout change at rest and no gesture is added.
/// One-at-a-time: TipKit presents a single popover tip
/// at a time system-wide, and each tip anchors on a
/// different surface (the two live-workout tips anchor
/// on different set rows), so tips queue across visits
/// instead of stacking. "Got it" retires the tip via
/// `onAction`; the close button retires it via TipKit
/// itself; using the taught gesture retires it at that
/// action site.
struct PlatonTipAnchorModifier<TipType: Tip>: ViewModifier {
    var tip: TipType
    var isActive: Bool
    var arrowEdge: Edge
    var onAction: () -> Void

    func body(content: Content) -> some View {
        if isActive {
            content.popoverTip(tip, arrowEdge: arrowEdge) { _ in
                onAction()
            }
        } else {
            content
        }
    }
}

extension View {
    /// Patch 536: anchor a one-time TipKit tip to this
    /// view only while `isActive` (its surface and data
    /// are present). See `PlatonTipAnchorModifier`.
    func platonTipAnchor<TipType: Tip>(
        _ tip: TipType,
        isActive: Bool,
        arrowEdge: Edge,
        onAction: @escaping () -> Void
    ) -> some View {
        modifier(PlatonTipAnchorModifier(
            tip: tip, isActive: isActive,
            arrowEdge: arrowEdge, onAction: onAction))
    }
}

/// Patch 536: teaches tap-Previous (Patch 426/501) on
/// the first fillable Previous cell of a live workout.
/// Invalidated in `fillFromPrevious` when the tap is
/// used, and by "Got it"/close here.
struct TapPreviousTip: Tip {
    var title: Text {
        Text("Tap Previous to copy it")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Tap the blue Previous numbers and this set fills with exactly what you did last time. No typing.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "hand.tap")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 536: teaches swipe-left set delete (Patch
/// 396/534) on the second set row of the first live
/// exercise (the first row carries the Previous tip,
/// so the two never anchor on the same row).
/// Invalidated in `requestRemoveSet`.
struct SwipeSetDeleteTip: Tip {
    var title: Text {
        Text("Swipe a set to delete it")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Swipe any set row left, then tap Delete. A set with numbers in it asks first, so nothing is lost by accident.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "trash")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 536: teaches the food-row swipes (Patch 534:
/// right Copy, left Delete) on the first logged food
/// of the first expanded meal. Invalidated when a
/// food is copied or deleted from Nutrition.
struct FoodSwipeTip: Tip {
    var title: Text {
        Text("Swipe a food either way")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Swipe right to copy it, swipe left to delete it. A delete can be undone for a few seconds.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "arrow.left.arrow.right")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 536: teaches the long-press exercise preview
/// (Patch 531) on the first row of the exercise
/// browser. Invalidated when the preview itself
/// appears (the gesture was used) or a menu action
/// is picked.
struct ExercisePreviewTip: Tip {
    var title: Text {
        Text("Long-press an exercise")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Hold any exercise row to preview it and open its form guide, without leaving this list.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "eye")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 536: teaches chart scrubbing (Patch 532) on
/// the weight chart once it has at least two points
/// to read. The same scrub works on every chart, so
/// one tip covers them all. Invalidated the first
/// time a scrub selection lands.
struct ChartScrubTip: Tip {
    var title: Text {
        Text("Drag across the chart")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Slide your finger over the chart to read any day. Lift your finger and it goes back to normal. Every chart works this way.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "arrow.left.and.right")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}


/// Patch 540: Mail-style multi-select (Apple round-2 idea 4),
/// shared by logged foods and logged drinks — one check
/// circle, one action bar, both tabs (gold rule). The circle
/// is a 24pt ring (accent-filled with a `buttonInk` check
/// when selected — Patch 561: white in Dark was ~2.4:1 on
/// the Dark accent; muted ring when not); the row owns the
/// 44pt tap target, so the circle itself is display only.
struct PlatonSelectionCircle: View {
    var isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? PlatonColor.accent : Color.clear)
                .frame(width: 24, height: 24)
            Circle()
                .stroke(isSelected ? PlatonColor.accent : PlatonColor.muted, lineWidth: 1.5)
                .frame(width: 24, height: 24)
            if isSelected {
                Image(systemName: "checkmark")
                    .platonFont(PlatonType.caption, weight: .bold)
                    .foregroundStyle(PlatonColor.buttonInk)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Patch 540: one bulk-action button in the selection bar —
/// icon over label like the swipe actions, 44pt minimum
/// height, dimmed (never hidden) while nothing is selected
/// so the bar layout never jumps.
struct PlatonSelectionBarButton: View {
    var title: String
    var systemImage: String
    var isDestructive: Bool = false
    var isEnabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: PlatonLayout.space2) {
                Image(systemName: systemImage)
                    .platonFont(PlatonType.body, weight: .semibold)
                Text(title)
                    .platonFont(PlatonType.caption, weight: .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isDestructive ? PlatonColor.danger : PlatonColor.accent)
            .frame(maxWidth: .infinity, minHeight: PlatonLayout.hitTarget)
            .contentShape(Rectangle())
        }
        // Patch 565: the press style dims disabled to the
        // one token (0.45, was a local 0.35) — no second
        // outer opacity, or it would double-dim.
        .buttonStyle(PlatonPressOpacityStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(title)
    }
}

/// Patch 540: the floating bulk-action bar — "N selected"
/// over a row of actions, in the undo pill's chrome
/// (surfaceSolid, glass-line stroke, lift shadow, margin-12
/// sides) so the two floating bars read as one family. The
/// caller positions it above the tab bar and supplies the
/// action buttons; selection state stays with the caller.
struct PlatonSelectionActionBar<Actions: View>: View {
    var selectedCount: Int
    /// Patch 587: Done lives IN the bar, always visible.
    /// It used to sit in the Meals/Drinks card header,
    /// which scrolls away — hold a Dinner food, scroll,
    /// and there was no way out of selecting (Dec 27
    /// 11:27 PM video: 0 selected, no Done anywhere).
    /// The bar is pinned, so the exit is pinned with it,
    /// enabled even at 0 selected.
    var onDone: () -> Void
    @ViewBuilder var actions: () -> Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: PlatonLayout.space2) {
            ZStack {
                Text(selectedCount == 1 ? "1 selected" : "\(selectedCount) selected")
                    .platonFont(PlatonType.sub, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .monospacedDigit()
                HStack {
                    Spacer()
                    Button("Done") { onDone() }
                        .platonFont(PlatonType.body, weight: .semibold)
                        .foregroundStyle(PlatonColor.accent)
                        .frame(
                            minWidth: PlatonLayout.hitTarget,
                            minHeight: PlatonLayout.hitTarget)
                        .contentShape(Rectangle())
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Done selecting")
                }
            }
            HStack(spacing: PlatonLayout.gapRow) {
                actions()
            }
        }
        .padding(.horizontal, PlatonLayout.pillPadH)
        .padding(.vertical, PlatonLayout.gapRow)
        .frame(maxWidth: .infinity)
        .background(PlatonColor.surfaceSolid)
        .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous)
                .stroke(PlatonColor.glassLine, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        .padding(.horizontal, PlatonLayout.margin)
        // Patch 575: the bar travels in OPAQUE — the old
        // move-plus-opacity transition left it translucent
        // over the rows it covered (Michael's Dec 27 video:
        // row text ghosting through the bar). Reduce Motion
        // keeps the plain fade, like every bottom surface.
        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
    }
}

/// Patch 540: pure selection bookkeeping, stated once for
/// both tabs and unit-tested: toggling an id in/out of the
/// selected set. Kept generic over the id type so foods and
/// drinks share the exact rule.
func platonToggledSelection<ID: Hashable>(_ selection: Set<ID>, toggling id: ID) -> Set<ID> {
    var next = selection
    if next.contains(id) { next.remove(id) } else { next.insert(id) }
    return next
}

/// Patch 579: the one-shot hold-release guard, stated
/// once for both tabs. Entering multi-select by
/// long-hold checks the held row while the finger is
/// still down; that finger's release can land as a tap
/// on the same row and uncheck it (1 selected -> 0,
/// Dec 27 video). Patch 576 guarded by time (0.4s),
/// but a slow release outlived the window. Now the
/// FIRST toggle aimed at the held row is swallowed
/// whenever it arrives, and the guard is spent; the
/// next tap toggles normally. Callers clear the guard
/// when selection ends, so it can never eat a tap in
/// a later selection session.
func platonHoldGuardConsumes<ID: Equatable>(
    _ guardID: inout ID?, toggling id: ID
) -> Bool {
    guard guardID == id else { return false }
    guardID = nil
    return true
}

// MARK: - Simple hold-and-drag reorder (Patch 553)
//
// Michael, Dec 27, 2026, on Patch 545's reorder mode:
// "This is horrible. It feels awful" — ghosting double
// text on entry, messy overlap, the floating Done pill
// covering the last row, rows changing shape — and then:
// "I don't like the whole idea though. It should be a
// simple hold and drag", app-wide.
//
// So there is no reorder mode anywhere any more. No
// numbered/handle rows replacing the real rows, no Done
// pill, no drag page, no menu entry. The row you hold is
// the row that lifts — same card, same height, same
// content — the rows between slide to make room, and
// letting go commits immediately through the caller's
// existing save path. One shared list (gold rule) for
// Schedule days, exercises (live / Preview / Edit day),
// foods and drinks, so every surface feels identical.
//
// Patch 585: the hold is UIKit's own long-press
// recogniser (see HoldDragRecognizerView) — the
// system arbitrates it against the scroll pan, the
// swipe-row pan and taps, exactly as Apple's lists
// do, and only a finger held still 0.5s within 10pt
// lifts the row. Patch 584's SwiftUI drag claimed
// the touch in the row area instead: scrolling died
// in the middle of the page and the hold never
// fired (Michael's Dec 27 23:14 video, "major step
// back"), so that mechanism is reverted whole.
// While lifted
// the row's own hit testing is off (so releasing cannot
// also fire its tap-to-edit) and the caller disables
// scrolling via `onDraggingChanged`.
//
// Patch 564 (Apple-feel #9): the residual polish.
// Holding the lifted row against the top/bottom edge
// auto-scrolls the enclosing scroll view (speed grows
// with penetration, Apple's rule) so a long list can be
// reordered in one hold; release commits immediately —
// the data lands on finger-up and the row then settles
// into its already-committed slot, instead of the save
// waiting for the settle animation; the lift haptic is
// light, not medium. The 553.1 scroll-freeze release
// and 553.2 no-jump lift are carried whole.

/// Patch 594 (Michael, Dec 28, 2026 video: dragging a
/// food to the top or bottom "fights me, doesn't let
/// me"): the slot rule was centre-crosses-centre, so
/// the first/last slot only won once the dragged
/// row's centre passed the end row's centre — for
/// equal rows that point sits exactly AT the clamped
/// list bound (strictly past it, in fact), and for a
/// dragged row taller than the end row (a wrapped
/// food name, a superset unit) it sits past the bound
/// by half the height difference, reachable only by
/// straining into the rubber-band, or never. The
/// release flick could not reach an end slot at all:
/// its travel is clamped to the bound before the slot
/// is read. The slot now flips when the dragged row's
/// leading edge crosses the neighbour's centre — the
/// row has covered more than half its neighbour, the
/// neighbours make room, and either end slot wins
/// half an end-row before the list bound, whatever
/// the dragged row's height or grab point.
///
/// Patch 553: pure slot maths for hold-and-drag, split
/// out so the target-slot rule is unit-testable without
/// a view. Heights are the measured row heights in
/// display order; rows may all differ (a wrapped food
/// name, an expanded exercise card, a superset unit).
enum HoldDragReorderMath {
    /// Top edge of each row in the resting layout.
    static func tops(heights: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        var result: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            result.append(y)
            y += height + spacing
        }
        return result
    }

    /// Finger travel clamped so the lifted row never
    /// leaves the list's own bounds.
    static func clampedTranslation(
        origin: Int, translation: CGFloat,
        heights: [CGFloat], spacing: CGFloat
    ) -> CGFloat {
        guard heights.indices.contains(origin) else { return 0 }
        let tops = tops(heights: heights, spacing: spacing)
        let total = (tops.last ?? 0) + (heights.last ?? 0)
        let minTranslation = -tops[origin]
        let maxTranslation = total - (tops[origin] + heights[origin])
        return min(max(translation, minTranslation), maxTranslation)
    }

    /// Patch 571 (Apple handling #20): the list ends
    /// rubber-band instead of stopping dead. Inside the
    /// bounds the row follows the finger 1:1; past either
    /// end the overshoot is damped on Apple's diminishing
    /// curve (asymptote 56pt), so the row strains against
    /// the end and springs back on release — the slot
    /// maths still reads the end slot, never past it.
    static func rubberBandedTranslation(
        origin: Int, translation: CGFloat,
        heights: [CGFloat], spacing: CGFloat
    ) -> CGFloat {
        guard heights.indices.contains(origin) else { return 0 }
        let tops = tops(heights: heights, spacing: spacing)
        let total = (tops.last ?? 0) + (heights.last ?? 0)
        let minTranslation = -tops[origin]
        let maxTranslation = total - (tops[origin] + heights[origin])
        if translation < minTranslation {
            let excess = minTranslation - translation
            return minTranslation - 56 * excess / (excess + 90)
        }
        if translation > maxTranslation {
            let excess = translation - maxTranslation
            return maxTranslation + 56 * excess / (excess + 90)
        }
        return translation
    }

    /// Patch 571 (#20): a flick on release carries the row
    /// toward where the finger was heading, like Apple's
    /// list reorder — velocity was ignored and the row
    /// landed wherever the finger happened to lift. Half
    /// the system's predicted overshoot counts, capped at
    /// 180pt, so a flick gains a slot or two and a slow
    /// release (predicted ~= actual) lands exactly as
    /// before.
    static func releaseTargetIndex(
        origin: Int, translation: CGFloat,
        predictedTranslation: CGFloat,
        heights: [CGFloat], spacing: CGFloat
    ) -> Int {
        let extra = min(max(
            (predictedTranslation - translation) * 0.5, -180), 180)
        let effective = clampedTranslation(
            origin: origin, translation: translation + extra,
            heights: heights, spacing: spacing)
        return targetIndex(
            origin: origin, translation: effective,
            heights: heights, spacing: spacing)
    }

    /// Patch 553.2: finger travel measured from the
    /// lift, not from touch-down. The sequenced drag
    /// reports translation from the original touch, so
    /// the drift during the hold (and any page
    /// scroll that drift caused) was applied to the row
    /// in one frame on the first drag event — the row
    /// jumped away from the finger, double-counting
    /// the drift. Subtracting the first drag event's
    /// raw value as the baseline makes the row start
    /// exactly where it lifted and follow the finger
    /// 1:1 from the grab point.
    static func rebasedTranslation(
        raw: CGFloat, baseline: CGFloat
    ) -> CGFloat {
        raw - baseline
    }

    /// The slot the lifted row would land in. Patch
    /// 594: the dragged row's leading edge crossing a
    /// neighbour's centre moves the slot past that
    /// neighbour — top edge going up, bottom edge
    /// going down. The centre-crosses-centre rule this
    /// replaces made the end slots sit at or past the
    /// clamped list bound (see the maths note above),
    /// so the top and bottom of every list fought the
    /// finger; the edge rule wins each end slot half
    /// an end-row before the bound and swaps a
    /// neighbour once the dragged row covers more than
    /// half of it, instead of only once it covers the
    /// neighbour whole. Pure function of translation,
    /// so the slot can never oscillate as neighbours
    /// shift: their resting tops are what is read.
    static func targetIndex(
        origin: Int, translation: CGFloat,
        heights: [CGFloat], spacing: CGFloat
    ) -> Int {
        guard heights.indices.contains(origin) else { return origin }
        let tops = tops(heights: heights, spacing: spacing)
        let topEdge = tops[origin] + translation
        let bottomEdge = topEdge + heights[origin]
        var target = origin
        if translation > 0 {
            while target + 1 < heights.count,
                  bottomEdge > tops[target + 1] + heights[target + 1] / 2 {
                target += 1
            }
        } else if translation < 0 {
            while target - 1 >= 0,
                  topEdge < tops[target - 1] + heights[target - 1] / 2 {
                target -= 1
            }
        }
        return target
    }

    /// Offset a non-dragged row slides by while the
    /// lifted row hovers over its slot: rows between the
    /// origin and the target make room by exactly the
    /// lifted row's height plus one gap.
    static func shift(
        index: Int, origin: Int, target: Int,
        draggedHeight: CGFloat, spacing: CGFloat
    ) -> CGFloat {
        if origin < target, index > origin, index <= target {
            return -(draggedHeight + spacing)
        }
        if target < origin, index >= target, index < origin {
            return draggedHeight + spacing
        }
        return 0
    }

    /// Patch 564: edge auto-scroll speed for a finger
    /// held near the visible top/bottom of the scroll
    /// viewport. Zero outside the edge zones; inside,
    /// speed grows with penetration squared (a gentle
    /// creep at the zone's inner boundary, full speed
    /// at — or past — the edge), the way Apple's lists
    /// accelerate. Sign: negative scrolls up (offset
    /// decreases), positive scrolls down. Pure, so the
    /// curve is unit-tested without a scroll view.
    static func edgeScrollVelocity(
        fingerY: CGFloat, viewportTop: CGFloat,
        viewportBottom: CGFloat, edge: CGFloat = 72,
        maxSpeed: CGFloat = 720
    ) -> CGFloat {
        guard edge > 0, viewportBottom > viewportTop else { return 0 }
        if fingerY < viewportTop + edge {
            let penetration = min(max(
                (viewportTop + edge - fingerY) / edge, 0), 1)
            return -maxSpeed * penetration * penetration
        }
        if fingerY > viewportBottom - edge {
            let penetration = min(max(
                (fingerY - (viewportBottom - edge)) / edge, 0), 1)
            return maxSpeed * penetration * penetration
        }
        return 0
    }

    /// Where the lifted row settles on release: the top
    /// of its slot in the final order, as an offset from
    /// its resting top. Patch 564 commits on release
    /// and compensates the row's offset by exactly this
    /// amount in the same render, so the row never
    /// double-draws at its old and new positions while
    /// it settles into the committed slot.
    static func settleOffset(
        origin: Int, target: Int,
        heights: [CGFloat], spacing: CGFloat,
        shiftsNeighbours: Bool = true
    ) -> CGFloat {
        guard heights.indices.contains(origin),
              heights.indices.contains(target) else { return 0 }
        if !shiftsNeighbours {
            // Trade mode (Schedule days): the lifted card
            // settles onto the target day's slot and the
            // two assignments trade; neighbours stay put.
            let restingTops = tops(heights: heights, spacing: spacing)
            return restingTops[target] - restingTops[origin]
        }
        var reordered = heights
        let moved = reordered.remove(at: origin)
        reordered.insert(moved, at: target)
        let finalTops = tops(heights: reordered, spacing: spacing)
        let restingTops = tops(heights: heights, spacing: spacing)
        return finalTops[target] - restingTops[origin]
    }
}

/// Patch 564: finds the scroll view enclosing a
/// hold-drag list so edge auto-scroll can drive it,
/// without every caller plumbing a ScrollViewReader
/// through. Same superview-walk the swipe host uses
/// (Patch 266); weak both ways — the scroll view owns
/// the list, never the reverse. Nil-safe: no scroll
/// view found means no auto-scroll, exactly the
/// pre-564 behaviour, and nothing else changes.
private final class HoldDragScrollBox {
    weak var probeView: UIView?
    private weak var scrollView: UIScrollView?

    func resolve() -> UIScrollView? {
        if let scrollView, let probeView,
           probeView.isDescendant(of: scrollView) {
            return scrollView
        }
        scrollView = nil
        var ancestor = probeView?.superview
        while let view = ancestor {
            if let found = view as? UIScrollView {
                scrollView = found
                return found
            }
            ancestor = view.superview
        }
        return nil
    }
}

/// Patch 564: invisible probe parked in the list's
/// background purely so the box above has a view in
/// the hierarchy to walk up from. Never hit-tests,
/// never draws.
private struct HoldDragScrollProbe: UIViewRepresentable {
    var box: HoldDragScrollBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        box.probeView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        box.probeView = uiView
    }
}

/// Patch 553: drag handle a row attaches to just its
/// header (live/Edit-day exercises, accessory rows), so
/// holding a set field, stepper or text input never
/// starts a drag. Whole-row surfaces attach it to the
/// whole row instead. Patch 585: the handle carries
/// the UIKit recogniser's callbacks, not a SwiftUI
/// gesture — see HoldDragRecognizerView for why.
struct HoldDragHandle: ViewModifier {
    var isEnabled = false
    var onBegan: (() -> Void)?
    var onChanged: ((CGSize, CGPoint) -> Void)?
    var onEnded: ((CGFloat) -> Void)?
    var onCancelled: (() -> Void)?

    /// Disabled handle for rows with no hold job
    /// (the pre-585 `gesture: nil` call sites).
    init(gesture: AnyGesture<Void>? = nil) {}

    init(
        onBegan: @escaping () -> Void,
        onChanged: @escaping (CGSize, CGPoint) -> Void,
        onEnded: @escaping (CGFloat) -> Void,
        onCancelled: @escaping () -> Void
    ) {
        isEnabled = true
        self.onBegan = onBegan
        self.onChanged = onChanged
        self.onEnded = onEnded
        self.onCancelled = onCancelled
    }

    func body(content: Content) -> some View {
        if isEnabled, let onBegan, let onChanged,
           let onEnded, let onCancelled {
            content.overlay {
                // Patch 699: the probe IS the drag area, so
                // it must fill the area it overlays. Without
                // an explicit fill the representable sized
                // to the left of the live exercise pill and
                // a hold in the middle never lifted (Michael,
                // Dec 30). Whole area except the controls
                // the caller keeps outside the handle.
                HoldDragRecognizerView(
                    onBegan: onBegan,
                    onChanged: onChanged,
                    onEnded: onEnded,
                    onCancelled: onCancelled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            content
        }
    }
}

/// Patch 585: invisible probe marking the hold area
/// (whole row, or just a header). Never hit-tests,
/// never draws; it exists so the recogniser below
/// can tell whether a touch landed inside this row.
private final class HoldDragProbeView: UIView {
    var onMoveToSuperview: (() -> Void)?

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        onMoveToSuperview?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMoveToSuperview?()
    }

    override func hitTest(
        _ point: CGPoint, with event: UIEvent?
    ) -> UIView? {
        nil
    }
}

/// Patch 585 (Michael, Dec 27 23:14 video: "major
/// step back... tap and hold doesn't work anymore...
/// we can no longer scroll in the middle of the
/// page, only on the sides"): 584's mechanism — a
/// SwiftUI DragGesture(minimumDistance: 0) attached
/// simultaneously — claimed every touch that landed
/// on a row, so the scroll pan never won in the
/// middle of the page, and its lift timer never
/// fired either. Reverted whole.
///
/// The hold is now UIKit's UILongPressGestureRecognizer
/// at Apple's numbers (0.5s, 10pt allowable movement,
/// Patch 576.1), attached to the probe's superview —
/// an ancestor of the row content, so it sees the
/// touch without ever hit-testing or claiming it.
/// Arbitration is the system's, the way Apple's own
/// lists do it: the scroll pan or the swipe-row pan
/// beginning fails the long press before it can lift,
/// a tap releases before it begins, and only a
/// finger held still lifts. That is the arbitration
/// SwiftUI's LongPressGesture never gave us (it
/// measured movement in the row's local space and
/// lifted mid-scroll, the pre-584 bug) and the one
/// 584's drag destroyed. delaysTouchesBegan/Ended
/// stay off so taps and button highlights are never
/// held back waiting on the recogniser;
/// cancelsTouchesInView stays on so the release
/// after a lift cannot also fire the row's tap.
/// Translation and location are read in window
/// coordinates, so the lifted row follows the finger
/// 1:1 however the content moves under it, and the
/// release reports a velocity-projected end travel
/// for the flick rule (Patch 571).
private struct HoldDragRecognizerView: UIViewRepresentable {
    var onBegan: () -> Void
    var onChanged: (CGSize, CGPoint) -> Void
    var onEnded: (CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    // Patch 699: take the full proposed size — the
    // probe's bounds are the recogniser's hold area.
    func sizeThatFits(
        _ proposal: ProposedViewSize, uiView: HoldDragProbeView,
        context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func makeUIView(context: Context) -> HoldDragProbeView {
        let view = HoldDragProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        context.coordinator.attach(probe: view)
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(
        _ uiView: HoldDragProbeView, context: Context
    ) {
        context.coordinator.update(
            probe: uiView,
            onBegan: onBegan,
            onChanged: onChanged,
            onEnded: onEnded,
            onCancelled: onCancelled)
    }

    static func dismantleUIView(
        _ uiView: HoldDragProbeView, coordinator: Coordinator
    ) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var probe: HoldDragProbeView?
        private let recognizer = UILongPressGestureRecognizer()
        private var onBegan: (() -> Void)?
        private var onChanged: ((CGSize, CGPoint) -> Void)?
        private var onEnded: ((CGFloat) -> Void)?
        private var onCancelled: (() -> Void)?
        private var startLocation: CGPoint?
        private var didBegin = false
        /// Recent finger samples for the release
        /// velocity (the flick rule, Patch 571) —
        /// UILongPressGestureRecognizer reports no
        /// velocity of its own.
        private var samples: [(time: TimeInterval, y: CGFloat)] = []

        override init() {
            super.init()
            recognizer.minimumPressDuration = 0.5
            recognizer.allowableMovement = 10
            recognizer.cancelsTouchesInView = true
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            recognizer.addTarget(
                self, action: #selector(handle(_:)))
        }

        func attach(probe: HoldDragProbeView) {
            self.probe = probe
            probe.onMoveToSuperview = { [weak self] in
                self?.attachRecognizer()
            }
            attachRecognizer()
        }

        func update(
            probe: HoldDragProbeView,
            onBegan: @escaping () -> Void,
            onChanged: @escaping (CGSize, CGPoint) -> Void,
            onEnded: @escaping (CGFloat) -> Void,
            onCancelled: @escaping () -> Void
        ) {
            self.probe = probe
            self.onBegan = onBegan
            self.onChanged = onChanged
            self.onEnded = onEnded
            self.onCancelled = onCancelled
            probe.onMoveToSuperview = { [weak self] in
                self?.attachRecognizer()
            }
            attachRecognizer()
        }

        /// Patch 586: the recogniser lives on the
        /// WINDOW. 585 attached it to the probe's
        /// superview, but the probe is a SwiftUI
        /// overlay — its superview is a sibling
        /// branch, NOT an ancestor of the row
        /// content, so touches hitting the row
        /// never reached it: scrolling came back
        /// and hold/rearrange/Select vanished
        /// (Michael, Dec 27 23:22 video). The
        /// window is an ancestor of every row; the
        /// delegate below refuses touches outside
        /// this row's bounds, so neighbouring
        /// rows' recognisers never see each
        /// other's touches, and allowableMovement
        /// is read in window coordinates, so a
        /// scroll (finger travels >10pt) fails the
        /// press before it can lift.
        private func attachRecognizer() {
            guard let probe, let window = probe.window
            else { return }
            if recognizer.view !== window {
                recognizer.view?.removeGestureRecognizer(recognizer)
                window.addGestureRecognizer(recognizer)
            }
        }

        func teardown() {
            recognizer.view?.removeGestureRecognizer(recognizer)
            probe?.onMoveToSuperview = nil
            onBegan = nil
            onChanged = nil
            onEnded = nil
            onCancelled = nil
            reset()
        }

        private func reset() {
            startLocation = nil
            didBegin = false
            samples = []
        }

        /// Only touches inside this row's hold area
        /// are this recogniser's business.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            guard let probe, probe.window != nil else {
                return false
            }
            return probe.bounds.contains(touch.location(in: probe))
        }

        /// No simultaneous recognition: the scroll
        /// pan, the swipe-row pan and taps arbitrate
        /// against the long press under UIKit's
        /// default exclusive rule — whichever begins
        /// first wins, the rest fail for that touch.
        /// That exclusivity is the whole fix.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith
                otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc private func handle(
            _ recognizer: UILongPressGestureRecognizer
        ) {
            guard let window = probe?.window else {
                if didBegin { onCancelled?() }
                reset()
                return
            }
            let location = recognizer.location(in: window)
            let now = ProcessInfo.processInfo.systemUptime
            switch recognizer.state {
            case .began:
                didBegin = true
                startLocation = location
                samples = [(time: now, y: location.y)]
                onBegan?()
            case .changed:
                guard didBegin, let startLocation else { return }
                samples.append((time: now, y: location.y))
                samples.removeAll { now - $0.time > 0.15 }
                onChanged?(
                    CGSize(
                        width: location.x - startLocation.x,
                        height: location.y - startLocation.y),
                    location)
            case .ended:
                guard didBegin, let startLocation else {
                    reset()
                    return
                }
                let translationY = location.y - startLocation.y
                // Project the flick: velocity over the
                // last ~0.1s, carried 0.25s past the
                // release, the overshoot the release
                // rule then halves and caps (571).
                var predicted = translationY
                if let sample = samples.first(
                    where: { now - $0.time <= 0.12 }),
                   now > sample.time {
                    let velocity = (location.y - sample.y)
                        / CGFloat(now - sample.time)
                    predicted = translationY + velocity * 0.25
                }
                reset()
                onEnded?(predicted)
            case .cancelled, .failed:
                let wasDragging = didBegin
                reset()
                if wasDragging { onCancelled?() }
            default:
                break
            }
        }
    }
}

/// Patch 553: the one hold-and-drag reorder list.
/// `items` is the caller's display order; `onCommit`
/// receives the full new order on release and returns
/// whether it saved — a refused commit slides the row
/// back home instead of leaving it stranded. Patch 564:
/// the commit runs on finger-up, before the settle
/// animation, so returning true must mean the new
/// order is already applied to `items` (every caller
/// does this; a confirmation-first caller returns
/// false and the row slides home while it asks).
/// Rows are the caller's real rows, rendered once,
/// never swapped for a second drag-row rendering.
struct HoldDragReorderList<Item: Identifiable, Row: View>: View
where Item.ID: Hashable {
    var items: [Item]
    var spacing: CGFloat = PlatonLayout.gapRow
    /// Whole-list gate (multi-select on, single item…).
    var isEnabled: Bool = true
    /// Insert-and-shift (foods, drinks, exercises) vs
    /// trade-places (Schedule days trade assignments;
    /// neighbours do not slide, the target slot outlines).
    var shiftsNeighbours: Bool = true
    /// Per-row gate (an expanded Schedule day stays put).
    var isDraggable: (Item) -> Bool = { _ in true }
    var accessibilityName: (Item) -> String
    /// Lets the caller disable its ScrollView mid-drag
    /// and suppress the release tap.
    var onDraggingChanged: (Bool) -> Void = { _ in }
    /// (from, to, full new order) — Schedule and the
    /// superset rule need the two slots, not just order.
    var onCommit: (Int, Int, [Item]) -> Bool
    /// Patch 576 (mockup B, Michael's pick): keep
    /// holding still after the lift and the list
    /// hands the row to multi-select instead of
    /// reorder — no "Select" word in the header.
    /// Moving after lift is reorder and cancels
    /// this for the touch; nil everywhere else.
    var onLongHoldSelect: ((Item) -> Void)? = nil
    /// True: hold anywhere on the row. False: the row
    /// attaches the passed handle to its header only.
    var gestureOnWholeRow: Bool = true
    @ViewBuilder var row: (Item, Int, HoldDragHandle) -> Row

    @State private var draggingID: Item.ID?
    @State private var translationY: CGFloat = 0
    /// Patch 553.2: row heights frozen at lift. Live
    /// re-measurement mid-drag (a timer tick, a rolling
    /// number, a lazy row realizing) changed the slot
    /// maths under the finger and shifted neighbours
    /// or the settle landing in one frame. The drag
    /// runs on the layout it lifted from.
    @State private var dragHeights: [CGFloat]?
    @State private var isSettling = false
    /// Patch 564: after a release commit, the settle
    /// distance subtracted from the row's offset so its
    /// first render in the new order is pixel-identical
    /// to its last render in the old one; the settle
    /// animation then walks it up to `translationY`,
    /// taking the residual offset to zero in the slot.
    @State private var settleCompensation: CGFloat = 0
    /// Patch 564: true once the release commit landed.
    /// Neighbours stop shifting (their resting layout
    /// IS the final layout now) and the trade outline
    /// goes away, while the lifted row finishes settling.
    @State private var settleCommitted = false
    /// Patch 564: finger position in window coordinates
    /// (the recogniser reads the window), for edge
    /// auto-scroll.
    @State private var fingerGlobalY: CGFloat?
    /// Patch 564: last finger-only (rebased) travel, so
    /// an auto-scroll tick can recompute the row offset
    /// between finger events.
    @State private var lastRebasedY: CGFloat = 0
    /// Patch 564: how far edge auto-scroll has moved
    /// the content under the held finger this drag.
    /// Added to the finger travel so the lifted row
    /// stays glued to the finger while the list moves.
    @State private var autoScrollDeltaY: CGFloat = 0
    @State private var autoScrollTask: Task<Void, Never>?
    @State private var scrollBox = HoldDragScrollBox()
    /// Patch 564: rows actually measured at lift. Their
    /// heights stay frozen (553.2); a row first realized
    /// by edge auto-scroll adopts its real height once
    /// instead of dragging against the 64pt fallback.
    @State private var dragMeasuredIDs: Set<Item.ID> = []
    @State private var heights: [Item.ID: CGFloat] = [:]
    @State private var lastTargetIndex: Int?
    /// Patch 553.1/585: a cancelled touch must always
    /// finish the drag so the scroll freeze releases.
    /// The UIKit recogniser reports cancellation
    /// directly (.cancelled), which is the signal
    /// GestureState used to approximate.
    /// Patch 575: last stand-down post to an enclosing
    /// tab swipe (see the drag handler) — throttled, so a
    /// long reorder drag keeps the tab swipe stood down
    /// without posting on every finger event.
    @State private var lastInnerPostAt: Date?
    /// Patch 576: second-stage hold timer. Armed at
    /// lift when `onLongHoldSelect` exists; any real
    /// travel, release, or cancellation disarms it.
    @State private var selectHoldTask: Task<Void, Never>?
    /// Monotonic drag session, so a late watchdog or
    /// animation completion from an earlier drag can
    /// never commit or clear a later one.
    @State private var dragSession = 0
    /// Session whose trade commit already ran, so the
    /// settle watchdog cannot re-commit a Schedule
    /// trade while a refused card slides home.
    @State private var finishedSession = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var measuredHeights: [CGFloat] {
        items.map { heights[$0.id] ?? 64 }
    }

    /// Patch 553.2: the heights the current drag's
    /// maths runs on — the lift-time snapshot while
    /// dragging, live measurements otherwise. A count
    /// mismatch (items changed under the drag) falls
    /// back to live rather than indexing stale slots.
    private var activeHeights: [CGFloat] {
        if let dragHeights, dragHeights.count == items.count {
            return dragHeights
        }
        return measuredHeights
    }

    private var originIndex: Int? {
        guard let draggingID else { return nil }
        return items.firstIndex { $0.id == draggingID }
    }

    private var targetIndex: Int? {
        guard let originIndex else { return nil }
        return HoldDragReorderMath.targetIndex(
            origin: originIndex, translation: translationY,
            heights: activeHeights, spacing: spacing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                rowView(item: item, index: index)
            }
        }
        .background {
            // Patch 564: edge auto-scroll's foothold in
            // the view hierarchy (see HoldDragScrollBox).
            HoldDragScrollProbe(box: scrollBox)
        }
        .onDisappear {
            selectHoldTask?.cancel()
            selectHoldTask = nil
            if draggingID != nil { clearDrag() }
        }
    }

    @ViewBuilder
    private func rowView(item: Item, index: Int) -> some View {
        let isDragging = draggingID == item.id
        let shift: CGFloat = {
            guard shiftsNeighbours, !settleCommitted,
                  let originIndex, let targetIndex, !isDragging else { return 0 }
            return HoldDragReorderMath.shift(
                index: index, origin: originIndex, target: targetIndex,
                draggedHeight: activeHeights[originIndex], spacing: spacing)
        }()
        // Patch 575: a row that cannot lift carries NO
        // hold gesture at all. Before, the long-press
        // sequenced drag stayed attached while disabled
        // (multi-select) and merely refused in its
        // handler — so a deliberate tap on a select row
        // was eaten by the long-press recognising first,
        // and the check never toggled (0 selected, stuck).
        // Patch 576: a single row cannot reorder but
        // can still long-hold into select, so the
        // gesture attaches for either job.
        let canHold = isEnabled && isDraggable(item)
            && (items.count > 1 || onLongHoldSelect != nil)
        row(item, index, gestureOnWholeRow || !canHold
            ? HoldDragHandle()
            : makeHandle(item: item))
            // While a row is lifted its own tap/swipe must
            // not fire on release. Whole-row surfaces: the
            // drag gesture lives on this wrapper, outside
            // the disabled area, so disabling is safe.
            // Header-handle surfaces: the gesture lives
            // INSIDE the row, so hit testing must stay on
            // or lift would cancel the drag itself.
            .allowsHitTesting(gestureOnWholeRow ? draggingID == nil : true)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { recordHeight(proxy.size.height, for: item.id) }
                        .onChange(of: proxy.size.height) { _, newHeight in
                            recordHeight(newHeight, for: item.id)
                        }
                }
            }
            .scaleEffect(isDragging && !reduceMotion ? 1.02 : 1)
            .shadow(
                color: .black.opacity(isDragging ? 0.18 : 0),
                radius: isDragging ? 12 : 0,
                y: isDragging ? 6 : 0)
            // Patch 553.2: the lift itself animates on
            // the shared spring. Before, scale and
            // shadow flipped in the same frame the row
            // lifted (the offset animation below is nil
            // while dragging), so the row popped bigger
            // instead of rising like Apple's. This
            // animation wraps only scale/shadow: the
            // offset sits outside it, so neither the
            // 1:1 drag nor the commit-time offset reset
            // can ever be animated by the lift.
            .animation(
                PlatonMotion.spring(reduceMotion: reduceMotion),
                value: isDragging)
            .offset(y: isDragging ? translationY - settleCompensation : shift)
            .overlay {
                if !shiftsNeighbours, draggingID != nil, !isDragging, !settleCommitted,
                   targetIndex == index, originIndex != index {
                    RoundedRectangle(cornerRadius: PlatonLayout.radiusRow, style: .continuous)
                        .stroke(PlatonColor.accent, lineWidth: 2)
                }
            }
            .zIndex(isDragging ? 1 : 0)
            .animation(
                isDragging && !isSettling
                    ? nil
                    : PlatonMotion.spring(reduceMotion: reduceMotion),
                value: isDragging ? translationY - settleCompensation : shift)
            .modifier(gestureOnWholeRow && canHold
                ? makeHandle(item: item)
                : HoldDragHandle())
            .accessibilityActions {
                // Patch 576: the hidden long-hold gets a
                // named VoiceOver entrance, checked.
                if isEnabled, let onLongHoldSelect {
                    Button("Select \(accessibilityName(item))") {
                        onLongHoldSelect(item)
                    }
                }
                if isEnabled, items.count > 1, isDraggable(item) {
                    Button("Move \(accessibilityName(item)) up") {
                        step(item: item, direction: -1)
                    }
                    Button("Move \(accessibilityName(item)) down") {
                        step(item: item, direction: 1)
                    }
                }
            }
    }

    private func recordHeight(_ height: CGFloat, for id: Item.ID) {
        guard height > 0, abs((heights[id] ?? 0) - height) > 0.5 else { return }
        heights[id] = height
        // Patch 564: a row edge auto-scroll realizes for
        // the first time mid-drag adopts its real height
        // into the frozen snapshot — once, and only if
        // it was unmeasured at lift. Rows measured at
        // lift (including the dragged row) stay frozen
        // exactly as 553.2 left them, so nothing the
        // finger is already over can jump.
        if draggingID != nil, !isSettling,
           !dragMeasuredIDs.contains(id),
           var snapshot = dragHeights,
           snapshot.count == items.count,
           let index = items.firstIndex(where: { $0.id == id }) {
            snapshot[index] = height
            dragHeights = snapshot
            dragMeasuredIDs.insert(id)
        }
    }

    /// Patch 585: the row's hold handle — callbacks
    /// for the UIKit long-press recogniser (see
    /// HoldDragRecognizerView). The recogniser only
    /// begins on a still 0.5s hold; scroll, swipe and
    /// tap never reach these callbacks.
    private func makeHandle(item: Item) -> HoldDragHandle {
        HoldDragHandle(
            onBegan: {
                guard draggingID == nil, !isSettling,
                      isEnabled, isDraggable(item),
                      items.count > 1 || onLongHoldSelect != nil
                else { return }
                lift(item: item)
            },
            onChanged: { translation, location in
                guard draggingID == item.id else { return }
                dragChanged(
                    item: item,
                    translation: translation,
                    location: location)
            },
            onEnded: { predicted in
                guard draggingID == item.id else { return }
                // Patch 571 (#20): the flick's projected
                // end travel picks the landing slot.
                endDrag(
                    projectedTranslation: predicted
                        + autoScrollDeltaY)
            },
            onCancelled: {
                // Patch 571 (#20): the system cancelled
                // the touch — slide home, commit
                // nothing, release the scroll freeze.
                guard draggingID == item.id, !isSettling
                else { return }
                cancelDrag()
            })
    }

    /// Patch 585: the lift itself, unchanged from
    /// the long-press era — same session, frozen
    /// heights, haptic, and select arming. The
    /// recogniser's translation starts at zero on
    /// lift, so the row starts exactly where it
    /// sits (553.2, holding can never jump it).
    private func lift(item: Item) {
        dragSession += 1
        draggingID = item.id
        translationY = 0
        dragHeights = measuredHeights
        dragMeasuredIDs = Set(items.compactMap {
            heights[$0.id] != nil ? $0.id : nil
        })
        isSettling = false
        settleCompensation = 0
        settleCommitted = false
        fingerGlobalY = nil
        lastRebasedY = 0
        autoScrollDeltaY = 0
        lastTargetIndex = originIndex
        onDraggingChanged(true)
        // Patch 569 (#6): a lifted reorder row owns
        // the touch — an enclosing whole-page pager
        // stands down for the drag.
        NotificationCenter.default.post(
            name: .platonInnerHorizontalDragged, object: nil)
        lastInnerPostAt = Date()
        // Patch 564: light, like Apple's lift —
        // medium read as a thud (audit #9).
        PlatonHaptics.light()
        armSelectHold(item: item, session: dragSession)
    }

    /// Patch 585: post-lift drag events from the
    /// recogniser — translation from the lift point
    /// in window coordinates, location likewise.
    private func dragChanged(
        item: Item, translation: CGSize, location: CGPoint
    ) {
        guard let originIndex else { return }
        // Patch 575: keep an enclosing tab swipe
        // stood down for the whole reorder, not
        // just its first 0.6s — a hold, a pause,
        // then a sideways wiggle must not switch
        // tabs mid-drag. Throttled to 4/s.
        if lastInnerPostAt.map({
            Date().timeIntervalSince($0) > 0.25
        }) ?? true {
            lastInnerPostAt = Date()
            NotificationCenter.default.post(
                name: .platonInnerHorizontalDragged, object: nil)
        }
        let rebased = translation.height
        lastRebasedY = rebased
        // Patch 576: travel means reorder — the
        // select stage is off for this touch,
        // however long it then holds. Patch 576.1:
        // the travel that decides is Apple's own
        // 10pt allowable movement.
        if hypot(translation.width, rebased) > 10 {
            selectHoldTask?.cancel()
            selectHoldTask = nil
        }
        fingerGlobalY = location.y
        // Patch 571 (#20): rubber-band at the list
        // ends, never a hard stop.
        translationY = HoldDragReorderMath.rubberBandedTranslation(
            origin: originIndex,
            translation: rebased + autoScrollDeltaY,
            heights: activeHeights, spacing: spacing)
        noteTargetChange()
        startAutoScrollIfNeeded()
    }

    /// Patch 576: second stage of the hold. The row
    /// lifted ready to drag; holding still settles it
    /// back and opens multi-select with this row
    /// checked. One gesture, two jobs, told apart by
    /// movement — drag is reorder, stillness is
    /// select. Patch 576.1: Apple's timing exactly —
    /// the lift is 0.5s within 10pt (see
    /// the recogniser; mechanism replaced 585, the
    /// numbers unchanged) and the second stage is
    /// one more 0.5s
    /// with no travel past Apple's 10pt
    /// (enforced in the drag handler), so select
    /// opens at 1.0s total, the same two-beat hold
    /// Apple uses where one press carries two jobs
    /// (hold an app icon: menu, keep holding: edit).
    private func armSelectHold(item: Item, session: Int) {
        guard onLongHoldSelect != nil else { return }
        selectHoldTask?.cancel()
        selectHoldTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, dragSession == session,
                  draggingID == item.id, !isSettling,
                  abs(translationY) <= 10,
                  let onLongHoldSelect else { return }
            // Clear first: scroll freeze releases and
            // the row un-lifts before select renders
            // its checks under the still-down finger.
            clearDrag()
            PlatonHaptics.selection()
            onLongHoldSelect(item)
        }
    }

    /// Patch 564: one selection tick when the hovered
    /// slot changes, whether the finger or edge
    /// auto-scroll moved the row across the boundary.
    private func noteTargetChange() {
        if let targetIndex, targetIndex != lastTargetIndex {
            lastTargetIndex = targetIndex
            PlatonHaptics.selection()
        }
    }

    /// Patch 564: edge auto-scroll. While the held
    /// finger sits in the visible top/bottom edge zone,
    /// a 60fps loop scrolls the enclosing scroll view
    /// (programmatic offset still works while the
    /// caller has user scrolling disabled) and folds
    /// the scrolled distance into the row's travel, so
    /// the lifted row stays under the finger and the
    /// target slot keeps advancing. The loop stops
    /// itself when the finger leaves the zone, the
    /// content runs out, or the drag ends — and the
    /// session token means a stale loop can never
    /// scroll a later drag.

    /// Current edge-scroll speed and its scroll view,
    /// or nil when the finger is outside both zones
    /// (or no scroll view encloses the list). Visible
    /// viewport in window coordinates: the scroll
    /// view's frame minus its adjusted insets, so the
    /// edge zones sit above the tab bar / below pinned
    /// chrome, where the finger can actually reach.
    private func edgeScrollTarget() -> (UIScrollView, CGFloat)? {
        guard let fingerGlobalY,
              let scrollView = scrollBox.resolve() else { return nil }
        let frame = scrollView.convert(scrollView.bounds, to: nil)
        let velocity = HoldDragReorderMath.edgeScrollVelocity(
            fingerY: fingerGlobalY,
            viewportTop: frame.minY + scrollView.adjustedContentInset.top,
            viewportBottom: frame.maxY - scrollView.adjustedContentInset.bottom)
        guard velocity != 0 else { return nil }
        return (scrollView, velocity)
    }

    private func startAutoScrollIfNeeded() {
        guard autoScrollTask == nil, draggingID != nil,
              !isSettling, edgeScrollTarget() != nil else { return }
        let session = dragSession
        autoScrollTask = Task { @MainActor in
            while !Task.isCancelled, dragSession == session,
                  draggingID != nil, !isSettling,
                  let originIndex,
                  let (scrollView, velocity) = edgeScrollTarget() {
                // Patch 594: the end slot in the scroll
                // direction already won — stop here
                // instead of scrolling on to the clamped
                // bound. Before, the loop ran until the
                // row sat at that bound, which under the
                // old centre rule was still half a row
                // short of the end slot flipping, so a
                // finger held at the edge scrolled the
                // page and still never landed first/last.
                if velocity > 0, targetIndex == items.count - 1 { break }
                if velocity < 0, targetIndex == 0 { break }
                // Row already at the list's end in the
                // scroll direction: more scrolling would
                // only carry it away from the finger.
                let limit = HoldDragReorderMath.clampedTranslation(
                    origin: originIndex,
                    translation: velocity > 0 ? 1e9 : -1e9,
                    heights: activeHeights, spacing: spacing)
                if velocity > 0, translationY >= limit - 0.5 { break }
                if velocity < 0, translationY <= limit + 0.5 { break }
                let minOffset = -scrollView.adjustedContentInset.top
                let maxOffset = max(minOffset,
                    scrollView.contentSize.height
                        + scrollView.adjustedContentInset.bottom
                        - scrollView.bounds.height)
                let proposed = min(max(
                    scrollView.contentOffset.y + velocity / 60,
                    minOffset), maxOffset)
                let delta = proposed - scrollView.contentOffset.y
                guard abs(delta) > 0.01 else { break }
                scrollView.contentOffset.y = proposed
                autoScrollDeltaY += delta
                translationY = HoldDragReorderMath.rubberBandedTranslation(
                    origin: originIndex,
                    translation: lastRebasedY + autoScrollDeltaY,
                    heights: activeHeights, spacing: spacing)
                noteTargetChange()
                try? await Task.sleep(for: .milliseconds(16))
            }
            if dragSession == session {
                autoScrollTask = nil
            }
        }
    }

    private func stopAutoScroll() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
    }

    /// Patch 564: release commits immediately — the
    /// save lands on finger-up, Apple's way, instead of
    /// waiting out the settle spring (audit #9). The
    /// row then settles into its already-committed
    /// slot: `settleCompensation` makes its first
    /// render in the new order pixel-identical to its
    /// last render in the old one (new resting top +
    /// residual offset = where the finger left it), so
    /// committing early cannot jump or double-draw.
    /// A refused commit (a save failure, Schedule's
    /// recorded-day confirmation) slides the row home
    /// exactly as before. The scroll freeze also
    /// releases on finger-up rather than after the
    /// settle; clearDrag's repeat call is idempotent
    /// for every caller (a bool write, tips only on
    /// the true edge).
    /// Patch 571 (#20): the system cancelled the touch —
    /// slide home, commit nothing, neighbours unshift.
    /// The scroll freeze still releases immediately.
    private func cancelDrag() {
        guard !isSettling else { return }
        selectHoldTask?.cancel()
        selectHoldTask = nil
        stopAutoScroll()
        isSettling = true
        onDraggingChanged(false)
        slideHome(session: dragSession)
    }

    private func endDrag(projectedTranslation: CGFloat? = nil) {
        // Runs once per drag: onEnded claims a normal
        // release; the GestureState reset only reaches
        // cancelDrag when onEnded never came (Patch 571).
        guard !isSettling else { return }
        selectHoldTask?.cancel()
        selectHoldTask = nil
        stopAutoScroll()
        guard let originIndex, let hoverTarget = targetIndex else {
            clearDrag()
            return
        }
        // Patch 571 (#20): flick velocity picks the
        // landing slot; a slow release predicts itself
        // and lands on the hovered slot as before.
        let targetIndex = projectedTranslation.map {
            HoldDragReorderMath.releaseTargetIndex(
                origin: originIndex, translation: translationY,
                predictedTranslation: $0,
                heights: activeHeights, spacing: spacing)
        } ?? hoverTarget
        if targetIndex != hoverTarget {
            // The flick gained a slot the finger never
            // hovered: tick the landing like a crossing.
            PlatonHaptics.selection()
        }
        isSettling = true
        let session = dragSession
        onDraggingChanged(false)
        if targetIndex == originIndex {
            slideHome(session: session)
            return
        }
        if !shiftsNeighbours {
            // Trade mode (Schedule) keeps settle-then-
            // commit, deliberately: its items are dates
            // and the commit swaps their contents, so
            // committing on finger-up would swap the
            // workout name under the finger and slide
            // the wrong label home. Settling onto the
            // target slot first keeps the dragged
            // assignment visually continuous, exactly
            // as 553 shipped it. Insert surfaces — the
            // item itself moves — commit immediately.
            tradeSettleThenCommit(
                session: session, origin: originIndex, target: targetIndex)
            return
        }
        var reordered = items
        let moved = reordered.remove(at: originIndex)
        reordered.insert(moved, at: targetIndex)
        settleCompensation = HoldDragReorderMath.settleOffset(
            origin: originIndex, target: targetIndex,
            heights: activeHeights, spacing: spacing,
            shiftsNeighbours: shiftsNeighbours)
        if onCommit(originIndex, targetIndex, reordered) {
            settleCommitted = true
            // Released already on its slot: no residual
            // to animate, and an animation that never
            // runs may never complete (553.1) — clear
            // synchronously.
            if abs(translationY - settleCompensation) < 0.5 {
                clearDrag()
                return
            }
            let animation = PlatonMotion.spring(reduceMotion: reduceMotion)
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                settleCompensation = translationY
            } completion: {
                if dragSession == session { clearDrag() }
            }
            settleWatchdog(session: session)
        } else {
            settleCompensation = 0
            slideHome(session: session)
        }
    }

    /// Refused commit or release at origin: the row
    /// slides home and neighbours unshift as it goes.
    private func slideHome(session: Int) {
        if abs(translationY) < 0.5 {
            clearDrag()
            return
        }
        let animation = PlatonMotion.spring(reduceMotion: reduceMotion)
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            translationY = 0
        } completion: {
            if dragSession == session { clearDrag() }
        }
        settleWatchdog(session: session)
    }

    /// Trade mode only: settle onto the target slot,
    /// then commit once (see endDrag). A refused
    /// commit — Schedule's recorded-day confirmation —
    /// slides the card home while the question is up.
    private func tradeSettleThenCommit(session: Int, origin: Int, target: Int) {
        let settle = HoldDragReorderMath.settleOffset(
            origin: origin, target: target,
            heights: activeHeights, spacing: spacing,
            shiftsNeighbours: false)
        if abs(settle - translationY) < 0.5 {
            commitTrade(session: session, origin: origin, target: target)
            return
        }
        let animation = PlatonMotion.spring(reduceMotion: reduceMotion)
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            translationY = settle
        } completion: {
            commitTrade(session: session, origin: origin, target: target)
        }
        settleWatchdog(session: session) {
            commitTrade(session: session, origin: origin, target: target)
        }
    }

    private func commitTrade(session: Int, origin: Int, target: Int) {
        guard dragSession == session, isSettling,
              finishedSession != session else { return }
        finishedSession = session
        var reordered = items
        let moved = reordered.remove(at: origin)
        reordered.insert(moved, at: target)
        if onCommit(origin, target, reordered) {
            clearDrag()
        } else {
            slideHome(session: session)
        }
    }

    /// Patch 553.1 watchdog, kept: whatever happens to
    /// the settle animation, the drag finishes. The
    /// session token stops this firing into a later
    /// drag; trade mode passes its commit as the
    /// action so a stuck animation cannot strand the
    /// swap, insert mode just clears (its commit
    /// already landed on finger-up).
    private func settleWatchdog(
        session: Int, action: (() -> Void)? = nil
    ) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if dragSession == session, isSettling {
                if let action { action() } else { clearDrag() }
            }
        }
    }

    private func clearDrag() {
        selectHoldTask?.cancel()
        selectHoldTask = nil
        stopAutoScroll()
        dragSession += 1
        draggingID = nil
        translationY = 0
        dragHeights = nil
        dragMeasuredIDs = []
        isSettling = false
        settleCompensation = 0
        settleCommitted = false
        fingerGlobalY = nil
        lastRebasedY = 0
        autoScrollDeltaY = 0
        lastTargetIndex = nil
        onDraggingChanged(false)
    }

    /// VoiceOver path: one slot at a time through the
    /// same commit the drag uses. Patch 571 (#20): the
    /// move announces its landing position — before, a
    /// VoiceOver user moved a row and heard nothing about
    /// where it went, and at either end the action was
    /// silently inert.
    private func step(item: Item, direction: Int) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let name = accessibilityName(item)
        let target = index + direction
        guard items.indices.contains(target) else {
            PlatonFeedback.announce(
                "\(name) is already \(direction < 0 ? "first" : "last"), position \(index + 1) of \(items.count).")
            return
        }
        var reordered = items
        let moved = reordered.remove(at: index)
        reordered.insert(moved, at: target)
        var committed = false
        withAnimation(PlatonMotion.spring(reduceMotion: reduceMotion)) {
            committed = onCommit(index, target, reordered)
        }
        PlatonFeedback.announce(committed
            ? "\(name) moved to position \(target + 1) of \(items.count)."
            : "\(name) stayed at position \(index + 1) of \(items.count).")
    }
}

/// Patch 543: teaches exercise reorder on first live
/// workout (Michael's app-wide first-use tips pick, Patch
/// 536). Anchored to the first exercise card; invalidated
/// when a hold-drag starts on any exercise surface
/// (Patch 553), and by "Got it"/close here.
struct ExerciseReorderTip: Tip {
    var title: Text {
        Text("Drag exercises into order")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Hold any exercise, then drag it to its new spot. Let go and it stays.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "arrow.up.arrow.down")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 545/553: teaches drink/food hold-and-drag
/// reorder (Michael: simple hold and drag, no menus, no
/// mode; same style everywhere). Anchored to the first
/// drink row or first food row, whichever surface he
/// visits first; invalidated when a hold-drag starts.
struct EntryReorderTip: Tip {
    var title: Text {
        Text("Drag drinks and foods into order")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Hold any drink or food, then drag it to its new spot. Keep holding still to select several. Times stay as logged.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "arrow.up.arrow.down")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 546: teaches superset creation in the +New
/// builder and accessory editor (mockup A — Edit day's
/// ⋮ menu, now on both draft surfaces). Anchored to
/// the first draft row once grouping is possible;
/// invalidated when the superset menu is used on any
/// surface (builder, accessory, Edit day), and by
/// "Got it"/close here.
struct SupersetCreationTip: Tip {
    var title: Text {
        Text("Group a superset")
            .font(.system(size: PlatonType.body, weight: .bold))
            .foregroundStyle(PlatonColor.text)
    }

    var message: Text? {
        Text("Use an exercise's \u{22EF} menu \u{2192} Create superset with next. One card, one rest.")
            .font(.system(size: PlatonType.sub, weight: .medium))
            .foregroundStyle(PlatonColor.muted)
    }

    var image: Image? {
        Image(systemName: "bolt")
    }

    var actions: [Action] {
        Action(id: "got-it", title: "Got it")
    }
}

/// Patch 547: display label for same-name sessions on one
/// day. First keeps its plain name; later ones read
/// "Push · 2nd workout". Display only — stored names
/// never change.
enum SameDayWorkoutLabel {
    static func label(name: String, occurrence: Int) -> String {
        guard occurrence > 1 else { return name }
        return "\(name) · \(ordinal(occurrence)) workout"
    }
    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 100, n % 10) {
        case (11, _), (12, _), (13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}
