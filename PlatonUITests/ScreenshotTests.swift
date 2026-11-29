import XCTest

/// Screenshot walk for Patch 30 (CI is the gate; nothing compiles locally).
///
/// This is a screenshot walk, NOT an assertion suite: `continueAfterFailure`
/// is on, every interaction is guarded by `waitForExistence`, and a missing
/// optional screen only prints `SCREENSHOT-WALK: <step> unavailable` and
/// captures whatever state exists. No network, HealthKit, camera, or
/// credential is ever used: the Peloton detail page is only ever viewed in
/// its not-connected state, and no sign-in field is ever typed into.
///
/// Every label / button title used below was read verbatim from the view
/// source before scripting (see the per-step comments). No label was
/// invented. In particular:
/// - Tab labels "Hydration" / "Nutrition" / "Dashboard" / "Workout" /
///   "Progress": `MainTabView.swift` tabItem labels.
/// - "Male", "Continue", "Moderately active", "Maintain",
///   "Use recommended": `ProfileSetupView.swift` (sex buttons, step
///   Continue buttons, `ActivityLevel.moderate` label, `Goal.maintain`
///   label, step-3 confirm button). The step-1 text fields carry no
///   placeholder text, so they are addressed by index in view order:
///   0 first name (left blank on purpose, so the Settings row title
///   stays "Profile"), 1 age, 2 feet, 3 inches, 4 current weight.
///   Step 2 uses the default goal Maintain, so no pace field appears
///   (Maintain has no pace; `ProfileSetupView` stepTwo hides it).
/// - "Which days do you train?", "No", "Start This Program",
///   "Save to Library": `ProgramViews.swift` (first wizard step title,
///   injuries-step buttons, summary finish buttons). The wizard walk
///   relies on code-verified defaults only: the training-days step
///   starts with 6 days selected (`ProgramAnswers` default), the
///   prioritize / emphasis / workout-type steps have defaults and
///   need no selection to continue, the split step auto-selects the
///   recommended split on appear, and the gym step starts on Full Gym
///   with its equipment ticks pre-ticked — so plain Continue taps
///   advance every step until injuries, where "No" is tapped.
/// - "Settings": `DashboardView.swift` gear NavigationLink
///   accessibilityLabel.
/// - "Peloton", "Profile": `SettingsView.swift` settings-row titles.
///   Settings rows are `PlatonCardRow` views driven by an
///   `onTapGesture`, NOT Buttons, so `tapRow` tries a button, then
///   the row's static text, then a coordinate tap on that text.
///   The Peloton row's trailing Toggle is never tapped.
/// - "Not connected": `PelotonDetailView.swift` status card in the
///   not-connected state (only ever waited for, never acted on
///   beyond the screenshot).
/// - "Add a drink": `HydrationView.swift` button opening the pushed
///   "Add Beverage" page.
/// - "Full Breakdown": `NutritionView.swift` hero button opening the
///   pushed breakdown page. (The Nutrition food-search "+" button
///   has no text label in source, so food search is deliberately
///   NOT scripted; see the report.)
/// - "Exercise library": `WorkoutView.swift` button opening the
///   pushed library page.
/// - "Change": `ProgressView.swift` Goal-card button opening the
///   pushed Goal page.
/// - "Done" (keyboard toolbar): `ProfileSetupView.swift` keyboard
///   toolbar button, used only to dismiss the keyboard after typing.
///
/// The dark test uses exactly the launch argument
/// "-platon-force-appearance-dark" from the Worker B contract; that
/// override was verified present in `PlatonApp.swift`
/// (`effectiveColorScheme`) at authoring time.
///
/// Idempotency: XCTest may run the two tests in either order on one
/// simulator, and SwiftData persists between them, so the second run
/// finds setup/wizard already finished. The walk therefore treats
/// both as optional: if first-run setup or the wizard is not
/// presented, it prints a note and continues straight to the tabs.
///
/// Patch 35 (Nov 29, 2026): the Settings rows were dead on device —
/// they appended to a local path array bound to no NavigationStack.
/// They are `NavigationLink(value:)` rows now, so `tapRow`'s
/// button/text taps exercise real pushes in this walk.
///
/// Patch 36 (Nov 29, 2026): whole-app coverage. The light run also
/// walks every Settings detail page, the Hydration goal page, the
/// Nutrition display-settings / Save Meal / Saved meals / Copy
/// Meals pages, the Philosopher page + one answered question, the
/// Progress photo/tape + micro-settings + check-in pages, an
/// expanded schedule day + the live workout + Add activity, one
/// exercise detail, and the four Workout sheets. The dark run
/// keeps the main path only (tabs + Settings + Peloton), to bound
/// runtime. Deliberately NOT covered, with the reason in each
/// case: the food-search "+" buttons carry no label (no stable
/// query exists — tapping by coordinate would be guessing); the
/// day "⋯" menu button is likewise unlabeled; setup step 3's
/// custom-macros view shows two "Use recommended" controls at
/// once (ambiguous query); Mesocycle/DEXA detail pages are
/// captured in their default OFF state (toggles are never
/// flipped by the walk); cycle UI needs a Female profile (the
/// walk uses Male, matching the verified setup path).
final class ScreenshotTests: XCTestCase {

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func testLightScreenshots() {
        let app = XCUIApplication()
        app.launch()
        runScreenshotWalk(app: app, namePrefix: "", capturePushedPages: true)
    }

