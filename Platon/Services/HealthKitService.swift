import Foundation
import Combine
import HealthKit

/// Apple Health access — built, but dormant-safe (Patch 265, P1-18).
///
/// This build ships WITHOUT a HealthKit entitlement on purpose: a
/// free Apple ID / bridge-signed install cannot carry the HealthKit
/// entitlement, and adding one would break signing/installing for
/// the current build. So the real `HKHealthStore` read/write code
/// below exists and type-checks, but NO HealthKit call that needs
/// the entitlement is ever made until BOTH gates pass:
///
/// 1. `entitlementSwitchEnabled` (below) is flipped to `true`, and
/// 2. the embedded provisioning profile, when the install has one,
///    actually carries `com.apple.developer.healthkit = true`.
///    A free-ID / bridge profile never does, so even an accidental
///    switch flip cannot make this build call HealthKit and fail
///    or crash on a phone. App Store builds have no embedded
///    profile; there the switch alone is the gate, and the switch
///    is only flipped together with the entitlement (below).
///
/// Paid-account switch (do all of these together, in one patch):
/// 1. Paid Apple Developer Program account; enable HealthKit on
///    the App ID and add the HealthKit capability in Xcode, which
///    creates an entitlements file with
///    `com.apple.developer.healthkit = YES`. Wire it in
///    project.yml (`entitlements:` on the Platon target) so
///    regeneration keeps it — never hand-edit the generated
///    project, and never add the entitlement while free-ID /
///    bridge signing is still how the app reaches the phone.
/// 2. Flip `entitlementSwitchEnabled` to `true` below.
/// 3. The usage strings are already declared:
///    `NSHealthShareUsageDescription` /
///    `NSHealthUpdateUsageDescription` in project.yml
///    `info.properties` (Patch 265). Regenerate the project
///    (`bash ./generate.sh`) and verify both keys in the BUILT
///    app's Info.plist before the first entitled run — iOS kills
///    an app that requests Health access without them.
/// 4. Then wire callers: Settings toggle already calls
///    `requestAuthorization()`; step import should merge
///    `fetchSteps` day totals into `StepEntry` by taking the max
///    per day against manual entries (never summing — see
///    TDEE.swift), and weigh-ins may call `saveBodyMass`.
///
/// Until then every function reports `.unavailable` honestly and
/// returns no data; nothing is faked and the Settings copy says
/// exactly that. Manual step entries are unaffected: they feed
/// the TDEE blend directly (Patch 265, P1-20).

enum HealthSyncStatus: Equatable {
    case notConnected
    case unavailable(reason: String)
    case connected

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

@MainActor
final class HealthKitService: ObservableObject {
    @Published private(set) var status: HealthSyncStatus = .notConnected

    private let healthStore = HKHealthStore()

    /// THE paid-account switch. `false` in every free-ID /
    /// bridge-signed build. Flip only together with the real
    /// entitlement (see file header) — flipping it alone still
    /// cannot activate HealthKit on a profile-signed install,
    /// because gate 2 below fails closed.
    static let entitlementSwitchEnabled = false

    /// Gate 2: when the install carries an embedded provisioning
    /// profile (development / bridge / AltStore-style installs),
    /// it must list the HealthKit entitlement. No profile (App
    /// Store, Simulator) means there is nothing to check here and
    /// the switch above is authoritative. Parsed once.
    private static let provisioningProfileAllowsHealthKit: Bool = {
        guard let url = Bundle.main.url(
            forResource: "embedded",
            withExtension: "mobileprovision"
        ), let data = try? Data(contentsOf: url) else {
            return true
        }
        // The profile is a CMS-signed plist; the plist itself is
        // plain XML inside the wrapper. Extract and parse just it.
        // Any parse failure fails CLOSED: an entitled build's
        // profile parses, a free-ID profile has no HealthKit key.
        guard let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>"),
              let plistData = String(text[start.lowerBound..<end.upperBound])
                  .data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(
                  from: plistData, format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return false }
        if let flag = entitlements["com.apple.developer.healthkit"] as? Bool {
            return flag
        }
        if let number = entitlements["com.apple.developer.healthkit"] as? NSNumber {
            return number.boolValue
        }
        return false
    }()

    /// Both gates. Every entitlement-needing call below checks
    /// this first; `HKHealthStore.isHealthDataAvailable()` alone
    /// is not enough (it is true on phones this build runs on).
    static var isEntitlementEnabled: Bool {
        entitlementSwitchEnabled && provisioningProfileAllowsHealthKit
    }

