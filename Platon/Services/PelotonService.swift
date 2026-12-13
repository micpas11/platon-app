import Foundation

// MARK: - Peloton unofficial / internal API
//
// This service talks to Peloton's unofficial/internal API, as
// reverse-engineered by the pylotoncycle Python library
// (justmedude/pylotoncycle, HEAD commit 54feb131, read
// 2026-11-29). Peloton does not document or support this API:
// it may change without notice, and every failure surfaces
// honestly through `PelotonError` instead of inventing data.
//
// Verified against pylotoncycle source (`pylotoncycle.py`,
// `AutoRefreshingSession.py`, `parser.py` at that commit):
// - Base URL: https://api.onepeloton.com
//   (`PylotonCycle.base_url`).
// - Token URL: https://auth.onepeloton.com/oauth/token
//   (`PylotonCycle.__init__` default `token_url`).
// - OAuth password grant: POST the token URL with a JSON body
//   {grant_type: "password", client_id, scope:
//   "offline_access openid", username, password}. The response
//   must carry `access_token` and `id_token`
//   (`_parse_token_response`); `refresh_token` and
//   `expires_in` are read when present.
// - Refresh grant: POST the token URL with a JSON body
//   {grant_type: "refresh_token", client_id, refresh_token,
//   redirect_uri}. On a non-200 refresh response pylotoncycle
//   falls back to the password grant; this client cannot do
//   that (the password is never stored), so a failed refresh
//   is an auth failure and the user signs in again.
// - Refresh is otherwise reactive, not proactive:
//   `AutoRefreshingSession` retries once after a 401. This
//   client does the same, plus a proactive refresh when a
//   stored expiry says the token is expired or about to be.
// - `GET /api/me` returns the user object (`id`, `username`,
//   `total_workouts`); `PylotonCycle.__init__` calls it
//   immediately after constructing the session.
// - `GET /api/user/{user_id}/workouts?sort_by=-created&page=N
//   &limit=100`, paged 100 at a time from `resp["data"]`
//   (`GetWorkoutList`). No `joins` parameter is sent.
// - `GET /api/workout/{workout_id}` returns one workout
//   (`GetWorkoutById`), including its embedded `ride`.
// - `GET /api/workout/{workout_id}/performance_graph
//   ?every_n=50` returns the metrics payload
//   (`GetWorkoutMetricsById`, default frequency 50). Cycling
//   payloads carry `duration`, `segment_list`, `metrics`
//   (entries with `slug` + `values`), and
//   `seconds_since_pedaling_start`; outdoor payloads carry
//   `location_data` + `segment_list` (`ParseMetricsData`).
// - Workout list items carry `overall_summary` with
//   `avg_/max_` power, cadence, heart rate, resistance,
//   speed, `calories`, `distance`, and `total_work`, plus
//   `start_time`/`end_time` epoch seconds, `status`,
//   `fitness_discipline`, `device_type`, `instructor_name`,
//   and an embedded `ride` (`title`, `duration`,
//   `instructor_id`) — see the payload example in
//   pylotoncycle's README.
//
// UNSETTLED (not settled by the pylotoncycle source; flagged
// rather than invented):
// - Expiry: pylotoncycle parses no `expires_in` / expiry at
//   all. Whether the token response carries `expires_in`, and
//   its unit, is unverified; when absent, `refreshIfNeeded()`
//   is a no-op and refresh happens only on a 401.
// - Refresh-token rotation: whether a refresh response
//   returns a new `refresh_token` is unverified. When it
//   does, the new one is stored; when it does not, the
//   previous one is kept (as pylotoncycle's `_refresh_access_
//   token` keeps it in `last_auth`).
// - Distance/speed units: the README example (10.19 distance
//   at 20.39 avg speed over 30 minutes) is consistent with
//   miles/mph for that account, but no unit field was found
//   in the source. Patch 206 (F212): the client now reads a
//   unit when the payload carries one (`distance_unit` on
//   the workout/summary, or the distance series'
//   `display_unit`) and normalizes it to "mi"/"km"/"m";
//   when none is present `PelotonImportedRide.distanceUnit`
//   stays nil = unit unknown, and callers must not assume
//   miles (the old `?? "mi"` at the import site is the bug
//   F212 names; removing it is the view worker's half).
// - Performance-graph metric slugs other than "output", and
//   `average_summaries` slugs, were not settled by the
//   source (the parser only uses `slug` + `values`). The
//   averages fallback below uses, in order,
//   `overall_summary`, then the `metrics` series
//   (`average_value`/`max_value` by slug), then
//   `average_summaries` (`value` by slug, averages only —
//   it carries no maxima), and never derives a value from
//   the `values` arrays.
// - Whether Peloton still accepts the password grant with
//   pylotoncycle's default client id, and whether
//   Cloudflare/bot checks block non-browser clients, could
//   not be verified without a live call (none was made).
//   A rejection surfaces as `.auth` / `.server`, honestly.
//
// ASSISTANT-CHOICE DECISIONS (flagged for the parent agent):
// - The default `client_id` and `redirect_uri` are copied
//   verbatim from pylotoncycle's defaults. The client id is
//   a public OAuth client identifier embedded in that open
//   library, not a secret; there is no client secret.
// - Every API request sends `Peloton-Platform: web` and a
//   `Platon/1.0` User-Agent. pylotoncycle's OAuth session
//   sends neither on most calls; the header is required by
//   some newer first-party endpoints and the User-Agent
//   follows this codebase's OpenFoodFactsService pattern.
// - `id_token` is decoded when present but not required and
//   not stored: pylotoncycle requires it, but nothing in
//   this client uses it, and requiring it would fail
//   sign-in outright if Peloton ever omits it.

