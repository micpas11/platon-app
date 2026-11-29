import Foundation

// MARK: - Micros
//
// Per-day average consumption of micronutrients and related nutrients.
// Foundation only: no SwiftUI, no SwiftData, no persistence, no
// user data.
//
// ASSUMPTION (flagged): "average per logged day" is defined here as
// the sum of the values LISTED for a nutrient divided by `loggedDays`
// (the number of days with any log), not divided by the number of
// entries that list the nutrient. A nutrient listed on only some days
// therefore averages down across the unlisted days. A nutrient no
// entry lists at all returns nil ("not listed"), never zero. When
// loggedDays is 0 or negative, every nutrient returns nil.

public enum MicroKey: String, CaseIterable {
    case fiber
    case sugar
    case sodium
    case calcium
    case iron
    case potassium
    case vitaminC
    case vitaminD
}

private func microListedMean(_ values: [Double?], loggedDays: Int) -> Double? {
    let listed = values.compactMap { $0 }
    guard loggedDays > 0, !listed.isEmpty else { return nil }
    return listed.reduce(0, +) / Double(loggedDays)
}

/// Average consumption per logged day for each nutrient, keyed by
/// MicroKey with all eight keys always present.
///
/// Each entry contributes its listed values only; a nil value means
/// the food did not list that nutrient and contributes nothing (it is
/// not treated as zero in the numerator, and it does not make the
/// result nil on its own). The denominator is `loggedDays` for every
/// nutrient (see the file-header assumption). A nutrient listed by no
/// entry returns nil.
public func microAverage(
    entries: [(fiber: Double?, sugar: Double?, sodium: Double?, calcium: Double?, iron: Double?, potassium: Double?, vitaminC: Double?, vitaminD: Double?)],
    loggedDays: Int
) -> [MicroKey: Double?] {
    return [
        .fiber: microListedMean(entries.map { $0.fiber }, loggedDays: loggedDays),
        .sugar: microListedMean(entries.map { $0.sugar }, loggedDays: loggedDays),
        .sodium: microListedMean(entries.map { $0.sodium }, loggedDays: loggedDays),
        .calcium: microListedMean(entries.map { $0.calcium }, loggedDays: loggedDays),
        .iron: microListedMean(entries.map { $0.iron }, loggedDays: loggedDays),
        .potassium: microListedMean(entries.map { $0.potassium }, loggedDays: loggedDays),
        .vitaminC: microListedMean(entries.map { $0.vitaminC }, loggedDays: loggedDays),
        .vitaminD: microListedMean(entries.map { $0.vitaminD }, loggedDays: loggedDays),
    ]
}