    static var isAvailableOnDevice: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    /// Why Health is dormant, for honest Settings copy. Nil when
    /// the gates pass and only device availability / the user's
    /// permission remain.
    static var dormantReason: String? {
        guard !isEntitlementEnabled else { return nil }
        // Patch 682: plain English on the user screen — the
        // paid-account/entitlement reason stays in this
        // file's header comment, not in front of the user.
        return "Apple Health isn't connected in this build yet, so nothing syncs. Steps you log by hand still count toward your targets."
    }

    // MARK: - Types

    private var stepType: HKQuantityType { HKQuantityType(.stepCount) }
    private var sleepType: HKCategoryType { HKCategoryType(.sleepAnalysis) }
    private var restingHeartRateType: HKQuantityType { HKQuantityType(.restingHeartRate) }
    private var hrvType: HKQuantityType { HKQuantityType(.heartRateVariabilitySDNN) }
    private var bodyMassType: HKQuantityType { HKQuantityType(.bodyMass) }

    private var readTypes: Set<HKObjectType> {
        [stepType, sleepType, restingHeartRateType, hrvType, bodyMassType]
    }

    /// Write scope is body mass only (weigh-ins). Steps are
    /// deliberately NOT written: Platón's manual step totals
    /// written back into Health would double-count against the
    /// phone's own step counting.
    private var shareTypes: Set<HKSampleType> {
        [bodyMassType]
    }

    /// The status every entry point returns while dormant, or
    /// nil when the real HealthKit call may proceed.
    private func dormantStatus() -> HealthSyncStatus? {
        if let dormantReason = Self.dormantReason {
            return .unavailable(reason: dormantReason)
        }
        guard Self.isAvailableOnDevice else {
            return .unavailable(reason: "Health data is not available on this device.")
        }
        return nil
    }

    // MARK: - Authorization

    /// Dormant builds report `.unavailable` without touching
    /// HealthKit. Entitled builds run the real authorization
    /// request. Note Apple does not reveal read-permission
    /// denial: a successful request means the sheet was answered,
    /// and denied reads simply return no samples.
    func requestAuthorization() async -> HealthSyncStatus {
        if let dormant = dormantStatus() {
            status = dormant
            return dormant
        }
        do {
            try await healthStore.requestAuthorization(
                toShare: shareTypes,
                read: readTypes
            )
            status = .connected
        } catch {
            status = .unavailable(
                reason: "Apple Health authorization failed: \(error.localizedDescription)"
            )
        }
        return status
    }

    // MARK: - Reads

    /// Daily step totals keyed by start-of-day, matching the
    /// `stepsByDay` shape TDEE.swift consumes (whole-day totals;
    /// merge against manual entries with max-per-day, never sum).
    func fetchSteps(from start: Date, to end: Date) async -> (steps: [Date: Double], status: HealthSyncStatus) {
        if let dormant = dormantStatus() { return ([:], dormant) }
        guard start < end else { return ([:], status) }

        let calendar = Calendar.current
        let anchor = calendar.startOfDay(for: start)
        let predicate = HKQuery.predicateForSamples(
            withStart: anchor,
            end: end,
            options: .strictStartDate
        )
        let query = HKStatisticsCollectionQuery(
            quantityType: stepType,
            quantitySamplePredicate: predicate,
            options: .cumulativeSum,
            anchorDate: anchor,
            intervalComponents: DateComponents(day: 1)
        )
        let result: Result<[Date: Double], Error> = await withCheckedContinuation { continuation in
            let resumeOnce = ResumeOnce(continuation)
            query.initialResultsHandler = { _, collection, error in
                if let error {
                    resumeOnce.resume(returning: .failure(error))
                    return
                }
                var byDay: [Date: Double] = [:]
                collection?.enumerateStatistics(from: anchor, to: end) { statistics, _ in
                    if let sum = statistics.sumQuantity() {
                        byDay[calendar.startOfDay(for: statistics.startDate)] =
                            sum.doubleValue(for: .count())
                    }
                }
                resumeOnce.resume(returning: .success(byDay))
            }
            healthStore.execute(query)
        }
        switch result {
        case .success(let byDay):
            status = .connected
            return (byDay, .connected)
        case .failure(let error):
            let failure = HealthSyncStatus.unavailable(
                reason: "Reading steps from Apple Health failed: \(error.localizedDescription)"
            )
            status = failure
            return ([:], failure)
        }
    }

