import Foundation
import SwiftData
import XCTest

@testable import Platon

// MARK: - Fresh-install / data-restoration audit (Patch 24, Worker F)
//
// AUDIT CONCLUSION (code inspection of the whole tree, see the
// handoff report for the full grep inventory): NO data-restoration
// path exists that could survive an app delete. There is no
// CloudKit / NSPersistentCloudKitContainer, no iCloud entitlement,
// no App Groups / shared container / suiteName in app code, no
// keychain persistence of profile data, no seed/sample/demo user
// data, and no restore-from-backup logic. The SwiftData store is
// the default local store (`ModelConfiguration` with no URL and
// no cloud options, PlatonApp.swift), and every `UserDefaults` /
// `@AppStorage` key uses the standard store, which lives inside
// the app container and is deleted with the app. The ONLY insert
// that runs on launch is `ensureProfile`, which inserts a blank
// `Profile()` (no personal values) when none exists.
//
// Consequence, stated plainly: a delete + reinstall cannot
// reference old data. Any 145-type value seen in a fresh session
// must have been entered in that session (typed in setup, or a
// value already present in that same session's stored profile
// from that session's earlier steps) — or supplied by the web
// build's own defaults, which native cannot control. The
// stored-profile-persists explanation does NOT apply to the
// user's process (he deletes the app before every install) and
// must not be repeated for fresh installs.
//
// RECONCILIATION BOUNDARY: the blank-keeps-stored mechanism
// (Worker D's finding) can only explain stale values WITHIN one
// install lifetime (edit mode, same install). It cannot explain
// a value in a fresh install. ProfileSetupView's Patch 24
// validation additionally requires every field in both modes,
// superseding the earlier blank-keeps-stored rule; see that
// file's validation comment.
//
// Covered here (all reachable without UI):
// - `Profile()` defaults are personal-nil/empty; the non-nil
//   defaults are app settings (goal, pace, activity level,
//   units, hydration goal, mesocycle percentages), not personal
//   data, and they cannot produce targets on their own.
// - `ensureProfile` in a fresh in-memory store creates exactly
//   one blank profile and inserts nothing else; called again
//   with the existing profile it returns that profile unchanged
//   (the within-install behaviour only).
// - A brand-new store holds zero records of every user-data
//   type, so the Dashboard empty-state predicate holds and the
//   streak over its logged days is 0.
// - A blank profile yields no TDEE / calorie / macro targets
//   (every `PlatonTargets` helper returns nil), satisfies the
//   Settings "Not set up yet" predicate and the Dashboard
//   first-run-offer predicate, and blank setup drafts resolve
//   to no recommendation (there is no stored-profile fallback
//   in `SetupRecommendation.resolve` at all).
//
// NOT covered here (view-bound; verify by tapping the exact
// flows on a phone after a delete + reinstall): that the
// first-run setup sheet renders with empty fields, that the
// Settings row visibly reads "Not set up yet", that every tab
// renders its empty state, and that the Dashboard streak badge
// shows 0. The unit tests below assert the exact predicates
// those views read, with the view call sites named in comments.
//
// ASSISTANT-CHOSEN DECISIONS (flagged): (1) This class is
// `@MainActor` and constructs a real in-memory `ModelContainer`.
// No prior test file did either — TargetsSettingsTests
// deliberately avoided constructing @Model objects — so there
// was no existing pattern to follow for in-memory containers;
// the schema below mirrors PlatonApp.swift's schema exactly.
// (2) Test dates reuse the LogicTests noon-America/New_York
// Gregorian convention under a distinct helper name to avoid
// colliding with that file's private helper. No Swift toolchain
// exists on this Linux box, so these tests were written but
// never run; CI is the gate, as with the other test files.
// Pickup: project.yml lists the PlatonTests target sources as
// the whole `PlatonTests` folder, so this file is picked up
// automatically by XcodeGen.

@MainActor
final class Patch24FreshInstallTests: XCTestCase {

