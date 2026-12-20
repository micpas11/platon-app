import Foundation
import XCTest

@testable import Platon

// MARK: - Patch 31: Peloton behaviour tests
//
// Pure, testable behaviour only: discipline/status mapping,
// the timestamp-skip predicate, the average_summaries tier,
// the lenient/rate rules' mapping surface, Peloton display
// labels, CSV Peloton columns, the toggle-gate predicate,
// sync-summary wording, and the sign-in/sync error wording.
// Deliberately NOT covered here (no live call, no Keychain
// storage, no SwiftData container, no SwiftUI rendering):
// - Network paging itself (fetchWorkouts), token refresh,
//   and Keychain storage: the URLSession/Keychain paths are
//   unmocked here, as in the Patch 29 file. CI is the gate.
// - Whether the Peloton detail page's cards actually hide
//   when the toggle is off: that is view code, verified by
//   inspection and on device. What IS tested is the gate
//   predicate both entry points check
//   (disabledMessage(pelotonEnabled:)).
// - fetchWorkout enrichment: per-item network call, with
//   failure swallowed in the view. Not exercised here.
// No Swift toolchain exists on this Linux box, so these
// tests were written but never run; CI is the gate, as with
// the other test files.

private func patch31PelotonDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
}

private func patch31WorkoutJSON(
    id: String = "fixture-p31-1",
    status: String? = "COMPLETE",
    discipline: String? = "cycling",
    rideDiscipline: String? = nil,
    timestamps: String = "\"start_time\": 1589642537, \"end_time\": 1589644337,"
) -> String {
    let statusJSON = status.map { "\"status\": \"\($0)\"," } ?? ""
    let disciplineJSON = discipline.map { "\"fitness_discipline\": \"\($0)\"," } ?? ""
    let rideDisciplineJSON = rideDiscipline.map { "\"fitness_discipline\": \"\($0)\"," } ?? ""
    return """
    {
      "id": "\(id)",
      \(timestamps)
      \(statusJSON)
      \(disciplineJSON)
      "ride": { "title": "30 min Power Zone Endurance Ride", "duration": 1800, \(rideDisciplineJSON) "instructor_id": "fixture-instructor-1" },
      "instructor_name": "Matt Wilpers"
    }
    """
}

// MARK: - Discipline mapping (SH-2)

final class PelotonDisciplineMappingTests: XCTestCase {