    /// Sleep samples as `"startISO|endISO|valueRaw"` strings
    /// (valueRaw is `HKCategoryValueSleepAnalysis`), oldest
    /// first. The string shape is the pre-existing service
    /// contract; a typed model can replace it when a caller
    /// actually consumes sleep.
    func fetchSleep(from start: Date, to end: Date) async -> (samples: [String], status: HealthSyncStatus) {
        if let dormant = dormantStatus() { return ([], dormant) }
        guard start < end else { return ([], status) }
        let formatter = ISO8601DateFormatter()
        let result = await fetchSamples(type: sleepType, from: start, to: end)
        switch result {
        case .success(let samples):
            let strings = samples.compactMap { sample -> String? in
                guard let category = sample as? HKCategorySample else { return nil }
                return "\(formatter.string(from: category.startDate))|\(formatter.string(from: category.endDate))|\(category.value)"
            }
            status = .connected
            return (strings, .connected)
        case .failure(let error):
            let failure = HealthSyncStatus.unavailable(
                reason: "Reading sleep from Apple Health failed: \(error.localizedDescription)"
            )
            status = failure
            return ([], failure)
        }
    }

    /// Resting heart rate samples in bpm, keyed by sample date.
    func fetchRestingHeartRate(from start: Date, to end: Date) async -> (samples: [Date: Double], status: HealthSyncStatus) {
        await fetchQuantity(
            type: restingHeartRateType,
            unit: HKUnit.count().unitDivided(by: .minute()),
            from: start,
            to: end,
            label: "resting heart rate"
        )
    }

    /// HRV (SDNN) samples in milliseconds, keyed by sample date.
    func fetchHRV(from start: Date, to end: Date) async -> (samples: [Date: Double], status: HealthSyncStatus) {
        await fetchQuantity(
            type: hrvType,
            unit: HKUnit.secondUnit(with: .milli),
            from: start,
            to: end,
            label: "heart rate variability"
        )
    }

    private func fetchQuantity(
        type: HKQuantityType,
        unit: HKUnit,
        from start: Date,
        to end: Date,
        label: String
    ) async -> (samples: [Date: Double], status: HealthSyncStatus) {
        if let dormant = dormantStatus() { return ([:], dormant) }
        guard start < end else { return ([:], status) }
        let result = await fetchSamples(type: type, from: start, to: end)
        switch result {
        case .success(let samples):
            var byDate: [Date: Double] = [:]
            for sample in samples {
                guard let quantity = sample as? HKQuantitySample else { continue }
                byDate[quantity.startDate] = quantity.quantity.doubleValue(for: unit)
            }
            status = .connected
            return (byDate, .connected)
        case .failure(let error):
            let failure = HealthSyncStatus.unavailable(
                reason: "Reading \(label) from Apple Health failed: \(error.localizedDescription)"
            )
            status = failure
            return ([:], failure)
        }
    }

    private func fetchSamples(
        type: HKSampleType,
        from start: Date,
        to end: Date
    ) async -> Result<[HKSample], Error> {
        let predicate = HKQuery.predicateForSamples(
            withStart: start,
            end: end,
            options: .strictStartDate
        )
        return await withCheckedContinuation { continuation in
            let resumeOnce = ResumeOnce(continuation)
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(
                    key: HKSampleSortIdentifierStartDate,
                    ascending: true
                )]
            ) { _, samples, error in
                if let error {
                    resumeOnce.resume(returning: .failure(error))
                } else {
                    resumeOnce.resume(returning: .success(samples ?? []))
                }
            }
            healthStore.execute(query)
        }
    }

    // MARK: - Writes

    /// Write one weigh-in to Apple Health. Dormant builds report
    /// `.unavailable` and write nothing. Entitled builds check
    /// share authorization first (unlike reads, write denial IS
    /// visible) and save a real body-mass sample. No caller is
    /// wired yet — weigh-in saving adopts this with the
    /// paid-account switch, so this build cannot double-write.
    func saveBodyMass(weightLbs: Double, date: Date) async -> HealthSyncStatus {
        if let dormant = dormantStatus() {
            status = dormant
            return dormant
        }
        guard weightLbs.isFinite, weightLbs > 0 else {
            return .unavailable(reason: "That weight cannot be written to Apple Health.")
        }
        guard healthStore.authorizationStatus(for: bodyMassType) == .sharingAuthorized else {
            let denied = HealthSyncStatus.unavailable(
                reason: "Platón does not have permission to write weight to Apple Health. Turn Health sync on and allow weight sharing."
            )
            status = denied
            return denied
        }
        let sample = HKQuantitySample(
            type: bodyMassType,
            quantity: HKQuantity(unit: .pound(), doubleValue: weightLbs),
            start: date,
            end: date
        )
        do {
            try await healthStore.save(sample)
            status = .connected
        } catch {
            status = .unavailable(
                reason: "Writing weight to Apple Health failed: \(error.localizedDescription)"
            )
        }
        return status
    }
}

/// Resumes a checked continuation at most once. HealthKit query
/// handlers are documented to fire once for these query shapes,
/// but a double resume traps, so the guard is cheap insurance.
private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