    func testDarkScreenshots() {
        let app = XCUIApplication()
        app.launchArguments = ["-platon-force-appearance-dark"]
        app.launch()
        runScreenshotWalk(app: app, namePrefix: "dark-", capturePushedPages: false)
    }

    // MARK: - Walk

    private func runScreenshotWalk(
        app: XCUIApplication,
        namePrefix: String,
        capturePushedPages: Bool
    ) {
        // Minimal assertions only: the app launched and the tab bar
        // exists. Everything else is a resilient walk, not a check.
        XCTAssertTrue(app.state == .runningForeground, "App did not reach the running state.")
        XCTAssertTrue(app.tabBars.buttons["Dashboard"].exists, "Dashboard tab button is missing.")
        XCTAssertTrue(app.tabBars.buttons["Hydration"].exists, "Hydration tab button is missing.")
        XCTAssertTrue(app.tabBars.buttons["Nutrition"].exists, "Nutrition tab button is missing.")
        XCTAssertTrue(app.tabBars.buttons["Workout"].exists, "Workout tab button is missing.")
        XCTAssertTrue(app.tabBars.buttons["Progress"].exists, "Progress tab button is missing.")

        dismissAlertIfPresent(app)
        waitPastLaunchScreen(app)
        dismissAlertIfPresent(app)

        completeFirstRunSetupIfPresent(app, namePrefix: namePrefix)
        completeFirstRunWizardIfPresent(app, namePrefix: namePrefix)

        // Tabs, in MainTabView order: 05 Hydration, 06 Nutrition,
        // 07 Dashboard, 08 Workout, 09 Progress.
        captureTab(app, name: "\(namePrefix)05-hydration.png", tab: "Hydration")
        captureTab(app, name: "\(namePrefix)06-nutrition.png", tab: "Nutrition")
        captureTab(app, name: "\(namePrefix)07-dashboard.png", tab: "Dashboard")
        captureTab(app, name: "\(namePrefix)08-workout.png", tab: "Workout")
        captureTab(app, name: "\(namePrefix)09-progress.png", tab: "Progress")

        // Settings (pushed from Dashboard) and the Peloton detail
        // page in its not-connected state: 10 Settings, 11 Peloton.
        _ = tapElement(app, app.tabBars.buttons["Dashboard"], step: "return to Dashboard tab")
        guard tapElement(app, app.buttons["Settings"], step: "open Settings") else {
            print("SCREENSHOT-WALK: Settings unavailable; pushed-page screenshots skipped")
            return
        }
        capture(app, name: "\(namePrefix)10-settings.png")

        if tapRow(app, title: "Peloton", step: "open Peloton detail") {
            // Wait for the not-connected status wording, but never
            // fail if the page renders differently: the screenshot
            // below is the record either way. Never type into the
            // sign-in fields and never tap Connect.
            _ = app.staticTexts["Not connected"].waitForExistence(timeout: 10)
            capture(app, name: "\(namePrefix)11-peloton-detail.png")
            _ = goBack(app, step: "back from Peloton detail")
        } else {
            print("SCREENSHOT-WALK: Peloton detail unavailable")
        }

        guard capturePushedPages else { return }

        // 12: Settings -> Profile pushed page (edit mode, prefilled;
        // nothing is edited here).
        if tapRow(app, title: "Profile", step: "open Profile detail") {
            capture(app, name: "\(namePrefix)12-profile.png")
            _ = goBack(app, step: "back from Profile detail")
        } else {
            print("SCREENSHOT-WALK: Profile detail unavailable")
        }
        _ = exitSettings(app)

        // 13: Hydration -> Add Beverage pushed page.
        _ = tapElement(app, app.tabBars.buttons["Hydration"], step: "Hydration tab for Add Beverage")
        if tapElement(app, app.buttons["Add a drink"], step: "open Add Beverage") {
            capture(app, name: "\(namePrefix)13-add-beverage.png")
            _ = goBack(app, step: "back from Add Beverage")
        } else {
            print("SCREENSHOT-WALK: Add Beverage unavailable")
        }

        // 14: Nutrition -> Full Breakdown pushed page.
        _ = tapElement(app, app.tabBars.buttons["Nutrition"], step: "Nutrition tab for Full Breakdown")
        if tapElement(app, app.buttons["Full Breakdown"], step: "open Full Breakdown") {
            capture(app, name: "\(namePrefix)14-full-breakdown.png")
            _ = goBack(app, step: "back from Full Breakdown")
        } else {
            print("SCREENSHOT-WALK: Full Breakdown unavailable")
        }

        // 15: Workout -> Exercise Library pushed page. Never tap
        // anything that starts a workout.
        _ = tapElement(app, app.tabBars.buttons["Workout"], step: "Workout tab for Exercise Library")
        if tapElement(app, app.buttons["Exercise library"], step: "open Exercise Library") {
            capture(app, name: "\(namePrefix)15-exercise-library.png")
            _ = goBack(app, step: "back from Exercise Library")
        } else {
            print("SCREENSHOT-WALK: Exercise Library unavailable")
        }

        // 16: Progress -> Goal pushed page (via the Goal card's
        // "Change" button). Nothing is changed or saved here.
        _ = tapElement(app, app.tabBars.buttons["Progress"], step: "Progress tab for Goal page")
        if tapElement(app, app.buttons["Change"], step: "open Goal page") {
            capture(app, name: "\(namePrefix)16-goal.png")
            _ = goBack(app, step: "back from Goal page")
        } else {
            print("SCREENSHOT-WALK: Goal page unavailable")
        }

        // 17+: whole-app deep pages (Patch 36, light run only).
        captureDeepPages(app, namePrefix: namePrefix)
    }

