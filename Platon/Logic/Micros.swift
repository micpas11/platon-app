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
    /// Patch 99: the Full Breakdown's remaining rows.
    case cholesterol
    case magnesium
    case zinc
    case vitaminB12
}

private func microListedMean(_ values: [Double?], loggedDays: Int) -> Double? {
    let listed = values.compactMap { $0 }
    guard loggedDays > 0, !listed.isEmpty else { return nil }
    return listed.reduce(0, +) / Double(loggedDays)
}

/// Sum of the values LISTED for a single day (Patch 99, for the
/// Full Breakdown): the same nil-never-zero rule as the averages
/// above — a nutrient no entry lists returns nil ("not listed"),
/// never zero, so an untracked nutrient never reads as "ate
/// none of it". The caller maps entries to the tuple; the
/// tuple shape mirrors `microAverage`'s.
public func microDaySums(
    entries: [(fiber: Double?, sugar: Double?, sodium: Double?, cholesterol: Double?, vitaminC: Double?, vitaminD: Double?, vitaminB12: Double?, calcium: Double?, iron: Double?, magnesium: Double?, potassium: Double?, zinc: Double?)]
) -> [MicroKey: Double?] {
    func listedSum(_ values: [Double?]) -> Double? {
        let listed = values.compactMap { $0 }
        guard !listed.isEmpty else { return nil }
        return listed.reduce(0, +)
    }
    return [
        .fiber: listedSum(entries.map { $0.fiber }),
        .sugar: listedSum(entries.map { $0.sugar }),
        .sodium: listedSum(entries.map { $0.sodium }),
        .cholesterol: listedSum(entries.map { $0.cholesterol }),
        .vitaminC: listedSum(entries.map { $0.vitaminC }),
        .vitaminD: listedSum(entries.map { $0.vitaminD }),
        .vitaminB12: listedSum(entries.map { $0.vitaminB12 }),
        .calcium: listedSum(entries.map { $0.calcium }),
        .iron: listedSum(entries.map { $0.iron }),
        .magnesium: listedSum(entries.map { $0.magnesium }),
        .potassium: listedSum(entries.map { $0.potassium }),
        .zinc: listedSum(entries.map { $0.zinc }),
    ]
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