/// The only Peloton failure kinds. Exactly four cases, with
/// no associated values: `PelotonDetailView`'s
/// `message(for:syncContext:)` switches over them
/// exhaustively, so adding a case here without updating that
/// switch breaks the build. Map new failure modes onto these
/// four instead.
enum PelotonError: Error, LocalizedError {
    /// Wrong credentials, expired/rejected tokens, or a
    /// token payload that cannot be used.
    case auth
    /// The device could not reach Peloton at all
    /// (transport failure).
    case network
    /// Peloton answered with a non-2xx, non-auth HTTP status.
    case server
    /// Peloton answered, but the payload did not match the
    /// expected shape.
    case decoding

    var errorDescription: String? {
        switch self {
        case .auth:
            return "Peloton sign-in failed."
        case .network:
            return "Could not reach Peloton."
        case .server:
            return "Peloton returned an error."
        case .decoding:
            return "Peloton returned a response that could not be read."
        }
    }
}

// MARK: - Payloads

/// One workout from `GET /api/user/{id}/workouts` or
/// `GET /api/workout/{id}`. Every field except `id` is
/// optional: list items and single-workout responses do not
/// carry identical keys, and a missing field must decode as
/// nil, never fail the whole list.
///
/// UNSETTLED (SN-2h — live call settles; decoding shapes are
/// deliberately not changed): `id` is assumed to be a
/// `String`, and `start_time` / `created` / `created_at`
/// are assumed to be epoch-second `Double`s. A numeric id or
/// ISO-8601 timestamp strings would fail decoding of that
/// item (the list decode is lenient, so one such item is
/// skipped rather than failing the whole sync — and counted
/// in the sync message, Patch 155 / F119).
struct PelotonWorkout: Decodable {
    var id: String
    var startTime: Double?
    var endTime: Double?
    var created: Double?
    var createdAt: Double?
    var status: String?
    var fitnessDiscipline: String?
    var deviceType: String?
    var name: String?
    var title: String?
    var totalWork: Double?
    var instructorName: String?
    var ride: PelotonRide?
    var overallSummary: PelotonWorkoutSummary?
    /// Patch 206 (F212): distance unit when the payload
    /// carries one (`distance_unit`); nil when absent — the
    /// unit is then unknown, never assumed. Optional with a
    /// nil default in decoding: missing key decodes nil.
    var distanceUnit: String? = nil

    /// The workout's start as a Date, when any timestamp is
    /// present (Patch 206, F160): list items expose this so
    /// sync can de-dupe / gate by id and date BEFORE fetching
    /// enrichment or metrics for a workout.
    var startDate: Date? {
        if let startTime { return Date(timeIntervalSince1970: startTime) }
        if let created { return Date(timeIntervalSince1970: created) }
        if let createdAt { return Date(timeIntervalSince1970: createdAt) }
        return nil
    }
}

/// The class (`ride`) embedded in a workout.
struct PelotonRide: Decodable {
    var id: String?
    var title: String?
    var duration: Double?
    var instructorId: String?
    var instructor: PelotonInstructor?
    var fitnessDiscipline: String?
}

struct PelotonInstructor: Decodable {
    var name: String?
}

/// The `overall_summary` of a workout: Peloton's own
/// reported averages, maxima, calories, distance, and
/// total work. Instantaneous fields (`power`, `cadence`,
/// `heart_rate`, …) are deliberately not decoded: the
/// README example shows them as 0.0 sentinels.
struct PelotonWorkoutSummary: Decodable {
    var avgCadence: Double?
    var avgHeartRate: Double?
    var avgPower: Double?
    var avgResistance: Double?
    var avgSpeed: Double?
    var calories: Double?
    var distance: Double?
    var maxCadence: Double?
    var maxHeartRate: Double?
    var maxPower: Double?
    var maxResistance: Double?
    var maxSpeed: Double?
    var totalWork: Double?
    /// Patch 206 (F212): `distance_unit` when present.
    var distanceUnit: String? = nil
}