    // MARK: - First-run setup (ProfileSetupView sheet)

    private func completeFirstRunSetupIfPresent(_ app: XCUIApplication, namePrefix: String) {
        let maleButton = app.buttons["Male"]
        guard maleButton.waitForExistence(timeout: 10) else {
            print("SCREENSHOT-WALK: first-run setup not presented (profile already set up); continuing")
            return
        }

        capture(app, name: "\(namePrefix)01-setup-step-1.png")
        _ = tapElement(app, maleButton, step: "setup sex Male")
        // Text-field order in stepOne: 0 first name (left blank),
        // 1 age, 2 feet, 3 inches, 4 current weight.
        _ = typeInTextField(app, index: 1, value: "35", step: "setup age")
        _ = typeInTextField(app, index: 2, value: "6", step: "setup height feet")
        _ = typeInTextField(app, index: 3, value: "1", step: "setup height inches")
        _ = typeInTextField(app, index: 4, value: "142", step: "setup current weight")
        _ = tapElement(app, app.buttons["Continue"], step: "setup step 1 Continue")

        // Step 2: goal + pace + activity level. The default goal is
        // already Maintain (no pace field); tap it explicitly, then
        // the verified activity-level option, then Continue.
        guard app.buttons["Moderately active"].waitForExistence(timeout: 10) else {
            print("SCREENSHOT-WALK: setup step 2 unavailable")
            return
        }
        capture(app, name: "\(namePrefix)02-setup-step-2.png")
        _ = tapElement(app, app.buttons["Maintain"], step: "setup goal Maintain")
        _ = tapElement(app, app.buttons["Moderately active"], step: "setup activity level")
        _ = tapElement(app, app.buttons["Continue"], step: "setup step 2 Continue")

        // Step 3: macro recommendation. Confirm the recommendation;
        // "Pick my own" / "Save my macros" are never used.
        guard app.buttons["Use recommended"].waitForExistence(timeout: 10) else {
            print("SCREENSHOT-WALK: setup macros step unavailable")
            return
        }
        capture(app, name: "\(namePrefix)03-macros.png")
        _ = tapElement(app, app.buttons["Use recommended"], step: "setup Use recommended")
    }

