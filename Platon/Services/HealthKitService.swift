import Foundation
import HealthKit

/// Apple Health access for this build.
///
/// This build ships WITHOUT a HealthKit entitlement (see project.yml:
/// no `.entitlements` file on purpose — a free Apple ID cannot carry
/// the HealthKit entitlement). Every function therefore reports
/// `.notConnected` / `.unavailable` honestly and returns no data.
///
/// Exact upgrade to enable real sync:
/// 1. Add the HealthKit capability in Xcode and an entitlements file
///    with `com.apple.developer.healthkit = YES` (requires a paid
///    Apple Developer Program account).
/// 2. Add `NSHealthShareUsageDescription` and
///    `NSHealthUpdateUsageDescription` keys to Info.plist.
/// 3. Make `requestAuthorization()` call
///    `healthStore.requestAuthorization(toShare:read:)` and make the
///    read functions below run real `HKSampleQuery` / `HKStatisticsQuery`
///    calls instead of returning empty results.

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

    static var isAvailableOnDevice: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    /// Always returns `.unavailable` in this build: no entitlements.
    func requestAuthorization() async -> HealthSyncStatus {
        guard Self.isAvailableOnDevice else {
            let result = HealthSyncStatus.unavailable(reason: "Health data is not available on this device.")
            status = result
            return result
        }
        let result = HealthSyncStatus.unavailable(
            reason: "Apple Health is not connected in this build. HealthKit requires a paid Developer account and an entitlement that this build does not include."
        )
        status = result
        return result
    }

    /// No data is read in this build. Returns empty with `.notConnected`.
    func fetchSteps(from start: Date, to end: Date) async -> (steps: [Date: Double], status: HealthSyncStatus) {
        ([:], .notConnected)
    }

    func fetchSleep(from start: Date, to end: Date) async -> (samples: [String], status: HealthSyncStatus) {
        ([], .notConnected)
    }

    func fetchRestingHeartRate(from start: Date, to end: Date) async -> (samples: [Date: Double], status: HealthSyncStatus) {
        ([:], .notConnected)
    }

    func fetchHRV(from start: Date, to end: Date) async -> (samples: [Date: Double], status: HealthSyncStatus) {
        ([:], .notConnected)
    }
}
