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

/// Patch 275: all twelve micros (the four Full-Breakdown
/// rows join Progress trends). Same listed-mean rule.
public func microAverageAll(
    entries: [(fiber: Double?, sugar: Double?, sodium: Double?, calcium: Double?, iron: Double?, potassium: Double?, vitaminC: Double?, vitaminD: Double?, cholesterol: Double?, magnesium: Double?, zinc: Double?, vitaminB12: Double?)],
    loggedDays: Int
) -> [MicroKey: Double?] {
    var result = microAverage(
        entries: entries.map { (fiber: $0.fiber, sugar: $0.sugar, sodium: $0.sodium,
            calcium: $0.calcium, iron: $0.iron, potassium: $0.potassium,
            vitaminC: $0.vitaminC, vitaminD: $0.vitaminD) },
        loggedDays: loggedDays)
    result[.cholesterol] = microListedMean(entries.map { $0.cholesterol }, loggedDays: loggedDays)
    result[.magnesium] = microListedMean(entries.map { $0.magnesium }, loggedDays: loggedDays)
    result[.zinc] = microListedMean(entries.map { $0.zinc }, loggedDays: loggedDays)
    result[.vitaminB12] = microListedMean(entries.map { $0.vitaminB12 }, loggedDays: loggedDays)
    return result
}

// MARK: - MicroTargets (Patch 99, relocated in 99.2)
//
// NOTE (99.2): this section lived in its own file,
// `Platon/Logic/MicroTargets.swift`, in Patch 99. A brand-new file
// stays invisible to Xcode until the project is regenerated, so
// the 99.1 build failed with "cannot find type 'MicroTarget'".
// The code moved here, into a file the project already
// references, so no regeneration step is needed. Do NOT
// re-add `MicroTargets.swift` with these same declarations —
// that would be a duplicate definition.
//
// Recommended daily portions for the Full Breakdown's
// micronutrient rows. Foundation only: no SwiftUI, no SwiftData,
// no persistence, no user data. `TDEE.swift` is untouched — the
// calorie centre and macro ranges come from `PlatonTargets`.
//
// SOURCES (flagged for the user's correction): National Academies
// Dietary Reference Intakes (RDA/AI) for adults 19+, and the
// National Academies 2019 sodium/potassium values (CDRR/AI).
// Assistant-chosen defaults, flagged:
//  1. Fiber is calorie-scaled (AI 14 g per 1,000 kcal), not the
//     fixed FDA Daily Value 28 g the reference shows.
//  2. Potassium uses the current AI (3,400/2,600 mg); the
//     reference's 4,700 mg is the pre-2019 AI — deliberately
//     not copied.
//  3. Cholesterol < 300 mg is legacy guidance kept to match the
//     reference display; current guidance gives no number.
//  4. Sugar has no target (matches the reference). An AHA
//     added-sugars limit was considered and rejected as a
//     default — it needs the user's call.
//  5. Vitamin D displays in IU (the reference unit); values are
//     stored in mcg and converted ×40 at display time. B12
//     displays as 2.4 mcg, not the reference's rounded 2 mcg.
//  6. Micro targets are goal-independent (DRI constants by
//     sex/age); only fiber moves with the goal, via the
//     calorie centre. The custom calorie override moves fiber
//     with it (the effective-centre rule).
//  7. No pregnancy/lactation branches — the profile has no such
//     input, and sex is Female/Male only.
// Ages under 19 have no adult DRI (Patch 206, W2-13): EVERY
// target returns nil there — including the sex-only rows
// (vitamin C, potassium, zinc), the B12 constant, and the
// cholesterol/sodium limits, which previously leaked adult
// values to a child profile. The row then shows consumed
// values only, never an adult target. A missing age keeps the
// pre-206 behaviour (constants shown; age-banded rows nil),
// exactly like `PlatonTargets` — only a KNOWN under-19 age
// suppresses targets, since unknown age must not hide them
// from the adult the profile almost always describes.

/// How a target compares against consumption in the breakdown.
public enum MicroTargetKind {
    /// At least this much: display "Ng+", no warn when over.
    case minimum
    /// At most this much: display "< N", warn when over.
    case limit
    /// A single recommended value: display "N", no warn.
    case single
    /// No target: consumed only, no bar.
    case none
}

public struct MicroTarget {
    public var key: MicroKey
    public var name: String
    public var kind: MicroTargetKind
    /// Target value in canonical storage units (mg, or mcg for
    /// vitamins D/B12). Nil when the inputs cannot determine it.
    public var value: Double?
    /// Display unit for the target and the consumed value.
    public var unit: String
    /// Multiplier applied to the consumed value for display, so
    /// vitamin D's mcg consumption reads against its IU target.
    public var consumedDisplayScale: Double
    /// Display form of the target ("28g+", "< 300mg", "90mg",
    /// "600 IU"); "" when there is no target.
    public var displayTarget: String
}