    // MARK: - First-run program wizard (ProgramSetupWizardView sheet)

    private func completeFirstRunWizardIfPresent(_ app: XCUIApplication, namePrefix: String) {
        let firstStepTitle = app.staticTexts["Which days do you train?"]
        guard firstStepTitle.waitForExistence(timeout: 10) else {
            print("SCREENSHOT-WALK: first-run wizard not presented (program already exists); continuing")
            return
        }

        capture(app, name: "\(namePrefix)04-wizard.png")

        // Five Continue taps advance training days -> prioritize ->
        // emphasis -> workout type -> split (all Continue-enabled
        // from the code-verified defaults). A failed tap retries on
        // the next iteration because the same Continue is still shown.
        // A screenshot follows every tap, so each wizard step is on
        // record (Patch 36).
        for stepNumber in 2...6 {
            _ = tapElement(app, app.buttons["Continue"], step: "wizard Continue \(stepNumber - 1)")
            capture(app, name: "\(namePrefix)04-wizard-step\(stepNumber).png")
        }
        // Gym step: Continue sits below the equipment checklist, so
        // the tap helper scrolls it into view.
        _ = tapElement(app, app.buttons["Continue"], step: "wizard gym Continue")
        capture(app, name: "\(namePrefix)04-wizard-step7.png")
        // Injuries step: answer "No", then Continue (generates).
        _ = tapElement(app, app.buttons["No"], step: "wizard injuries No")
        _ = tapElement(app, app.buttons["Continue"], step: "wizard injuries Continue")
        capture(app, name: "\(namePrefix)04-wizard-summary.png")

        // Summary step: finish via "Start This Program"; fall back
        // to "Save to Library" (the other verified finish path).
        if tapElement(app, app.buttons["Start This Program"], step: "wizard Start This Program") {
            return
        }
        _ = tapElement(app, app.buttons["Save to Library"], step: "wizard Save to Library fallback")
    }

    // MARK: - Whole-app deep pages (Patch 36, light run only)