    func testCyclingDisciplinesMapToBike() {
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "cycling"), .bike)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "Cycling"), .bike)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "indoor_cycling"), .bike)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "ride"), .bike)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "bike"), .bike)
    }

    func testAllOtherDisciplinesMapToOtherCardio() {
        for discipline in ["strength", "walking", "running", "yoga", "meditation", "stretching", "rowing", "bootcamp", "cardio", "treadmill"] {
            XCTAssertEqual(
                PelotonImportedRide.activityKind(forDiscipline: discipline),
                .otherCardio,
                "Expected .otherCardio for discipline \(discipline)"
            )
        }
    }

    func testMissingOrBlankDisciplineMapsToOtherCardio() {
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: nil), .otherCardio)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: ""), .otherCardio)
        XCTAssertEqual(PelotonImportedRide.activityKind(forDiscipline: "   "), .otherCardio)
    }

    func testWorkoutLevelDisciplineWinsOverRideDiscipline() throws {
        let workout = try patch31PelotonDecoder().decode(
            PelotonWorkout.self,
            from: Data(patch31WorkoutJSON(discipline: "strength", rideDiscipline: "cycling").utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertEqual(ride.activityKind, .otherCardio)
    }

    func testRideDisciplineIsUsedWhenWorkoutDisciplineIsAbsent() throws {
        let workout = try patch31PelotonDecoder().decode(
            PelotonWorkout.self,
            from: Data(patch31WorkoutJSON(discipline: nil, rideDiscipline: "cycling").utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertEqual(ride.activityKind, .bike)
    }

    func testNonBikeWorkoutKeepsTitleAndInstructorInCustomText() throws {
        let workout = try patch31PelotonDecoder().decode(
            PelotonWorkout.self,
            from: Data(patch31WorkoutJSON(discipline: "strength").utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertEqual(ride.activityKind, .otherCardio)
        XCTAssertTrue(ride.customText?.contains("30 min Power Zone Endurance Ride") ?? false)
        XCTAssertTrue(ride.customText?.contains("Matt Wilpers") ?? false)
    }
}

// MARK: - Status and timestamp skip rules (SH-2 / SN-2b)

final class PelotonSkipRuleTests: XCTestCase {

    func testOnlyCompleteStatusIsImportable() {
        XCTAssertTrue(PelotonImportedRide.hasCompleteStatus("COMPLETE"))
        XCTAssertTrue(PelotonImportedRide.hasCompleteStatus("complete"))
        XCTAssertTrue(PelotonImportedRide.hasCompleteStatus(" Complete "))
        XCTAssertFalse(PelotonImportedRide.hasCompleteStatus("IN_PROGRESS"))
        XCTAssertFalse(PelotonImportedRide.hasCompleteStatus("COMPLETED"))
        XCTAssertFalse(PelotonImportedRide.hasCompleteStatus(""))
        XCTAssertFalse(PelotonImportedRide.hasCompleteStatus(nil))
    }

    func testNonCompleteWorkoutIsFlaggedForSkipping() throws {
        let workout = try patch31PelotonDecoder().decode(
            PelotonWorkout.self,
            from: Data(patch31WorkoutJSON(status: "IN_PROGRESS").utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertEqual(ride.status, "IN_PROGRESS")
        XCTAssertFalse(PelotonImportedRide.hasCompleteStatus(ride.status))
    }

    func testWorkoutWithStartTimeHasTimestamp() throws {
        let workout = try patch31PelotonDecoder().decode(
            PelotonWorkout.self,
            from: Data(patch31WorkoutJSON().utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertTrue(ride.hasTimestamp)
        XCTAssertEqual(ride.date, Date(timeIntervalSince1970: 1_589_642_537))
    }

    func testWorkoutWithOnlyCreatedHasTimestamp() throws {
        let json = """
        {
          "id": "fixture-p31-created",
          "created": 1589642476,
          "status": "COMPLETE",
          "fitness_discipline": "cycling"
        }
        """
        let workout = try patch31PelotonDecoder().decode(PelotonWorkout.self, from: Data(json.utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        XCTAssertTrue(ride.hasTimestamp)
        XCTAssertEqual(ride.date, Date(timeIntervalSince1970: 1_589_642_476))
    }

    func testTimestampLessWorkoutIsFlaggedForSkipping() throws {
        let json = """
        {
          "id": "fixture-p31-no-time",
          "status": "COMPLETE",
          "fitness_discipline": "cycling",
          "ride": { "title": "30 min Ride", "duration": 1800 }
        }
        """
        let workout = try patch31PelotonDecoder().decode(PelotonWorkout.self, from: Data(json.utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: nil)
        // The placeholder date exists only so the value type
        // can be built; hasTimestamp false is what the sync
        // loop checks, and it must skip this workout rather
        // than store it on the placeholder day.
        XCTAssertFalse(ride.hasTimestamp)
    }
}

// MARK: - average_summaries precedence (SM-8)

final class PelotonAverageSummariesPrecedenceTests: XCTestCase {

    private func metricsJSON(
        series: String? = nil,
        averageSummaries: String? = nil
    ) -> String {
        var parts: [String] = ["\"duration\": 1800"]
        if let series { parts.append("\"metrics\": \(series)") }
        if let averageSummaries { parts.append("\"average_summaries\": \(averageSummaries)") }
        return "{ \(parts.joined(separator: ", ")) }"
    }

    private func averageSummariesJSON(output: Double) -> String {
        """
        [{ "slug": "output", "display_name": "Avg Output", "display_unit": "watts", "value": \(output) }]
        """
    }

    func testOverallSummaryBeatsAverageSummaries() throws {
        let workoutJSON = """
        {
          "id": "fixture-p31-precedence-1",
          "start_time": 1589642537,
          "status": "COMPLETE",
          "fitness_discipline": "cycling",
          "overall_summary": { "avg_power": 200.0 },
          "ride": { "title": "Ride", "duration": 1800 }
        }
        """
        let workout = try patch31PelotonDecoder().decode(PelotonWorkout.self, from: Data(workoutJSON.utf8))
        let metrics = try patch31PelotonDecoder().decode(
            PelotonMetrics.self,
            from: Data(metricsJSON(averageSummaries: averageSummariesJSON(output: 150.0)).utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: metrics)
        XCTAssertEqual(ride.avgWatts ?? 0, 200.0, accuracy: 0.001)
    }

    func testMetricsSeriesBeatsAverageSummaries() throws {
        let workoutJSON = """
        {
          "id": "fixture-p31-precedence-2",
          "start_time": 1589642537,
          "status": "COMPLETE",
          "fitness_discipline": "cycling",
          "ride": { "title": "Ride", "duration": 1800 }
        }
        """
        let series = """
        [{ "slug": "output", "average_value": 180.0, "max_value": 260.0, "values": [180.0] }]
        """
        let workout = try patch31PelotonDecoder().decode(PelotonWorkout.self, from: Data(workoutJSON.utf8))
        let metrics = try patch31PelotonDecoder().decode(
            PelotonMetrics.self,
            from: Data(metricsJSON(series: series, averageSummaries: averageSummariesJSON(output: 150.0)).utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: metrics)
        XCTAssertEqual(ride.avgWatts ?? 0, 180.0, accuracy: 0.001)
        XCTAssertEqual(ride.maxWatts ?? 0, 260.0, accuracy: 0.001)
    }

    func testAverageSummariesUsedWhenNoHigherTierHasTheValue() throws {
        let workoutJSON = """
        {
          "id": "fixture-p31-precedence-3",
          "start_time": 1589642537,
          "status": "COMPLETE",
          "fitness_discipline": "cycling",
          "ride": { "title": "Ride", "duration": 1800 }
        }
        """
        let workout = try patch31PelotonDecoder().decode(PelotonWorkout.self, from: Data(workoutJSON.utf8))
        let metrics = try patch31PelotonDecoder().decode(
            PelotonMetrics.self,
            from: Data(metricsJSON(averageSummaries: averageSummariesJSON(output: 150.0)).utf8))
        let ride = PelotonImportedRide(workout: workout, metrics: metrics)
        XCTAssertEqual(ride.avgWatts ?? 0, 150.0, accuracy: 0.001)
        XCTAssertNil(ride.maxWatts)
    }
}

// MARK: - Display labels (SH-3 / SN-2c)

final class PelotonDisplayLabelTests: XCTestCase {

    private func pelotonLog(
        kind: ActivityKind,
        customText: String?,
        avgWatts: Double? = nil,
        avgCadence: Double? = nil,
        avgHR: Double? = nil,
        totalWorkKJ: Double? = nil
    ) -> ActivityLog {
        ActivityLog(
            kind: kind,
            customText: customText,
            avgWatts: avgWatts,
            avgHR: avgHR,
            source: "Peloton",
            pelotonWorkoutId: "fixture-p31-display-1",
            avgCadence: avgCadence,
            totalWorkKJ: totalWorkKJ
        )
    }

    func testPelotonBikeLabelShowsTitleAndMetrics() {
        let log = pelotonLog(
            kind: .bike,
            customText: "30 min Power Zone Endurance Ride — Matt Wilpers",
            avgWatts: 201.5,
            avgCadence: 88.0,
            avgHR: 138.5,
            totalWorkKJ: 350.0
        )
        let label = log.displayLabel
        XCTAssertTrue(label.contains("30 min Power Zone Endurance Ride — Matt Wilpers"))
        XCTAssertTrue(label.contains("W"))
        XCTAssertTrue(label.contains("rpm"))
        XCTAssertTrue(label.contains("bpm"))
        XCTAssertTrue(label.contains("kJ"))
    }

    func testPelotonOtherCardioLabelShowsTitleAndMetrics() {
        let log = pelotonLog(
            kind: .otherCardio,
            customText: "30 min Strength — Jess Sims",
            avgWatts: 120.0,
            totalWorkKJ: 100.0
        )
        XCTAssertTrue(log.displayLabel.contains("30 min Strength — Jess Sims"))
        XCTAssertTrue(log.displayLabel.contains("kJ"))
    }

    func testPelotonLabelFallsBackToPelotonRideAtDisplayTimeOnly() {
        let nilText = pelotonLog(kind: .bike, customText: nil)
        XCTAssertNil(nilText.customText)
        XCTAssertEqual(nilText.displayLabel, "Peloton ride")

        let blankText = pelotonLog(kind: .bike, customText: "   ")
        XCTAssertEqual(blankText.displayLabel, "Peloton ride")
    }

    func testPelotonLabelWithNoMetricsIsJustTheTitle() {
        let log = pelotonLog(kind: .bike, customText: "20 min Low Impact Ride")
        XCTAssertEqual(log.displayLabel, "20 min Low Impact Ride")
    }

    func testPelotonMetricsSummaryPrefersAveragesAndFallsBackToMaxima() {
        let log = ActivityLog(
            kind: .bike,
            customText: "Ride",
            source: "Peloton",
            maxWatts: 310.0,
            avgCadence: 88.0,
            maxHR: 171.0
        )
        let summary = log.pelotonMetricsSummary ?? ""
        XCTAssertTrue(summary.contains("max"))
        XCTAssertTrue(summary.contains("avg"))
        XCTAssertFalse(summary.contains("kJ"))
    }

    func testNonPelotonBikeLabelIsUnchanged() {
        let log = ActivityLog(kind: .bike, customText: "My custom bike label", avgWatts: 200.0, source: nil)
        XCTAssertEqual(log.displayLabel, "Bike")
        XCTAssertNil(log.pelotonMetricsSummary)
    }

    func testNonPelotonOtherCardioLabelHasNoMetricsSuffix() {
        let log = ActivityLog(
            kind: .otherCardio,
            customText: "Soccer game",
            avgWatts: 200.0,
            avgHR: 150.0,
            source: nil,
            totalWorkKJ: 300.0
        )
        XCTAssertEqual(log.displayLabel, "Soccer game")
    }
}

// MARK: - CSV Peloton columns (SH-3)

final class PelotonCSVExportTests: XCTestCase {

    func testActivitiesCSVCarriesPelotonColumns() {
        let log = ActivityLog(
            date: Date(timeIntervalSince1970: 1_589_642_537),
            kind: .bike,
            customText: "30 min Power Zone Endurance Ride — Matt Wilpers",
            durationMinutes: 30.0,
            calories: 512.5,
            distance: 11.4,
            distanceUnit: "mi",
            avgWatts: 201.5,
            avgHR: 138.5,
            source: "Peloton",
            pelotonWorkoutId: "fixture-csv-1",
            maxWatts: 310.0,
            avgCadence: 88.0,
            maxCadence: 130.0,
            maxHR: 171.0,
            avgResistance: 49.0,
            maxResistance: 62.0,
            totalWorkKJ: 350.0
        )
        let csv = CSVExportService.activitiesCSV([log])
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        let header = lines[0]
        for column in ["source", "peloton_workout_id", "max_watts", "avg_cadence", "max_cadence", "max_hr", "avg_resistance", "resistance", "max_resistance", "total_work_kj"] {
            XCTAssertTrue(header.contains(column), "Header missing \(column)")
        }
        let row = lines[1]
        XCTAssertTrue(row.contains("Peloton"))
        XCTAssertTrue(row.contains("fixture-csv-1"))
        XCTAssertTrue(row.contains("310.0"))
        XCTAssertTrue(row.contains("88.0"))
        XCTAssertTrue(row.contains("350.0"))
        XCTAssertEqual(header.components(separatedBy: ",").count, row.components(separatedBy: ",").count)
    }

    func testActivitiesCSVLeavesPelotonColumnsEmptyForOtherActivities() {
        let log = ActivityLog(kind: .bike, customText: nil, source: nil)
        let csv = CSVExportService.activitiesCSV([log])
        let lines = csv.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        let fields = lines[1].components(separatedBy: ",")
        XCTAssertEqual(fields.count, 22)
        // Trailing Peloton columns (indices 12...21) are empty.
        for index in 12..<fields.count {
            XCTAssertTrue(fields[index].isEmpty, "Expected empty Peloton column at index \(index)")
        }
    }
}

// MARK: - Toggle gate, sync summary, error wording (SH-1 / SM-7 / UM-34/35/36)

final class PelotonGatingAndWordingTests: XCTestCase {

    func testDisabledMessageIsNilWhenEnabledAndSetWhenOff() {
        XCTAssertNil(PelotonDetailView.disabledMessage(pelotonEnabled: true))
        let message = PelotonDetailView.disabledMessage(pelotonEnabled: false)
        XCTAssertNotNil(message)
        XCTAssertTrue(message?.contains("turned off") ?? false)
    }

    func testSyncSummaryCountsAndPlurals() {
        XCTAssertEqual(
            PelotonDetailView.syncSummaryText(
                importedCount: 1,
                skippedIncompleteCount: 0,
                skippedWithoutDatesCount: 0,
                stoppedEarly: false,
                fetchedCount: 1
            ),
            "Synced 1 new workout"
        )
        XCTAssertEqual(
            PelotonDetailView.syncSummaryText(
                importedCount: 2,
                skippedIncompleteCount: 0,
                skippedWithoutDatesCount: 0,
                stoppedEarly: false,
                fetchedCount: 2
            ),
            "Synced 2 new workouts"
        )
        XCTAssertEqual(
            PelotonDetailView.syncSummaryText(
                importedCount: 0,
                skippedIncompleteCount: 0,
                skippedWithoutDatesCount: 0,
                stoppedEarly: false,
                fetchedCount: 0
            ),
            "No new workouts"
        )
    }

    func testSyncSummaryIncludesSkipCountsAndMostRecentWording() {
        let summary = PelotonDetailView.syncSummaryText(
            importedCount: 2,
            skippedIncompleteCount: 1,
            skippedWithoutDatesCount: 2,
            stoppedEarly: true,
            fetchedCount: 5
        )
        XCTAssertTrue(summary.contains("Synced 2 new workouts"))
        XCTAssertTrue(summary.contains("skipped 1 incomplete workout"))
        XCTAssertTrue(summary.contains("skipped 2 workouts without dates"))
        XCTAssertTrue(summary.contains("showing the 5 most recent"))
    }

    func testSignInAuthMessagePointsAtEmailAndPassword() {
        let message = PelotonDetailView.messageForSignInError(PelotonError.auth)
        XCTAssertTrue(message.contains("email and password"))
    }

    func testSyncAuthMessageIsDistinctAndDoesNotBlameThePassword() {
        let message = PelotonDetailView.messageForSyncError(PelotonError.auth)
        XCTAssertTrue(message.contains("expired"))
        XCTAssertFalse(message.contains("email and password"))
        XCTAssertNotEqual(message, PelotonDetailView.messageForSignInError(PelotonError.auth))
    }

    func testServerAndDecodingMessagesAreDistinct() {
        let server = PelotonDetailView.messageForSyncError(PelotonError.server)
        let decoding = PelotonDetailView.messageForSyncError(PelotonError.decoding)
        XCTAssertNotEqual(server, decoding)
        XCTAssertTrue(server.contains("returned an error"))
        XCTAssertTrue(decoding.contains("could not be read"))
        XCTAssertNotEqual(server, PelotonDetailView.messageForSyncError(PelotonError.network))
    }

    func testNetworkMessageIsTheReachabilityMessage() {
        let message = PelotonDetailView.messageForSyncError(PelotonError.network)
        XCTAssertTrue(message.contains("Could not reach Peloton"))
    }

    func testUnknownErrorFallsBackToReachabilityMessage() {
        struct UnknownError: Error {}
        XCTAssertTrue(PelotonDetailView.messageForSyncError(UnknownError()).contains("check your connection"))
    }
}

// MARK: - Paging cap and Keychain error strings (SM-7 / SN-2f)

final class PelotonPagingAndKeychainTests: XCTestCase {

    func testWorkoutFetchShapeAndPageCap() {
        XCTAssertGreaterThan(PelotonService.maxWorkoutPages, 0)
        XCTAssertEqual(PelotonService.maxWorkoutPages, 20)
        let fetch = PelotonService.WorkoutFetch(workouts: [], stoppedEarly: true)
        XCTAssertTrue(fetch.workouts.isEmpty)
        XCTAssertTrue(fetch.stoppedEarly)
    }

    func testKeychainErrorStringsDoNotLeakOSStatusNumbers() {
        let save = PelotonKeychainError.saveFailed(-25300)
        XCTAssertEqual(save.errorDescription, "Could not save the Peloton sign-in.")
        XCTAssertFalse(save.errorDescription?.contains("-25300") ?? true)
        let load = PelotonKeychainError.loadFailed(-25300)
        XCTAssertEqual(load.errorDescription, "Could not read the Peloton sign-in.")
        XCTAssertFalse(load.errorDescription?.contains("-25300") ?? true)
    }
}
