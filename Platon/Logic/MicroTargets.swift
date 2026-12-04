import Foundation

// MARK: - MicroTargets (Patch 99)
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
// Ages under 19 have no adult DRI: age-banded targets return
// nil there. A target returns nil whenever its required inputs
// (sex and/or age) are missing, exactly like `PlatonTargets` —
// the row then shows consumed values only, never an invented
// target.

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
    // Adult DRI bands start at 19; younger ages get no
    // age-banded target rather than a wrong one.
    let adultAge: Int? = ageYears.flatMap { $0 >= 19 ? $0 : nil }

    let fiberValue: Double? = calorieCenter.map { (14 * $0 / 1000).rounded() }
    let fiber = MicroTarget(
        key: .fiber, name: "Fiber", kind: .minimum,
        value: fiberValue, unit: "g", consumedDisplayScale: 1,
        displayTarget: fiberValue.map { "\($0.cleanNumber)g+" } ?? ""
    )
    let cholesterol = MicroTarget(
        key: .cholesterol, name: "Cholesterol", kind: .limit,
        value: 300, unit: "mg", consumedDisplayScale: 1,
        displayTarget: "< 300mg"
    )
    let sugar = MicroTarget(
        key: .sugar, name: "Sugar", kind: .none,
        value: nil, unit: "g", consumedDisplayScale: 1,
        displayTarget: ""
    )

    let vitaminCValue: Double? = sex.map { $0 == .male ? 90 : 75 }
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
        value: 2.4, unit: "mcg", consumedDisplayScale: 1,
        displayTarget: "2.4mcg"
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
    let potassiumValue: Double? = sex.map { $0 == .male ? 3400 : 2600 }
    let potassium = MicroTarget(
        key: .potassium, name: "Potassium", kind: .single,
        value: potassiumValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: potassiumValue.map { "\($0.cleanNumber)mg" } ?? ""
    )
    let sodium = MicroTarget(
        key: .sodium, name: "Sodium", kind: .limit,
        value: 2300, unit: "mg", consumedDisplayScale: 1,
        displayTarget: "< 2300mg"
    )
    let zincValue: Double? = sex.map { $0 == .male ? 11 : 8 }
    let zinc = MicroTarget(
        key: .zinc, name: "Zinc", kind: .single,
        value: zincValue, unit: "mg", consumedDisplayScale: 1,
        displayTarget: zincValue.map { "\($0.cleanNumber)mg" } ?? ""
    )

    return [fiber, cholesterol, sugar, vitaminC, vitaminD, vitaminB12,
            calcium, iron, magnesium, potassium, sodium, zinc]
}