    /// Walks every remaining pushed page and sheet: Progress
    /// photo/tape, micro-settings and check-in; the Philosopher
    /// page; every Settings detail page; the Hydration goal page;
    /// Nutrition display-settings and the three copy/save pages;
    /// an expanded schedule day, the live workout and Add
    /// activity; one exercise detail; and the four Workout
    /// sheets (last, so a stuck sheet blocks nothing else).
    /// Nothing is ever saved, toggled, or connected: no Done on
    /// an editor is tapped, no toggle is flipped, no sign-in
    /// field is typed into, and no workout is finished.
    private func captureDeepPages(_ app: XCUIApplication, namePrefix: String) {
        // 17-19: Progress deep pages (already on the Progress tab
        // after step 16).
        if tapRow(app, title: "Progress Photos", step: "open Progress Photos") {
            capture(app, name: "\(namePrefix)17-photo-tape.png")
            _ = goBack(app, step: "back from Progress Photos")
        } else {
            print("SCREENSHOT-WALK: Progress Photos unavailable")
        }
        if tapElement(app, app.buttons["Micro settings"], step: "open Micro settings") {
            capture(app, name: "\(namePrefix)18-micro-settings.png")
            _ = goBack(app, step: "back from Micro settings")
        } else {
            print("SCREENSHOT-WALK: Micro settings unavailable")
        }
        if tapElement(app, app.buttons["Open check-in"], step: "open check-in") {
            capture(app, name: "\(namePrefix)19-check-in.png")
            _ = goBack(app, step: "back from check-in")
        } else if tapElement(app, app.buttons["Enter check-in late"], step: "open late check-in") {
            capture(app, name: "\(namePrefix)19-check-in.png")
            _ = goBack(app, step: "back from late check-in")
        } else {
            print("SCREENSHOT-WALK: check-in page unavailable")
        }

        // 20-21: Philosopher page + one answered question. The
        // Training chip fills the question; Ask runs the local
        // keyword match (no network, no AI).
        _ = tapElement(app, app.tabBars.buttons["Dashboard"], step: "Dashboard tab for Philosopher")
        if tapElement(app, app.buttons["Ask the philosopher"], step: "open Philosopher") {
            capture(app, name: "\(namePrefix)20-philosopher.png")
            _ = tapElement(app, app.buttons["Training"], step: "Philosopher Training chip")
            _ = tapElement(app, app.buttons["Ask"], step: "Philosopher Ask")
            Thread.sleep(forTimeInterval: 0.5)
            capture(app, name: "\(namePrefix)21-philosopher-answer.png")
            _ = goBack(app, step: "back from Philosopher")
        } else {
            print("SCREENSHOT-WALK: Philosopher page unavailable")
        }

        // 22-32: every Settings detail page (Profile and Peloton
        // were already captured as 12 and 11). Toggles are never
        // flipped, so Mesocycle/DEXA render in their OFF state.
        if tapElement(app, app.buttons["Settings"], step: "open Settings for deep pages") {
            captureSettingsDetail(app, fileName: "\(namePrefix)22-appearance.png", title: "Appearance")
            captureSettingsDetail(app, fileName: "\(namePrefix)23-mesocycle.png", title: "Mesocycle")
            captureSettingsDetail(app, fileName: "\(namePrefix)24-dexa.png", title: "DEXA")
            captureSettingsDetail(app, fileName: "\(namePrefix)25-checkin-settings.png", title: "Check-in")
            captureSettingsDetail(app, fileName: "\(namePrefix)26-preferences.png", title: "Preferences")
            captureSettingsDetail(app, fileName: "\(namePrefix)27-nutrition-targets.png", title: "Nutrition targets")
            captureSettingsDetail(app, fileName: "\(namePrefix)28-apple-health.png", title: "Apple Health")
            captureSettingsDetail(app, fileName: "\(namePrefix)29-export.png", title: "Export your data")
            captureSettingsDetail(app, fileName: "\(namePrefix)30-privacy.png", title: "Privacy Policy")
            captureSettingsDetail(app, fileName: "\(namePrefix)31-terms.png", title: "Terms of Service")
            captureSettingsDetail(app, fileName: "\(namePrefix)32-health-disclaimer.png", title: "Health Disclaimer")
            _ = exitSettings(app)
        } else {
            print("SCREENSHOT-WALK: Settings unavailable for deep pages")
        }

        // 33: Hydration goal page. "Save goal" is never tapped.
        _ = tapElement(app, app.tabBars.buttons["Hydration"], step: "Hydration tab for Goal page")
        if tapElement(app, app.buttons["Goal · Edit"], step: "open Hydration goal") {
            capture(app, name: "\(namePrefix)33-hydration-goal.png")
            _ = goBack(app, step: "back from Hydration goal")
        } else {
            print("SCREENSHOT-WALK: Hydration goal page unavailable")
        }

        // 34-37: Nutrition display settings + the three copy/save
        // pages behind the copy popover. The popover is reopened
        // for each page; nothing is copied or saved.
        _ = tapElement(app, app.tabBars.buttons["Nutrition"], step: "Nutrition tab for display settings")
        if tapElement(app, app.buttons["Display settings"], step: "open Display settings") {
            capture(app, name: "\(namePrefix)34-display-settings.png")
            _ = goBack(app, step: "back from Display settings")
        } else {
            print("SCREENSHOT-WALK: Display settings unavailable")
        }
        let copyPages: [(String, String)] = [
            ("\(namePrefix)35-save-meal.png", "Save Meal"),
            ("\(namePrefix)36-saved-meals.png", "Saved meals"),
            ("\(namePrefix)37-copy-meals.png", "Copy Meals"),
        ]
        for (fileName, popoverButton) in copyPages {
            if tapElement(app, app.buttons["Copy meals or save meal"], step: "open copy popover"),
               tapElement(app, app.buttons[popoverButton], step: "open \(popoverButton)") {
                capture(app, name: fileName)
                _ = goBack(app, step: "back from \(popoverButton)")
            } else {
                print("SCREENSHOT-WALK: \(popoverButton) page unavailable")
            }
        }

        // 38-39: expanded schedule day, live workout, Add activity.
        // Opening the live workout enters no data, so Cancel
        // dismisses it with no discard alert and nothing is saved.
        _ = tapElement(app, app.tabBars.buttons["Workout"], step: "Workout tab for schedule day")
        if expandFirstScheduleDay(app) {
            if tapElement(app, app.buttons["Open workout"], step: "open live workout") {
                capture(app, name: "\(namePrefix)38-live-workout.png")
                _ = tapElement(app, app.buttons["Cancel"], step: "Cancel live workout")
            } else {
                print("SCREENSHOT-WALK: Open workout unavailable (rest day or no workout); trying Add activity")
            }
            if !addActivityVisible(app) {
                _ = expandFirstScheduleDay(app)
            }
            if tapElement(app, app.buttons["Add activity"], step: "open Add activity") {
                capture(app, name: "\(namePrefix)39-add-activity.png")
                _ = goBack(app, step: "back from Add activity")
            } else {
                print("SCREENSHOT-WALK: Add activity unavailable")
            }
        }

        // 40: one exercise detail, via the library search. The
        // name is read verbatim from the bundled exercises.json
        // first entry, not guessed.
        if tapElement(app, app.buttons["Exercise library"], step: "open Exercise Library for detail") {
            if app.textFields.count > 0 {
                let field = app.textFields.element(boundBy: 0)
                if waitForHittable(field, timeout: 5) {
                    field.tap()
                    field.typeText("Barbell Bench Press")
                    let returnKey = app.keyboards.buttons["return"]
                    if returnKey.waitForExistence(timeout: 2) {
                        returnKey.tap()
                    }
                }
            }
            if tapElement(app, app.staticTexts["Barbell Bench Press (flat)"], step: "open exercise detail") {
                capture(app, name: "\(namePrefix)40-exercise-detail.png")
                _ = goBack(app, step: "back from exercise detail")
            } else {
                print("SCREENSHOT-WALK: exercise detail unavailable")
            }
            _ = goBack(app, step: "back from Exercise Library")
        } else {
            print("SCREENSHOT-WALK: Exercise Library unavailable for detail")
        }

        // 41-44: the four Workout sheets, last so a sheet that
        // will not dismiss blocks nothing else.
        let sheets: [(String, String)] = [
            ("\(namePrefix)41-programs-sheet.png", "Programs"),
            ("\(namePrefix)42-reviews-sheet.png", "Progress reviews"),
            ("\(namePrefix)43-evolves-sheet.png", "How your plan evolves"),
            ("\(namePrefix)44-accessory-sheet.png", "Accessory workouts"),
        ]
        for (fileName, sheetButton) in sheets {
            if tapElement(app, app.buttons[sheetButton], step: "open \(sheetButton) sheet") {
                capture(app, name: fileName)
                dismissSheet(app, step: "dismiss \(sheetButton) sheet")
            } else {
                print("SCREENSHOT-WALK: \(sheetButton) sheet unavailable")
            }
        }
    }