struct PelotonWorkoutListResponse: Decodable {
    var data: [PelotonWorkout]
    /// List items that failed to decode and were skipped by
    /// the lenient decode (Patch 155, F119): a malformed
    /// item — for example a numeric `id` or an ISO-string
    /// timestamp — is dropped before the sync ever sees it,
    /// so without this count it appears in none of the sync
    /// totals. `fetchWorkouts` sums it across pages into
    /// `WorkoutFetch.skippedMalformedCount`, and the sync
    /// message reports it, so every list item is accounted
    /// for. A missing `data` key still fails the decode, as
    /// before.
    var skippedMalformedCount: Int

    // Lenient item decode, mirroring FoodDatabase's
    // LenientFoodItem pattern: one malformed list item (for
    // example one missing `id`) decodes to nil and is
    // skipped, instead of failing the whole page. A missing
    // `data` key still fails the decode, as before.
    private enum CodingKeys: String, CodingKey {
        case data
    }

    private struct LenientWorkout: Decodable {
        let workout: PelotonWorkout?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            workout = try? container.decode(PelotonWorkout.self)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lenient = try container.decode([LenientWorkout].self, forKey: .data)
        data = lenient.compactMap(\.workout)
        skippedMalformedCount = lenient.count - data.count
    }
}

struct PelotonMeResponse: Decodable {
    var id: String
    var username: String?
    /// Decoded but never read: `fetchWorkouts` pages until a
    /// short/empty page ends the list instead of trusting a
    /// server count (SN-2i). Kept so the `/api/me` shape
    /// stays faithful to the payload.
    var totalWorkouts: Int?
}

struct PelotonTokenResponse: Decodable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var expiresIn: Double?
    var tokenType: String?
}

/// The `performance_graph` payload, per `ParseMetricsData`:
/// cycling payloads use `metrics` /
/// `seconds_since_pedaling_start` / `segment_list`; outdoor
/// payloads use `location_data` / `segment_list`. All fields
/// are optional so either shape decodes; a payload of an
/// unsupported shape decodes to mostly-nil metrics rather
/// than failing the sync, and the mapping then yields nils.
struct PelotonMetrics: Decodable {
    var duration: Double?
    var segmentList: [PelotonSegment]?
    var metrics: [PelotonMetricSeries]?
    var secondsSincePedalingStart: [Double]?
    var averageSummaries: [PelotonAverageSummary]?
    var locationData: [PelotonLocationData]?
}

struct PelotonSegment: Decodable {
    var id: String?
    var name: String?
    var startTimeOffset: Double?
    var length: Double?
    var metricsType: String?
}

struct PelotonMetricSeries: Decodable {
    var slug: String?
    var displayName: String?
    var displayUnit: String?
    var averageValue: Double?
    var maxValue: Double?
    var values: [Double]?
}

struct PelotonAverageSummary: Decodable {
    var slug: String?
    var displayName: String?
    var displayUnit: String?
    var value: Double?
}

struct PelotonLocationData: Decodable {
    var segmentId: String?
    var coordinates: [PelotonCoordinate]?
}

/// GPS coordinates are decoded only for their offset, to
/// preserve the payload shape; latitude/longitude are not
/// read or stored by this client.
struct PelotonCoordinate: Decodable {
    var secondsOffsetFromStart: Double?
}

// MARK: - Mapped ride

/// A Peloton workout reduced to the fields the app imports.
/// Pure value type: built only from a `PelotonWorkout` and
/// its metrics, with no I/O. Fields absent from the payload
/// stay nil — never zero, never invented — except `date`,
/// which must be a `Date` for `ActivityLog` and falls back
/// through start/created timestamps to "now" only as a
/// placeholder value: `hasTimestamp` is false in that case
/// and callers must skip the workout (never store the
/// placeholder day). Calories are Peloton's reported
/// `overall_summary` calories, never recomputed from the
/// per-second series.
///
/// `activityKind` maps the workout's discipline (Patch 31,
/// assistant-chosen — see `activityKind(forDiscipline:)`):
/// cycling disciplines import as `.bike`; every other
/// discipline imports as `.otherCardio`, with the class
/// title/instructor preserved in `customText` so the entry
/// still reads correctly. `status` is the payload status
/// verbatim; only `COMPLETE` (case-insensitive) is
/// importable — see `hasCompleteStatus(_:)` (assistant-chosen
/// U10 decision, Patch 31).
struct PelotonImportedRide {
    var pelotonWorkoutId: String
    var date: Date
    /// False when the payload carried no timestamp at all:
    /// `date` is then a placeholder and the workout must be
    /// skipped, never stored.
    var hasTimestamp: Bool
    /// The payload `status` verbatim (for example "COMPLETE").
    var status: String?
    /// The `ActivityKind` this workout imports as, from its
    /// discipline.
    var activityKind: ActivityKind
    var durationMinutes: Double?
    var calories: Double?
    var distance: Double?
    /// "mi" / "km" / "m" when the payload states a unit
    /// (Patch 206, F212); nil = unit unknown. Callers must
    /// store the unknown honestly (or ask), never default
    /// to miles: a metric account's kilometres stored as
    /// miles are silently wrong and unfixable after the fact.
    /// `avgSpeed` shares this unit (per hour).
    var distanceUnit: String?
    var avgWatts: Double?
    var maxWatts: Double?
    var avgCadence: Double?
    var maxCadence: Double?
    var avgHR: Double?
    var maxHR: Double?
    var avgResistance: Double?
    var maxResistance: Double?
    /// Mirrors `avgResistance`, matching the single
    /// `resistance:` value `ActivityLog` callers pass.
    var resistance: Double?
    var avgSpeed: Double?
    var maxSpeed: Double?
    /// Kilojoules. Peloton's `total_work` is in joules: the
    /// README example's 322,417.21 total work at 179.24 W
    /// over 1,800 s is 179.24 × 1,800 ≈ 322,600 J, so the
    /// reported value is divided by 1,000.
    var totalWorkKJ: Double?
    var classTitle: String?
    var instructor: String?
    /// "Title — Instructor", the title alone, the instructor
    /// alone, or nil when neither is known.
    var customText: String?