    /// An empty in-memory store with exactly PlatonApp.swift's
    /// schema. In-memory only: nothing written here can reach
    /// disk, matching the fresh-install question (a store that
    /// starts with no records at all).
    private func makeEmptyContainer() throws -> ModelContainer {
        let schema = Schema([
            Profile.self,
            WeighIn.self,
            FoodEntry.self,
            FavoriteFood.self,
            CustomFood.self,
            SavedMeal.self,
            Recipe.self,
            WorkoutSession.self,
            ActivityLog.self,
            HydrationEntry.self,
            CustomDrink.self,
            CycleState.self,
            ProgressPhotoSet.self,
            CheckInRecord.self,
            TrainingProgram.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func fetchCount<T: PersistentModel>(of type: T.Type, in context: ModelContext) throws -> Int {
        try context.fetch(FetchDescriptor<T>()).count
    }

    private func freshInstallDate(year: Int, month: Int, day: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? calendar.timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        components.minute = 0
        guard let date = calendar.date(from: components) else {
            throw FreshInstallTestError.invalidComponents
        }
        return date
    }

    // MARK: - Profile() defaults: personal-nil/empty

    func testBlankProfileDefaultsArePersonalNilOrEmpty() {
        // Hand-stated expectation: a freshly constructed Profile
        // carries NO personal values. Every field a user types in
        // setup (name, sex, age, height, weight, DEXA date, custom
        // macros) starts blank or nil, so no 145-type value can
        // come from the default itself.
        let profile = Profile()
        XCTAssertEqual(profile.firstName, "")
        XCTAssertNil(profile.sex)
        XCTAssertNil(profile.ageYears)
        XCTAssertNil(profile.heightInches)
        XCTAssertNil(profile.weightLbs)
        XCTAssertNil(profile.dexaDate)
        XCTAssertNil(profile.mesocycleStartDate)
        XCTAssertNil(profile.customCalorieCenter)
        XCTAssertNil(profile.customProteinTop)
        XCTAssertNil(profile.customCarbsTop)
        XCTAssertNil(profile.customFatTop)
        XCTAssertNil(profile.mesocycleDeloadExtensionWeeks)
        XCTAssertFalse(profile.dexaEnabled)
        XCTAssertFalse(profile.mesocycleEnabled)
        XCTAssertFalse(profile.healthSyncEnabled)
        XCTAssertFalse(profile.cycleTrackingEnabled)
        XCTAssertFalse(profile.cycleDiscreetMode)
    }

    func testBlankProfileSettingsDefaultsAreAppDefaultsNotPersonalData() {
        // The non-nil defaults are app settings, not restored user
        // data: goal, pace, activity level, units, hydration goal,
        // and mesocycle percentages. Asserted here so a future
        // edit that smuggles a personal value into a default is
        // caught. None of these can produce a macro number on its
        // own: see testBlankProfileYieldsNoTargets.
        let profile = Profile()
        XCTAssertEqual(profile.goal, .maintain)
        XCTAssertEqual(profile.paceLbsPerWeek, 0.5)
        XCTAssertEqual(profile.activityLevel, .moderate)
        XCTAssertEqual(profile.unitsWeight, .pounds)
        XCTAssertEqual(profile.unitsLength, .inches)
        XCTAssertEqual(profile.unitsDistance, .miles)
        XCTAssertEqual(profile.weekStart, .monday)
        XCTAssertEqual(profile.checkInWeekday, 1)
        XCTAssertEqual(profile.hydrationGoalOz, 128)
        XCTAssertEqual(profile.mesocycleHardWeeks, 5)
        XCTAssertEqual(profile.mesocycleDeloadRepsPct, 0.60)
        XCTAssertEqual(profile.mesocycleDeloadSetsPct, 0.67)
        XCTAssertEqual(profile.mesocycleDeloadWeightPct, 1.0)
    }

    // MARK: - Blank profile yields no targets

    func testBlankProfileYieldsNoTargets() {
        // PlatonTargets guards on sex/age/height/weight (Design.swift):
        // a blank profile must yield nil everywhere, never a
        // computed 145-type recommendation. The custom-macro path
        // cannot fire either: all four custom fields are nil.
        let profile = Profile()
        XCTAssertNil(PlatonTargets.tdee(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertNil(PlatonTargets.calorieCenter(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertNil(PlatonTargets.macroTargets(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertNil(PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: profile.weightLbs))
        XCTAssertNil(PlatonTargets.recommendationMacroTargets(profile: profile, weightLbs: profile.weightLbs))
    }

    func testBlankProfileSatisfiesNotSetUpYetAndFirstRunPredicates() {
        // The exact predicates the views read (asserted here;
        // rendering itself is a device check):
        // - SettingsView: `(profile.sex == nil && profile.ageYears == nil)`
        //   -> subtitle "Not set up yet".
        // - DashboardView onAppear: `profile.sex == nil && profile.firstName.isEmpty`
        //   -> first-run setup is offered once.
        let profile = Profile()
        XCTAssertTrue(profile.sex == nil && profile.ageYears == nil)
        XCTAssertTrue(profile.sex == nil && profile.firstName.isEmpty)
    }

    // MARK: - Empty store: nothing seeded, ensureProfile inserts one blank profile

    func testBrandNewStoreHoldsZeroRecordsOfEveryType() throws {
        // Before ensureProfile runs, a fresh store holds zero of
        // every user-data type — including zero Profiles. The
        // Dashboard empty-state predicate (weighIns, foodEntries,
        // sessions, activities, hydrationEntries all empty) holds
        // on this store.
        let container = try makeEmptyContainer()
        let context = container.mainContext
        XCTAssertEqual(try fetchCount(of: Profile.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: WeighIn.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: FoodEntry.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: FavoriteFood.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CustomFood.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: SavedMeal.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: Recipe.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: WorkoutSession.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: ActivityLog.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: HydrationEntry.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CustomDrink.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CycleState.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: ProgressPhotoSet.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CheckInRecord.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: TrainingProgram.self, in: context), 0)
    }

    func testEnsureProfileCreatesExactlyOneBlankProfileAndNothingElse() throws {
        // The only launch-time insert (MainTabView onAppear ->
        // ensureProfile, Design.swift): one blank Profile, and no
        // weigh-in, food, workout, hydration, program, or any
        // other record. Calling it again with the existing profile
        // creates no second profile.
        let container = try makeEmptyContainer()
        let context = container.mainContext
        let created = ensureProfile(in: context, existing: [])
        XCTAssertEqual(created.firstName, "")
        XCTAssertNil(created.sex)
        XCTAssertNil(created.ageYears)
        XCTAssertNil(created.heightInches)
        XCTAssertNil(created.weightLbs)
        XCTAssertNil(created.customCalorieCenter)
        XCTAssertNil(created.customProteinTop)
        XCTAssertNil(created.customCarbsTop)
        XCTAssertNil(created.customFatTop)

        let profiles = try context.fetch(FetchDescriptor<Profile>())
        XCTAssertEqual(profiles.count, 1)
        XCTAssertEqual(profiles.first?.persistentModelID, created.persistentModelID)
        XCTAssertEqual(try fetchCount(of: WeighIn.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: FoodEntry.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: WorkoutSession.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: ActivityLog.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: HydrationEntry.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: TrainingProgram.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CycleState.self, in: context), 0)
        XCTAssertEqual(try fetchCount(of: CheckInRecord.self, in: context), 0)

        let again = ensureProfile(in: context, existing: profiles)
        XCTAssertEqual(again.persistentModelID, created.persistentModelID)
        XCTAssertEqual(try fetchCount(of: Profile.self, in: context), 1)
    }

    func testEnsureProfileReturnsExistingProfileUnchangedWithinOneInstall() throws {
        // WITHIN-INSTALL boundary only: when a profile already
        // exists in this install's store (values entered earlier
        // in the same session), ensureProfile returns it untouched
        // and never reseeds or overwrites it. This is the only
        // scope in which a stored value can reappear — it cannot
        // cross a delete + reinstall, where the store starts empty
        // (see testBrandNewStoreHoldsZeroRecordsOfEveryType).
        let container = try makeEmptyContainer()
        let context = container.mainContext
        let stored = Profile(firstName: "Test", sex: .male, ageYears: 35, heightInches: 73, weightLbs: 142)
        context.insert(stored)
        try context.save()

        let existing = try context.fetch(FetchDescriptor<Profile>())
        XCTAssertEqual(existing.count, 1)
        let returned = ensureProfile(in: context, existing: existing)
        XCTAssertEqual(returned.persistentModelID, stored.persistentModelID)
        XCTAssertEqual(returned.firstName, "Test")
        XCTAssertEqual(returned.sex, .male)
        XCTAssertEqual(returned.ageYears, 35)
        XCTAssertEqual(returned.heightInches, 73)
        XCTAssertEqual(returned.weightLbs, 142)
        XCTAssertEqual(try fetchCount(of: Profile.self, in: context), 1)
    }

    // MARK: - Streak over an empty store is 0

    func testStreakOverEmptyStoreIsZero() throws {
        // Dashboard builds loggedDays from the weigh-in, food, and
        // session queries (DashboardView streak property); all
        // three are empty in a fresh store, so the streak is 0.
        // The pure-function empty-set cases pin the same result.
        let today = try freshInstallDate(year: 2026, month: 11, day: 29)
        XCTAssertEqual(currentStreak(loggedDays: [], today: today), 0)
        XCTAssertEqual(bestStreak(loggedDays: []), 0)

        let container = try makeEmptyContainer()
        let context = container.mainContext
        let weighIns = try context.fetch(FetchDescriptor<WeighIn>())
        let foodEntries = try context.fetch(FetchDescriptor<FoodEntry>())
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let loggedDays = Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart))
        XCTAssertTrue(loggedDays.isEmpty)
        XCTAssertEqual(currentStreak(loggedDays: loggedDays, today: today), 0)
    }

    // MARK: - Blank setup drafts resolve to no recommendation

    func testBlankDraftsResolveToNoRecommendation() {
        // SetupRecommendation.resolve takes ONLY the entered draft
        // texts — there is no stored-profile input to the function
        // at all — so blank drafts resolve to nil instead of
        // reusing any old value, and a 145-type recommendation
        // cannot be produced without typed drafts in the session.
        // (Single-field blank cases are covered exhaustively in
        // Patch24SetupTests; this pins the all-blank fresh-install
        // starting state and the weight-only partial state.)
        XCTAssertNil(SetupRecommendation.resolve(
            sex: nil,
            ageText: "",
            feetText: "",
            inchesText: "",
            heightCmText: "",
            weightText: "",
            goal: .maintain,
            paceText: "0.5",
            activityLevel: nil,
            useMetricLength: false,
            unitsWeight: .pounds
        ))
        XCTAssertNil(SetupRecommendation.resolve(
            sex: nil,
            ageText: "",
            feetText: "",
            inchesText: "",
            heightCmText: "",
            weightText: "145",
            goal: .loseFat,
            paceText: "1.0",
            activityLevel: nil,
            useMetricLength: false,
            unitsWeight: .pounds
        ))
    }
}

private enum FreshInstallTestError: Error {
    case invalidComponents
}