    /// One Settings detail page: open by row title, capture, go
    /// back. Never flips a toggle or taps a Done/Save control.
    private func captureSettingsDetail(_ app: XCUIApplication, fileName: String, title: String) {
        if tapRow(app, title: title, step: "open \(title) detail") {
            capture(app, name: fileName)
            _ = goBack(app, step: "back from \(title) detail")
        } else {
            print("SCREENSHOT-WALK: \(title) detail unavailable")
        }
    }

    /// Expands the first schedule day: the day header is a button
    /// whose text reads "Weekday, Month Day" (see `WorkoutView`).
    /// Returns false when no header is found after bounded
    /// scrolling. Tapping a header toggles it, so callers check
    /// for the expanded actions before calling this twice.
    private func expandFirstScheduleDay(_ app: XCUIApplication) -> Bool {
        let weekdays = ["Monday,", "Tuesday,", "Wednesday,", "Thursday,", "Friday,", "Saturday,", "Sunday,"]
        for _ in 0..<4 {
            for text in app.staticTexts.allElementsBoundByIndex {
                if weekdays.contains(where: { text.label.hasPrefix($0) }), text.isHittable {
                    text.tap()
                    return true
                }
            }
            app.swipeUp()
        }
        print("SCREENSHOT-WALK: no schedule day header found")
        return false
    }