    init(workout: PelotonWorkout, metrics: PelotonMetrics?) {
        pelotonWorkoutId = workout.id
        status = workout.status
        activityKind = Self.activityKind(
            forDiscipline: workout.fitnessDiscipline ?? workout.ride?.fitnessDiscipline)
        hasTimestamp = workout.startTime != nil || workout.created != nil || workout.createdAt != nil

        if let startTime = workout.startTime {
            date = Date(timeIntervalSince1970: startTime)
        } else if let created = workout.created {
            date = Date(timeIntervalSince1970: created)
        } else if let createdAt = workout.createdAt {
            date = Date(timeIntervalSince1970: createdAt)
        } else {
            // Placeholder only: `hasTimestamp` is false, and
            // callers must skip this workout rather than
            // store it on today's date. A workout in practice
            // always carries start_time.
            date = Date()
        }

        let summary = workout.overallSummary
        if let startTime = workout.startTime, let endTime = workout.endTime, endTime > startTime {
            durationMinutes = (endTime - startTime) / 60
        } else if let rideDuration = workout.ride?.duration, rideDuration > 0 {
            durationMinutes = rideDuration / 60
        } else if let metricsDuration = metrics?.duration, metricsDuration > 0 {
            durationMinutes = metricsDuration / 60
        } else {
            durationMinutes = nil
        }

        // Calories as reported only. The per-second metrics
        // series is never summed or otherwise recomputed.
        calories = summary?.calories
        distance = summary?.distance
        // Patch 206 (F212): read the unit from wherever the
        // payload states it — summary, workout, then the
        // metrics distance series / average summary display
        // units. No stated unit stays nil (unknown).
        distanceUnit = Self.normalizedDistanceUnit(summary?.distanceUnit)
            ?? Self.normalizedDistanceUnit(workout.distanceUnit)
            ?? Self.normalizedDistanceUnit(
                metrics?.metrics?.first { $0.slug == "distance" }?.displayUnit)
            ?? Self.normalizedDistanceUnit(
                metrics?.averageSummaries?.first { $0.slug == "distance" }?.displayUnit)

        func series(_ slug: String) -> PelotonMetricSeries? {
            metrics?.metrics?.first { $0.slug == slug }
        }

        func averageSummary(_ slug: String) -> Double? {
            metrics?.averageSummaries?.first { $0.slug == slug }?.value
        }

        // Averages precedence: overall_summary, then the
        // metrics series, then average_summaries (SM-8).
        // average_summaries carries a single value per slug,
        // so it is an averages tier only: maxima never fall
        // back to it.
        avgWatts = Self.rate(summary?.avgPower) ?? Self.rate(series("output")?.averageValue) ?? Self.rate(averageSummary("output"))
        maxWatts = Self.rate(summary?.maxPower) ?? Self.rate(series("output")?.maxValue)
        avgCadence = Self.rate(summary?.avgCadence) ?? Self.rate(series("cadence")?.averageValue) ?? Self.rate(averageSummary("cadence"))
        maxCadence = Self.rate(summary?.maxCadence) ?? Self.rate(series("cadence")?.maxValue)
        avgHR = Self.rate(summary?.avgHeartRate) ?? Self.rate(series("heart_rate")?.averageValue) ?? Self.rate(averageSummary("heart_rate"))
        maxHR = Self.rate(summary?.maxHeartRate) ?? Self.rate(series("heart_rate")?.maxValue)
        avgResistance = Self.rate(summary?.avgResistance) ?? Self.rate(series("resistance")?.averageValue) ?? Self.rate(averageSummary("resistance"))
        maxResistance = Self.rate(summary?.maxResistance) ?? Self.rate(series("resistance")?.maxValue)
        resistance = avgResistance
        avgSpeed = Self.rate(summary?.avgSpeed) ?? Self.rate(series("speed")?.averageValue) ?? Self.rate(averageSummary("speed"))
        maxSpeed = Self.rate(summary?.maxSpeed) ?? Self.rate(series("speed")?.maxValue)

        if let totalWork = summary?.totalWork ?? workout.totalWork {
            totalWorkKJ = totalWork / 1000
        } else {
            totalWorkKJ = nil
        }

        // The workout `name` ("Cycling Workout" in the README
        // example) is a generic class-type label, not a class
        // title, so it is never used as the title.
        let resolvedTitle = workout.ride?.title ?? workout.title
        let resolvedInstructor = workout.instructorName ?? workout.ride?.instructor?.name
        classTitle = resolvedTitle
        instructor = resolvedInstructor
        switch (resolvedTitle, resolvedInstructor) {
        case let (title?, instructor?)
            where !title.isEmpty && !instructor.isEmpty:
            customText = "\(title) — \(instructor)"
        case let (title?, _) where !title.isEmpty:
            customText = title
        case let (_, instructor?) where !instructor.isEmpty:
            customText = instructor
        default:
            customText = nil
        }
    }

