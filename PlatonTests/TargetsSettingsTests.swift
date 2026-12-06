import XCTest

@testable import Platon

// MARK: - Targets / Settings (Patch 20)
//
// No runnable pure-logic tests are included in this file, on
// purpose. The Patch 20 changes in SettingsView, DashboardView,
// and ProfileSetupView are view-bound SwiftUI state logic:
//
// - The Settings "Recommendation" card now calls
//   `PlatonTargets.recommendationCalorieCenter(profile:weightLbs:)` and
//   `PlatonTargets.recommendationMacroTargets(profile:weightLbs:)`.
//   Those helpers take a `Profile` (@Model / SwiftData) plus the
//   weigh-in-derived weight, and are added by another Patch 20
//   worker in Design.swift; testing them here would require
//   constructing @Model objects, which this file
//   deliberately does not do (pure-logic tests only, per the
//   Patch 20 brief).
// - The Nutrition override `canSave` / `save()` matrix, the
//   profile-setup validation bounds (age 1-120, height 24-96 in,
//   weight 50-600 lb stored), the pace clamp message, the
//   Dashboard cardio-by-day grouping, the past-DEXA presentation,
//   and the cycle first-log entry point all live inside SwiftUI
//   Views as private computed properties and @State. They are
//   not reachable from a unit test without instantiating the
//   views and their SwiftData @Query state, which no Swift
//   toolchain on this box can execute (CI is the gate).
// - The Logic underneath is already covered by LogicTests.swift
//   (77 tests, never executed locally): `daysUntil` returns
//   negatives for past dates by design (Dashboard presentation
//   handles that, DEXALogic is unchanged), `blendedTDEE` falls
//   back to picker-only when measured activity is nil, and
//   `measuredActivityCalories` requires >= 7 active days.
//
// Verification for these items is therefore device / CI review:
// tap the exact flows on a phone (override save with no weight
// and all four fields entered; blank Age on edit keeping the
// stored age; negative age/weight blocked with inline errors;
// pace > 2.0 showing the clamp message; past DEXA date showing
// overdue wording; Female + cycle tracking on + no CycleState
// showing the Cycle entry row), and confirm CI compiles once
// the `recommendation*` helpers land in Design.swift.
//
// This empty test case exists so the file compiles as part of
// the PlatonTests target and the reasoning above travels with
// the tree instead of living only in a handoff report.

final class TargetsSettingsTests: XCTestCase {}