    /// Whether the expanded day's "Add activity" action is
    /// currently visible and hittable.
    private func addActivityVisible(_ app: XCUIApplication) -> Bool {
        let button = app.buttons["Add activity"]
        return button.waitForExistence(timeout: 3) && button.isHittable
    }

    /// Dismisses a sheet via Done, then Cancel, then a swipe down.
    /// Never taps anything that would save or apply.
    private func dismissSheet(_ app: XCUIApplication, step: String) {
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 2), done.isHittable {
            done.tap()
            return
        }
        let cancel = app.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 2), cancel.isHittable {
            cancel.tap()
            return
        }
        app.swipeDown()
        print("SCREENSHOT-WALK: \(step) dismissed via swipe (no Done/Cancel found)")
    }

    // MARK: - Helpers (all resilient: print and continue, never throw)

    /// Attaches a screenshot with a stable sequential name and a
    /// `.keepAlways` lifetime. Never throws.
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func captureTab(_ app: XCUIApplication, name: String, tab: String) {
        _ = tapElement(app, app.tabBars.buttons[tab], step: "tab \(tab)")
        capture(app, name: name)
    }

    private func waitForHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        guard element.waitForExistence(timeout: timeout) else { return false }
        if element.isHittable { return true }
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: element
        )
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Taps an element once hittable, scrolling the enclosing
    /// ScrollView a bounded number of times first if needed (the
    /// wizard gym step's Continue sits below a long checklist).
    /// Returns false — and prints — instead of failing the test.
    @discardableResult
    private func tapElement(_ app: XCUIApplication, _ element: XCUIElement, step: String) -> Bool {
        if waitForHittable(element, timeout: 5) {
            element.tap()
            return true
        }
        for _ in 0..<4 {
            app.swipeUp()
            if waitForHittable(element, timeout: 2) {
                element.tap()
                return true
            }
        }
        print("SCREENSHOT-WALK: \(step) unavailable")
        return false
    }

    /// Taps a Settings row. Rows are `PlatonCardRow` views with an
    /// `onTapGesture`, not Buttons, so a button lookup is tried
    /// first, then the row's static text, then a coordinate tap on
    /// that text (the row's leading area, away from any trailing
    /// Toggle). The row title is verified in `SettingsView.swift`.
    @discardableResult
    private func tapRow(_ app: XCUIApplication, title: String, step: String) -> Bool {
        let button = app.buttons[title]
        if waitForHittable(button, timeout: 3) {
            button.tap()
            return true
        }
        let text = app.staticTexts[title]
        if waitForHittable(text, timeout: 3) {
            text.tap()
            return true
        }
        for _ in 0..<4 {
            app.swipeUp()
            if waitForHittable(text, timeout: 2) {
                text.tap()
                return true
            }
            if waitForHittable(button, timeout: 1) {
                button.tap()
                return true
            }
        }
        if text.exists {
            text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return true
        }
        print("SCREENSHOT-WALK: \(step) unavailable")
        return false
    }

    @discardableResult
    private func typeInTextField(
        _ app: XCUIApplication,
        index: Int,
        value: String,
        step: String
    ) -> Bool {
        guard app.textFields.count > index else {
            print("SCREENSHOT-WALK: \(step) unavailable (only \(app.textFields.count) text fields)")
            return false
        }
        let field = app.textFields.element(boundBy: index)
        guard waitForHittable(field, timeout: 5) else {
            print("SCREENSHOT-WALK: \(step) unavailable")
            return false
        }
        field.tap()
        field.typeText(value)
        dismissKeyboardIfPresent(app)
        return true
    }

    /// Dismisses the keyboard via the setup sheet's keyboard-toolbar
    /// "Done" button (`ProfileSetupView.swift`). Only called right
    /// after typing in setup, so no other "Done" button is in play.
    private func dismissKeyboardIfPresent(_ app: XCUIApplication) {
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 1), done.isHittable {
            done.tap()
        }
    }

    /// Pops one pushed page via the navigation bar's leading button
    /// (the system back chevron), falling back to a "Back" button.
    /// On pages whose leading toolbar control is Done/Cancel
    /// (Exercise Library, Goal picker) that control also returns to
    /// the tab root, which is the same outcome this walk needs.
    @discardableResult
    private func goBack(_ app: XCUIApplication, step: String) -> Bool {
        let bar = app.navigationBars.firstMatch
        if bar.waitForExistence(timeout: 3), bar.buttons.count > 0 {
            let back = bar.buttons.element(boundBy: 0)
            if waitForHittable(back, timeout: 2) {
                back.tap()
                return true
            }
        }
        let backButton = app.buttons["Back"]
        if backButton.waitForExistence(timeout: 2) {
            backButton.tap()
            return true
        }
        print("SCREENSHOT-WALK: \(step) unavailable")
        return false
    }

    /// Leaves the Settings list for the Dashboard: the Settings
    /// toolbar "Done" button first, else the navigation back button.
    @discardableResult
    private func exitSettings(_ app: XCUIApplication) -> Bool {
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 3), done.isHittable {
            done.tap()
            return true
        }
        return goBack(app, step: "exit Settings")
    }

    /// Dismisses a system alert without ever granting a permission:
    /// only "Don't Allow", "Not Now", or "Cancel" are ever tapped.
    /// Never taps "Allow", "OK", or "Save".
    private func dismissAlertIfPresent(_ app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        guard alert.waitForExistence(timeout: 2) else { return }
        for label in ["Don't Allow", "Not Now", "Cancel"] {
            let button = alert.buttons[label]
            if button.exists {
                button.tap()
                return
            }
        }
        print("SCREENSHOT-WALK: system alert present with no dismiss button tapped")
    }

    /// Waits out the ~1.2s launch overlay (tap-to-skip) by polling
    /// for a hittable first-run control or tab button. One centre
    /// tap skips the overlay only if neither is hittable after
    /// ~1.5s (i.e. the overlay is still covering the UI); the
    /// polling uses short waits, not a long sleep.
    private func waitPastLaunchScreen(_ app: XCUIApplication) {
        let start = Date()
        var didSkipTap = false
        while Date().timeIntervalSince(start) < 6 {
            if app.buttons["Male"].isHittable || app.tabBars.buttons["Dashboard"].isHittable {
                return
            }
            if !didSkipTap, Date().timeIntervalSince(start) > 1.5 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                didSkipTap = true
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }
}