    /// A rate of exactly 0 — or a negative rate, which is
    /// not a measurement either — means "no measurement" in
    /// Peloton summaries (the README example reports 0.0
    /// heart rate for a ride with no heart-rate monitor, and
    /// 0.0 for every instantaneous field). Such values map
    /// to nil rather than a false 0. Distance, calories, and
    /// total work are NOT rate-filtered: a reported 0 there
    /// is a report, not a sentinel.
    private static func rate(_ value: Double?) -> Double? {
        guard let value, value > 0 else { return nil }
        return value
    }

    /// ASSISTANT-DECIDED discipline mapping (Patch 31, flag
    /// for the parent agent): cycling/ride disciplines import
    /// as `.bike`; every other discipline — strength,
    /// walking, running, yoga, and the rest — imports as
    /// `.otherCardio`, with the class title/instructor
    /// preserved in `customText`. A missing or blank
    /// discipline is not a bike ride, so it also maps to
    /// `.otherCardio` rather than being assumed cycling.
    static func activityKind(forDiscipline discipline: String?) -> ActivityKind {
        let normalized = discipline?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if normalized.contains("cycl") || normalized == "ride" || normalized.contains("bike") {
            return .bike
        }
        return .otherCardio
    }

    /// ASSISTANT-DECIDED status rule (Patch 31, flag for the
    /// parent agent; settles sweep U10): only a `COMPLETE`
    /// status imports. Any other status — including a
    /// missing status, which cannot be shown complete — is
    /// skipped and counted in the sync message.
    static func hasCompleteStatus(_ status: String?) -> Bool {
        status?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "COMPLETE"
    }

    /// Pure de-dupe predicate: import only when the workout
    /// id is identifiable and not already imported. An empty
    /// id never imports: it cannot be de-duped, so importing
    /// it would risk a duplicate on every sync.
    static func shouldImport(pelotonWorkoutId: String, existingIds: Set<String>) -> Bool {
        guard !pelotonWorkoutId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return !existingIds.contains(pelotonWorkoutId)
    }

    /// Patch 206 (F160): the pre-fetch de-dupe gate for one
    /// LIST item — true only when the workout is new (id not
    /// already imported), complete, and timestamped, i.e.
    /// exactly the workouts worth an enrichment/metrics
    /// request. Sync must run this on the list item BEFORE
    /// `fetchWorkout`/`fetchMetrics`; the old order fetched
    /// both for every workout in history, then de-duped.
    static func shouldFetchDetails(workout: PelotonWorkout, existingIds: Set<String>) -> Bool {
        shouldImport(pelotonWorkoutId: workout.id, existingIds: existingIds)
            && hasCompleteStatus(workout.status)
            && workout.startDate != nil
    }

    /// Patch 206 (F212): normalizes a payload distance-unit
    /// string to "mi" / "km" / "m". Speed spellings
    /// ("mph", "km/h") map to their distance unit. Anything
    /// unrecognized returns nil (unknown) rather than being
    /// stored raw or guessed.
    static func normalizedDistanceUnit(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mi", "mile", "miles", "mph":
            return "mi"
        case "km", "kilometer", "kilometers", "kilometre", "kilometres", "km/h", "kph":
            return "km"
        case "m", "meter", "meters", "metre", "metres":
            return "m"
        default:
            return nil
        }
    }
}

// MARK: - Service

/// Peloton sign-in and workout fetching. No SwiftUI, no
/// SwiftData writes, no token values in errors or logs.
/// Constructed with no arguments by the Peloton detail page;
/// the `URLSession` parameter exists only for testability.
final class PelotonService {
    private enum Endpoints {
        static let baseURL = "https://api.onepeloton.com"
        static let tokenURL = "https://auth.onepeloton.com/oauth/token"
        static let clientID = "mgsmWCD0A8Qn6uz6mmqI6qeBNHH9IPwS"
        static let redirectURI = "https://members.onepeloton.com/callback"
        static let userAgent = "Platon/1.0"
        static let pageSize = 100
        static let refreshLeewaySeconds: TimeInterval = 60
    }