/// Recommended portions for the twelve breakdown rows beyond
/// calories and macros, in reference section order: Other
/// Nutrients (fiber, cholesterol, sugar), Vitamins (C, D, B12),
/// Minerals (calcium, iron, magnesium, potassium, sodium, zinc).
/// Pure: the caller supplies the profile inputs; nothing is read.
public func microTargets(sex: Sex?, ageYears: Int?, calorieCenter: Double?) -> [MicroTarget] {
    // Adult DRI bands start at 19; a known younger age gets NO
    // target at all (Patch 206, W2-13) rather than an adult one.
    let adultAge: Int? = ageYears.flatMap { $0 >= 19 ? $0 : nil }
    let isKnownMinor = ageYears.map { $0 < 19 } ?? false

    let fiberValue: Double? = isKnownMinor ? nil : calorieCenter.map { (14 * $0 / 1000).rounded() }
    let fiber = MicroTarget(
        key: .fiber, name: "Fiber", kind: .minimum,
        value: fiberValue, unit: "g", consumedDisplayScale: 1,
        displayTarget: fiberValue.map { "\($0.cleanNumber)g+" } ?? ""
    )
    let cholesterol = MicroTarget(
        key: .cholesterol, name: "Cholesterol", kind: .limit,
        value: isKnownMinor ? nil : 300, unit: "mg", consumedDisplayScale: 1,
        displayTarget: isKnownMinor ? "" : "< 300mg"
    )
    let sugar = MicroTarget(
        key: .sugar, name: "Sugar", kind: .none,
        value: nil, unit: "g", consumedDisplayScale: 1,
        displayTarget: ""
    )

    let vitaminCValue: Double? = isKnownMinor ? nil : sex.map { $0 == .male ? 90 : 75 }
    let vitaminC = MicroTarget(
        key: .vitaminC, name: "Vitamin C", kind: .single,
        value: vitaminCValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: vitaminCValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let vitaminDValue: Double? = adultAge.map { $0 >= 71 ? 20 : 15 }
    let vitaminD = MicroTarget(
        key: .vitaminD, name: "Vitamin D", kind: .single,
        value: vitaminDValue, unit: "IU", consumedDisplayScale: 40,
        displayTarget: vitaminDValue.map { "\(($0 * 40).cleanNumber) IU" } ?? ""
    )
    let vitaminB12 = MicroTarget(
        key: .vitaminB12, name: "Vitamin B12", kind: .single,
        value: isKnownMinor ? nil : 2.4, unit: "mcg", consumedDisplayScale: 1,
        displayTarget: isKnownMinor ? "" : "2.4mcg"
    )

    let calciumValue: Double? = {
        guard let sex, let age = adultAge else { return nil }
        if age >= 71 { return 1200 }
        if sex == .female, age >= 51 { return 1200 }
        return 1000
    }()
    let calcium = MicroTarget(
        key: .calcium, name: "Calcium", kind: .single,
        value: calciumValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: calciumValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let ironValue: Double? = {
        guard let sex, let age = adultAge else { return nil }
        if sex == .male { return 8 }
        return age >= 51 ? 8 : 18
    }()
    let iron = MicroTarget(
        key: .iron, name: "Iron", kind: .single,
        value: ironValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: ironValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let magnesiumValue: Double? = {
        guard let sex, let age = adultAge else { return nil }
        if sex == .male { return age <= 30 ? 400 : 420 }
        return age <= 30 ? 310 : 320
    }()
    let magnesium = MicroTarget(
        key: .magnesium, name: "Magnesium", kind: .single,
        value: magnesiumValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: magnesiumValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let potassiumValue: Double? = isKnownMinor ? nil : sex.map { $0 == .male ? 3400 : 2600 }
    let potassium = MicroTarget(
        key: .potassium, name: "Potassium", kind: .single,
        value: potassiumValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: potassiumValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let sodium = MicroTarget(
        key: .sodium, name: "Sodium", kind: .limit,
        value: isKnownMinor ? nil : 2300, unit: "mg", consumedDisplayScale: 1,
        displayTarget: isKnownMinor ? "" : "< 2300mg"
    )
    let zincValue: Double? = isKnownMinor ? nil : sex.map { $0 == .male ? 11 : 8 }
    let zinc = MicroTarget(
        key: .zinc, name: "Zinc", kind: .single,
        value: zincValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: zincValue.map { "\($0.cleanNumber)mg" } ?? ""
    )

    return [fiber, cholesterol, sugar, vitaminC, vitaminD, vitaminB12,
            calcium, iron, magnesium, potassium, sodium, zinc]
}
