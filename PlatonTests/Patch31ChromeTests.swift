import XCTest

@testable import Platon

// MARK: - Patch 31: chrome / uniformity helpers
//
// Pure-logic tests only (no SwiftData store, no views): the swipe
// reveal arithmetic behind the rewritten `SwipeableRow`, the
// shared fluid-ounce constant, the cycle gate inside
// `CycleTrackingView`, and the draft fingerprint behind the
// step-3 re-seed. View wiring (backgrounds, clearance, toolbar
// chrome, discard alerts) is device / CI review: no Swift
// toolchain exists locally.

final class Patch31ChromeTests: XCTestCase {

    // MARK: - SwipeableRow reveal arithmetic (UH-2)

    func testClosedRowRevealsNothingWithoutDrag() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: false, dragTranslation: 0, actionsWidth: 152), 0)
    }

    func testClosedRowRevealsWithLeftDrag() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: false, dragTranslation: -76, actionsWidth: 152), 76)
    }

    func testClosedRowRevealedWidthIsCappedAtActionsWidth() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: false, dragTranslation: -500, actionsWidth: 152), 152)
    }

    func testClosedRowRightDragRevealsNothing() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: false, dragTranslation: 40, actionsWidth: 152), 0)
    }

    func testOpenRowStaysFullyRevealedWithoutDrag() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: true, dragTranslation: 0, actionsWidth: 152), 152)
    }

    func testOpenRowClosesWithRightDrag() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: true, dragTranslation: 76, actionsWidth: 152), 76)
        XCTAssertEqual(swipeableRevealedWidth(isOpen: true, dragTranslation: 500, actionsWidth: 152), 0)
    }

    func testOpenRowLeftDragStaysCapped() {
        XCTAssertEqual(swipeableRevealedWidth(isOpen: true, dragTranslation: -50, actionsWidth: 152), 152)
    }

    // MARK: - Shared conversion constant (UN-3)

    func testMlPerFluidOunceIsTheDocumentedConstant() {
        XCTAssertEqual(PlatonConversion.mlPerFluidOunce, 29.5735, accuracy: 0.0001)
    }

    func testMlPerFluidOunceMatchesTheLogicConversion() {
        XCTAssertEqual(ozToMl(1), PlatonConversion.mlPerFluidOunce, accuracy: 0.0001)
        XCTAssertEqual(mlPerVolumeUnit("fl oz") ?? 0, PlatonConversion.mlPerFluidOunce, accuracy: 0.0001)
    }

    // MARK: - Cycle defensive gate (UM-28)

    func testCycleTrackingVisibleOnlyForFemale() {
        XCTAssertTrue(cycleTrackingVisible(sex: .female))
        XCTAssertFalse(cycleTrackingVisible(sex: .male))
        XCTAssertFalse(cycleTrackingVisible(sex: nil))
    }

    // MARK: - Draft fingerprint (SM-2)

    private func fingerprint(
        weightText: String = "142",
        sex: Sex? = .male,
        goal: Goal = .loseFat,
        paceText: String = "0.5",
        activityLevel: ActivityLevel? = .active
    ) -> String {
        setupDraftFingerprint(
            sex: sex,
            ageText: "35",
            feetText: "6",
            inchesText: "1",
            heightCmText: "",
            weightText: weightText,
            goal: goal,
            paceText: paceText,
            activityLevel: activityLevel
        )
    }

    func testIdenticalDraftsShareAFingerprint() {
        XCTAssertEqual(fingerprint(), fingerprint())
    }

    func testChangedWeightChangesTheFingerprint() {
        XCTAssertNotEqual(fingerprint(weightText: "142"), fingerprint(weightText: "143"))
    }

    func testChangedSexGoalPaceOrActivityChangesTheFingerprint() {
        XCTAssertNotEqual(fingerprint(), fingerprint(sex: .female))
        XCTAssertNotEqual(fingerprint(), fingerprint(goal: .maintain))
        XCTAssertNotEqual(fingerprint(), fingerprint(paceText: "1.0"))
        XCTAssertNotEqual(fingerprint(), fingerprint(activityLevel: .sedentary))
        XCTAssertNotEqual(fingerprint(), fingerprint(activityLevel: nil))
    }

    func testWhitespaceOnlyDifferencesDoNotChangeTheFingerprint() {
        let plain = fingerprint(weightText: "142")
        let padded = setupDraftFingerprint(
            sex: .male,
            ageText: " 35 ",
            feetText: "6",
            inchesText: "1",
            heightCmText: "",
            weightText: " 142 ",
            goal: .loseFat,
            paceText: "0.5",
            activityLevel: .active
        )
        XCTAssertEqual(plain, padded)
    }
}