    private let session: URLSession

    /// Patch 206 (F208): token-write generation. `signOut`
    /// bumps it; an in-flight sign-in/refresh that started
    /// before the bump must not save its tokens after the
    /// sign-out delete (resurrected credentials). Static +
    /// locked so the guard holds across service instances.
    private static let generationLock = NSLock()
    private static var tokenGeneration = 0

    private static func currentGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        return tokenGeneration
    }

    private static func bumpGeneration() {
        generationLock.lock()
        tokenGeneration += 1
        generationLock.unlock()
    }

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: Sign in / out

    /// Signs in with email + password via the OAuth password
    /// grant and persists the returned tokens in the
    /// Keychain. The password is used for this one call only
    /// and is never stored. The tokens are validated against
    /// `/api/me` before returning; if that validation fails
    /// with an auth/decoding failure, the stored tokens are
    /// removed so no half-signed-in state remains. A
    /// transient `.network` (or `.server`) failure during
    /// `/api/me` does NOT delete the tokens: the sign-in may
    /// still be valid and the user should not be forced to
    /// re-enter a password for a dropped connection (SM-10).
    /// If deleting the tokens fails, that surfaces as
    /// `.server` rather than claiming a clean state while
    /// stale tokens remain.
    func signIn(email: String, password: String) async throws {
        let payload: [String: String] = [
            "grant_type": "password",
            "client_id": Endpoints.clientID,
            "scope": "offline_access openid",
            "username": email,
            "password": password,
        ]
        let generation = Self.currentGeneration()
        let token = try await postToken(payload: payload)
        guard !token.accessToken.isEmpty else { throw PelotonError.auth }
        // Patch 206 (F208): signed out while the request was
        // in flight — do not resurrect the deleted tokens.
        guard Self.currentGeneration() == generation else { throw PelotonError.auth }
        let expiresAt = token.expiresIn.map { Date().addingTimeInterval($0) }
        do {
            try PelotonKeychain.save(
                accessToken: token.accessToken,
                refreshToken: token.refreshToken,
                expiresAt: expiresAt
            )
        } catch {
            throw PelotonError.server
        }
        do {
            _ = try await fetchMe()
        } catch let pelotonError as PelotonError {
            switch pelotonError {
            case .auth, .decoding:
                let tokensRemoved = PelotonKeychain.delete()
                throw tokensRemoved ? pelotonError : PelotonError.server
            case .network, .server:
                throw pelotonError
            }
        } catch {
            throw error
        }
    }

    /// Clears the Keychain tokens. Imported rides are
    /// untouched: this service never writes SwiftData.
    func signOut() {
        // Patch 206 (F208): invalidate in-flight token writes
        // BEFORE deleting, so a completing sign-in/refresh
        // cannot save after this delete.
        Self.bumpGeneration()
        PelotonKeychain.delete()
    }

    // MARK: Token refresh

    /// Refreshes the stored tokens when a stored expiry says
    /// they are expired or expire within the leeway, and does
    /// nothing otherwise. When no expiry was ever stored
    /// (pylotoncycle parses none), this is a no-op: refresh
    /// then happens only on a 401, as in pylotoncycle.
    /// Throws `.auth` when there are no stored tokens or no
    /// refresh token to refresh with.
    func refreshIfNeeded() async throws {
        let stored: PelotonStoredTokens?
        do {
            stored = try PelotonKeychain.load()
        } catch {
            throw PelotonError.auth
        }
        guard let stored, !stored.accessToken.isEmpty else {
            throw PelotonError.auth
        }
        guard let expiresAt = stored.expiresAt else { return }
        guard expiresAt <= Date().addingTimeInterval(Endpoints.refreshLeewaySeconds) else { return }
        try await refreshTokens()
    }

    private func refreshTokens() async throws {
        let stored: PelotonStoredTokens?
        do {
            stored = try PelotonKeychain.load()
        } catch {
            throw PelotonError.auth
        }
        guard let stored,
              let refreshToken = stored.refreshToken,
              !refreshToken.isEmpty
        else {
            throw PelotonError.auth
        }
        let payload: [String: String] = [
            "grant_type": "refresh_token",
            "client_id": Endpoints.clientID,
            "refresh_token": refreshToken,
            "redirect_uri": Endpoints.redirectURI,
        ]
        let generation = Self.currentGeneration()
        let token = try await postToken(payload: payload)
        guard !token.accessToken.isEmpty else { throw PelotonError.auth }
        // Patch 206 (F208): signed out mid-refresh — do not
        // resurrect the deleted tokens.
        guard Self.currentGeneration() == generation else { throw PelotonError.auth }
        // When the refresh response carries no new refresh
        // token, keep the previous one (pylotoncycle keeps it
        // in `last_auth`); when it carries no expiry, the new
        // expiry is unknown rather than the stale past one.
        let expiresAt = token.expiresIn.map { Date().addingTimeInterval($0) }
        do {
            try PelotonKeychain.save(
                accessToken: token.accessToken,
                refreshToken: token.refreshToken ?? stored.refreshToken,
                expiresAt: expiresAt
            )
        } catch {
            throw PelotonError.server
        }
    }

    // MARK: Workouts

    /// The result of a full workout fetch: every workout
    /// the account returned, newest first, plus whether
    /// paging stopped early at the safety cap, plus how
    /// many list items the lenient decode skipped as
    /// malformed (Patch 155, F119). `stoppedEarly` is true
    /// only when paging hit the cap and a probe of the next
    /// page returned a workout (or the probe failed) — a
    /// full final page alone does not prove a further page
    /// exists (Patch 155, G7). The caller then owes the user
    /// "showing the N most recent" wording instead of
    /// implying the whole history was checked.
    /// `skippedMalformedCount` defaults to 0 so existing
    /// callers and tests constructing a `WorkoutFetch`
    /// directly keep compiling unchanged.
    struct WorkoutFetch {
        var workouts: [PelotonWorkout]
        var stoppedEarly: Bool
        var skippedMalformedCount: Int = 0
    }

    /// Safety cap on pages fetched in one sync (SM-7):
    /// paging runs until a short/empty page ends the list,
    /// and only this cap can stop it early.
    static let maxWorkoutPages = 20

    /// All workouts, newest first (`sort_by=-created`),
    /// paged 100 at a time until a short/empty page ends the
    /// list. There is no silent 50-workout cap: an account
    /// with more workouts than one page imports the older
    /// ones too, up to `maxWorkoutPages`. An empty list is a
    /// valid success, distinct from any failure: it means
    /// the account has no workouts, not that the fetch
    /// failed. Items that fail to decode are skipped by the
    /// lenient list decode and counted in
    /// `skippedMalformedCount`, not silently dropped.
    ///
    /// Patch 206 (F160): `since` / `knownWorkoutIds` bound
    /// the paging. When either is supplied, paging stops
    /// after the first page containing NO relevant workout
    /// (every item already known, or older than `since`) —
    /// pages are newest-first, so everything beyond that
    /// page is older still. The stopping page IS included in
    /// the result, so the caller's skipped/already-imported
    /// counts stay honest for what was fetched; what changes
    /// is only that older history is not paged through on
    /// every sync. Defaults preserve the old full-history
    /// behavior for existing callers. A workout with no
    /// timestamp is always relevant (never a reason to stop).
    /// Callers should pass the last-sync date and/or the
    /// stored Peloton ids, and gate each list item with
    /// `PelotonImportedRide.shouldFetchDetails` before any
    /// per-workout fetch.
    func fetchWorkouts(
        since: Date? = nil,
        knownWorkoutIds: Set<String> = []
    ) async throws -> WorkoutFetch {
        try await refreshIfNeeded()
        let me = try await fetchMe()
        // One page fetch, shared by the paging loop and the
        // beyond-cap probe below, so both read a page the
        // same way.
        func fetchPage(_ page: Int) async throws -> PelotonWorkoutListResponse {
            var components = URLComponents(
                string: "\(Endpoints.baseURL)/api/user/\(me.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? me.id)/workouts"
            )
            components?.queryItems = [
                URLQueryItem(name: "sort_by", value: "-created"),
                URLQueryItem(name: "page", value: "\(page)"),
                URLQueryItem(name: "limit", value: "\(Endpoints.pageSize)"),
            ]
            guard let url = components?.url else { throw PelotonError.server }
            let data = try await authorizedData(for: url)
            do {
                return try jsonDecoder.decode(PelotonWorkoutListResponse.self, from: data)
            } catch {
                throw PelotonError.decoding
            }
        }
        var workouts: [PelotonWorkout] = []
        var skippedMalformedCount = 0
        var page = 0
        var stoppedEarly = false
        while page < Self.maxWorkoutPages {
            let pageResponse = try await fetchPage(page)
            skippedMalformedCount += pageResponse.skippedMalformedCount
            let pageWorkouts = pageResponse.data
            if pageWorkouts.isEmpty { break }
            workouts.append(contentsOf: pageWorkouts)
            if pageWorkouts.count < Endpoints.pageSize { break }
            // Patch 206 (F160): early stop — a full page with
            // nothing relevant means every later page is older
            // / already imported too.
            if since != nil || !knownWorkoutIds.isEmpty {
                let hasRelevant = pageWorkouts.contains { workout in
                    if knownWorkoutIds.contains(workout.id) { return false }
                    if let since, let start = workout.startDate, start < since {
                        return false
                    }
                    return true
                }
                if !hasRelevant { break }
            }
            page += 1
            if page >= Self.maxWorkoutPages {
                // G7: a full page at the cap does not prove
                // a further page exists — an account with
                // exactly 2,000 workouts ends on a full
                // page with no 21st page. Probe one page
                // further and claim stopped-early only
                // when the probe returns a workout. The
                // probe page is never imported: the cap
                // still bounds what one sync imports. Its
                // malformed items are not counted either:
                // they were never fetched for import. A
                // failed probe keeps the conservative
                // claim — the list may continue beyond
                // the cap, and that cannot be disproved
                // from a failed request.
                do {
                    let probe = try await fetchPage(page)
                    stoppedEarly = !probe.data.isEmpty
                } catch {
                    stoppedEarly = true
                }
            }
        }
        return WorkoutFetch(
            workouts: workouts,
            stoppedEarly: stoppedEarly,
            skippedMalformedCount: skippedMalformedCount
        )
    }

    /// One workout by id, including its embedded `ride`.
    /// Additive mirror of pylotoncycle's `GetWorkoutById`:
    /// list items do not always carry the ride, so callers
    /// that need the class title fetch the workout itself.
    func fetchWorkout(id: String) async throws -> PelotonWorkout {
        try await refreshIfNeeded()
        guard let encodedId = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(Endpoints.baseURL)/api/workout/\(encodedId)")
        else { throw PelotonError.server }
        let data = try await authorizedData(for: url)
        do {
            return try jsonDecoder.decode(PelotonWorkout.self, from: data)
        } catch {
            throw PelotonError.decoding
        }
    }

    /// The `performance_graph` payload for one workout.
    /// `everyN` is pylotoncycle's `frequency` (default 50):
    /// samples are taken every Nth second. Pass 0 to omit
    /// the parameter entirely, as pylotoncycle does for
    /// `frequency <= 0`.
    func fetchMetrics(workoutId: String, everyN: Int = 50) async throws -> PelotonMetrics {
        try await refreshIfNeeded()
        guard let encodedId = workoutId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw PelotonError.server
        }
        var components = URLComponents(
            string: "\(Endpoints.baseURL)/api/workout/\(encodedId)/performance_graph"
        )
        if everyN > 0 {
            components?.queryItems = [URLQueryItem(name: "every_n", value: "\(everyN)")]
        }
        guard let url = components?.url else { throw PelotonError.server }
        let data = try await authorizedData(for: url)
        do {
            return try jsonDecoder.decode(PelotonMetrics.self, from: data)
        } catch {
            throw PelotonError.decoding
        }
    }

    // MARK: Private helpers

    private func fetchMe() async throws -> PelotonMeResponse {
        guard let url = URL(string: "\(Endpoints.baseURL)/api/me") else {
            throw PelotonError.server
        }
        let data = try await authorizedData(for: url)
        do {
            return try jsonDecoder.decode(PelotonMeResponse.self, from: data)
        } catch {
            throw PelotonError.decoding
        }
    }

    private var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private func errorForStatus(_ statusCode: Int) -> PelotonError {
        switch statusCode {
        case 401, 403:
            return .auth
        default:
            return .server
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw PelotonError.network
        }
    }

    private func authorizedRequest(url: URL, method: String, jsonBody: Data?) throws -> URLRequest {
        let stored: PelotonStoredTokens?
        do {
            stored = try PelotonKeychain.load()
        } catch {
            throw PelotonError.auth
        }
        guard let accessToken = stored?.accessToken, !accessToken.isEmpty else {
            throw PelotonError.auth
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("web", forHTTPHeaderField: "Peloton-Platform")
        request.setValue(Endpoints.userAgent, forHTTPHeaderField: "User-Agent")
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = jsonBody
        }
        return request
    }

    /// Authenticated GET that retries once after a 401 by
    /// refreshing the tokens first, mirroring
    /// `AutoRefreshingSession`. A second 401 is an auth
    /// failure; other non-2xx statuses map via
    /// `errorForStatus`.
    private func authorizedData(for url: URL, retryOn401: Bool = true) async throws -> Data {
        let request = try authorizedRequest(url: url, method: "GET", jsonBody: nil)
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw PelotonError.server
        }
        if http.statusCode == 401, retryOn401 {
            try await refreshTokens()
            return try await authorizedData(for: url, retryOn401: false)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw errorForStatus(http.statusCode)
        }
        return data
    }

    /// POSTs a token-grant payload to the OAuth token URL.
    /// A non-2xx response maps to `.auth` (401/403) or
    /// `.server`; a payload without a usable access token
    /// is an auth failure, as in pylotoncycle's
    /// `_parse_token_response`.
    private func postToken(payload: [String: String]) async throws -> PelotonTokenResponse {
        guard let url = URL(string: Endpoints.tokenURL) else {
            throw PelotonError.server
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("web", forHTTPHeaderField: "Peloton-Platform")
        request.setValue(Endpoints.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])
        } catch {
            throw PelotonError.auth
        }
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else {
            throw PelotonError.server
        }
        guard (200..<300).contains(http.statusCode) else {
            throw errorForStatus(http.statusCode)
        }
        do {
            return try jsonDecoder.decode(PelotonTokenResponse.self, from: data)
        } catch {
            throw PelotonError.auth
        }
    }
}
