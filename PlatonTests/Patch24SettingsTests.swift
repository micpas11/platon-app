import XCTest

@testable import Platon

// MARK: - Patch 24: shared Mesocycle detail + beverage Quick picks
//
// Pure-logic tests only (no SwiftData store, no views): the commit
// semantics and template presets behind MesocycleDetailView, and
// the favorite-drink name helpers behind the beverage picker's
// Quick picks section. View wiring (pushes, draft editing, Done
// pop) is device / CI review: no Swift toolchain exists locally.

final class Patch24SettingsTests: XCTestCase {

    // MARK: - Mesocycle presets (standing defaults, unchanged)

    func testStandingPresetIsTheDocumentedDefaults() {
        XCTAssertEqual(mesocycleStandingPreset.hardWeeks, 5)
        XCTAssertEqual(mesocycleStandingPreset.deloadWeightPct, 1.0, accuracy: 0.0001)
        XCTAssertEqual(mesocycleStandingPreset.deloadRepsPct, 0.60, accuracy: 0.0001)
        XCTAssertEqual(mesocycleStandingPreset.deloadSetsPct, 0.67, accuracy: 0.0001)
    }

    func testEveryTemplateReturnsTheStandingPreset() {
        // FLAGGED (see mesocyclePreset(for:) in Mesocycle.swift):
        // no per-template values exist in the native code and the
        // web preset values were unverified, so every template
        // currently resets the draft to the standing defaults.
        // This test pins that placeholder behaviour so a future
        // real template system must change it deliberately.
        for template in MesocycleTemplate.allCases {
            XCTAssertEqual(mesocyclePreset(for: template), mesocycleStandingPreset, "\(template) must return the standing preset until verified values exist")
        }
    }

    func testTemplateLabelsMatchTheWebChips() {
        XCTAssertEqual(MesocycleTemplate.hypertrophy.label, "Hypertrophy")
        XCTAssertEqual(MesocycleTemplate.strength.label, "Strength")
        XCTAssertEqual(MesocycleTemplate.cut.label, "Cut")
    }

    func testDeloadRepChipOptionsAreSixtySeventyEighty() {
        XCTAssertEqual(mesocycleDeloadRepChipOptions, [0.60, 0.70, 0.80])
        // Every chip sits inside the stored deload-reps range the
        // old steppers used (0.40...1.00), so a chip tap can never
        // write an out-of-range value.
        for option in mesocycleDeloadRepChipOptions {
            XCTAssertTrue((0.40...1.00).contains(option))
        }
    }

    // MARK: - Mesocycle committed start date

    func testDisabledCommitKeepsStoredStartDate() {
        let stored = Date(timeIntervalSince1970: 1_700_000_000)
        let draft = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            mesocycleCommittedStartDate(enabled: false, storedStartDate: stored, draftStartDate: draft),
            stored
        )
    }

    func testDisabledCommitWithNoStoredStartStoresNothing() {
        let draft = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(mesocycleCommittedStartDate(enabled: false, storedStartDate: nil, draftStartDate: draft))
    }

    func testEnabledCommitStoresDraftDateAtStartOfDay() {
        let calendar = Calendar(identifier: .gregorian)
        // Draft at 15:30: the stored date is normalised to
        // start-of-day, so what was shown is what is stored.
        let draft = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15, minute: 30))!
        let stored = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let expected = calendar.startOfDay(for: draft)
        XCTAssertEqual(
            mesocycleCommittedStartDate(enabled: true, storedStartDate: stored, draftStartDate: draft),
            expected
        )
    }

    func testEnabledCommitWithNoStoredStartStoresDraftDayStart() {
        let calendar = Calendar(identifier: .gregorian)
        let draft = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 9))!
        XCTAssertEqual(
            mesocycleCommittedStartDate(enabled: true, storedStartDate: nil, draftStartDate: draft),
            calendar.startOfDay(for: draft)
        )
    }

    // MARK: - Favorite drink names (Quick picks)

    func testDecodeEmptyAndMalformedFavoriteLists() {
        XCTAssertEqual(decodeFavoriteDrinkNames("[]"), [])
        XCTAssertEqual(decodeFavoriteDrinkNames(""), [])
        XCTAssertEqual(decodeFavoriteDrinkNames("not json"), [])
        XCTAssertEqual(decodeFavoriteDrinkNames("[\"Water\", \"\", \"Coffee\"]"), ["Water", "Coffee"])
    }

    func testFavoriteEncodeDecodeRoundTrip() {
        let names = ["Water", "Black Coffee", "Protein Shake"]
        XCTAssertEqual(decodeFavoriteDrinkNames(encodeFavoriteDrinkNames(names)), names)
        XCTAssertEqual(decodeFavoriteDrinkNames(encodeFavoriteDrinkNames([])), [])
    }

    func testToggleFavoriteDrinkNameAddsOnceAndRemoves() {
        XCTAssertEqual(toggleFavoriteDrinkName([], name: "Water"), ["Water"])
        XCTAssertEqual(toggleFavoriteDrinkName(["Water"], name: "Water"), [])
        XCTAssertEqual(toggleFavoriteDrinkName(["Water", "Coffee"], name: "Coffee"), ["Water"])
        // Adding an already-favorited name is a no-op (toggle
        // removes it instead of duplicating it).
        XCTAssertEqual(toggleFavoriteDrinkName(["Water"], name: "Coffee"), ["Water", "Coffee"])
    }

    func testMigrateFavoriteDrinkNameAcrossRename() {
        // Starred old name: the star moves to the new name.
        XCTAssertEqual(migrateFavoriteDrinkName(["Water with Ice", "Coffee"], from: "Water with Ice", to: "Water"), ["Coffee", "Water"])
        // Unstarred old name: nothing changes.
        XCTAssertEqual(migrateFavoriteDrinkName(["Coffee"], from: "Water with Ice", to: "Water"), ["Coffee"])
        // Rename onto an already-starred name: starred exactly once.
        XCTAssertEqual(migrateFavoriteDrinkName(["Water", "Coffee"], from: "Coffee", to: "Water"), ["Water"])
        // Same-name save: no-op.
        XCTAssertEqual(migrateFavoriteDrinkName(["Water"], from: "Water", to: "Water"), ["Water"])
        // Case-only rename migrates (the store is case-sensitive).
        XCTAssertEqual(migrateFavoriteDrinkName(["Water"], from: "Water", to: "water"), ["water"])
    }

    func testMigrateFavoriteDrinkNameIsIdempotentAcrossTwoWriters() {
        // Patch 91.17: the migration runs twice for one rename
        // (the edit form's fallback write, then the parent
        // handler's authoritative write). The second run must
        // be a no-op — the star stays exactly once, and the old
        // name stays gone.
        let once = migrateFavoriteDrinkName(["Water with Ice", "Coffee"], from: "Water with Ice", to: "Water")
        XCTAssertEqual(once, ["Coffee", "Water"])
        XCTAssertEqual(migrateFavoriteDrinkName(once, from: "Water with Ice", to: "Water"), ["Coffee", "Water"])
    }
}
