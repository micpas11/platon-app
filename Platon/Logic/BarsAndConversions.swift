import Foundation

// MARK: - Bars and conversions
//
// Progress-bar scale, Remaining/over text, unit conversions, and the
// serving-weight bridge between servings and grams. Foundation only:
// no SwiftUI, no SwiftData, no persistence, no user data.
//
// Bar scale rule (prototype rule, preserved): 100% fill is the TOP of
// the target range. A value above the top fills the bar completely;
// the overage is carried by the badge/colour and by remainingText,
// never by overflowing the bar.
//
// Serving-weight bridge: a serving weight in grams is NEVER guessed.
// When it is missing or not positive, both bridge functions return
// nil and the caller must show the weight as not listed.

/// Bar fill in 0...1: value / topOfRange, clamped. A non-positive top
/// of range yields 0 rather than dividing by zero or going negative.
public func barFill(value: Double, topOfRange: Double) -> Double {
    guard topOfRange > 0 else { return 0 }
    return min(max(value / topOfRange, 0), 1)
}

/// Amount text for `remainingText`: the same `Double.cleanNumber`
/// formatting every other number in the app uses — whole numbers
/// without a decimal part, otherwise one decimal place
/// ("30", "0.5", "125.5"). `cleanNumber` is defined in
/// `Platon/Design/Design.swift` in the same module; delegating to
/// it keeps this text identical to the neighbouring numbers on the
/// Nutrition cards instead of a second formatting rule drifting
/// apart from them.
///
/// DESIGN-CONSISTENCY decision (Patch 22, coordinator decision —
/// not an accidental-bug fix): the previous two-decimal format
/// ("2508.82", "0.75") was deliberate formatting, but it diverged
/// from `cleanNumber` on the same cards.
private func barAmountText(_ value: Double) -> String {
    // Patch 263: macro amounts round to the nearest whole
    // number. The difference is computed from unrounded values
    // by the caller, then rounded here for display only.
    value.macroWholeNumber
}

/// Remaining/over text for a consumed amount against the top of its
/// target range. Over the top: "<over> <unit> over". Under the top:
/// "<remaining> <unit> remaining". Exactly at the top:
/// "0 <unit> remaining". Amounts use `Double.macroWholeNumber`
/// (whole, rounded to nearest — Patch 263) via `barAmountText`,
/// computed from the unrounded difference, so consumed +
/// remaining can still read 1 off the top when each rounds
/// independently.
public func remainingText(consumed: Double, top: Double, unit: String) -> String {
    if consumed > top {
        return "\(barAmountText(consumed - top)) \(unit) over"
    }
    if consumed < top {
        return "\(barAmountText(top - consumed)) \(unit) remaining"
    }
    return "0 \(unit) remaining"
}

/// Patch 120 (Q4, Hydration-style reconversion): when the user switches
/// between two units that DO convert, the amount is reconverted through the
/// same scale engine that prices the portion, instead of the number being
/// carried over unchanged. The new amount is the old amount's scale value
/// divided by one new unit's scale value (i.e. the pivot is listed servings,
/// exactly as `scaleForAmount` prices a quantity). Returns `nil` when the
/// two units are the same or either unit has no scale — callers keep the
/// text untouched and switch the unit only, which is the pre-120 behavior.
/// Never guesses: a unit with no conversion data yields `nil`, never a
/// fabricated value.
public func reconvertedAmount(
    amount: Double,
    fromUnit: String,
    toUnit: String,
    serving: Double,
    servingUnit: String,
    servingWeightGrams: Double?,
    unitWeightsGrams: [String: Double]? = nil
) -> Double? {
    guard fromUnit != toUnit else { return nil }
    // The same call shape `scaledSavedMealItem` uses: the
    // per-unit mass weight is passed explicitly so the mass
    // branch pivots directly; household/volume units fall
    // through to their own branches inside `scaleForAmount`.
    guard let fromScale = scaleForAmount(
        amount: amount,
        selectedUnit: fromUnit,
        serving: serving,
        servingUnit: servingUnit,
        servingWeightGrams: servingWeightGrams,
        gramsPerUnit: gramsPerMassUnit(fromUnit),
        unitWeightsGrams: unitWeightsGrams
    ), let toScale = scaleForAmount(
        amount: 1,
        selectedUnit: toUnit,
        serving: serving,
        servingUnit: servingUnit,
        servingWeightGrams: servingWeightGrams,
        gramsPerUnit: gramsPerMassUnit(toUnit),
        unitWeightsGrams: unitWeightsGrams
    ), toScale > 0 else { return nil }
    return fromScale / toScale
}

// MARK: - Unit conversions

/// Pounds to kilograms (1 lb = 0.45359237 kg).
public func lbsToKg(_ pounds: Double) -> Double {
    pounds * 0.45359237
}

/// Patch 419: the one display-weight conversion (was six
/// identical private copies). Stored weights are pounds;
/// metric display converts, never relabels.
public func displayWeight(_ lbs: Double, isMetric: Bool) -> Double {
    isMetric ? lbsToKg(lbs) : lbs
}

/// Patch 419: zero-padded mm:ss ("01:30") — rest countdown,
/// rest wheel, wrap-up holds. One copy (was three).
public func mmssPadded(_ seconds: Int) -> String {
    "\(String(format: "%02d", seconds / 60)):\(String(format: "%02d", seconds % 60))"
}

/// Patch 419: non-padded m:ss ("1:30") — foot label, timed
/// Previous/hold cells. Deliberately distinct from
/// `mmssPadded`; both formats are settled display rules.
public func mmssShort(_ seconds: Int) -> String {
    "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
}

/// Kilograms to pounds.
public func kgToLbs(_ kilograms: Double) -> Double {
    kilograms / 0.45359237
}

/// Inches to centimetres (1 in = 2.54 cm).
public func inchesToCm(_ inches: Double) -> Double {
    inches * 2.54
}

/// Centimetres to inches.
public func cmToInches(_ centimetres: Double) -> Double {
    centimetres / 2.54
}

/// Miles to kilometres (1 mi = 1.60934 km).
public func milesToKm(_ miles: Double) -> Double {
    miles * 1.60934
}

/// Fluid ounces to millilitres (1 fl oz = 29.5735 ml).
public func ozToMl(_ fluidOunces: Double) -> Double {
    fluidOunces * 29.5735
}

/// Cups to millilitres (1 cup = 236.588 ml).
public func cupsToMl(_ cups: Double) -> Double {
    cups * 236.588
}

/// Tablespoons to millilitres (1 tbsp = 14.7868 ml).
public func tbspToMl(_ tablespoons: Double) -> Double {
    tablespoons * 14.7868
}

/// Teaspoons to millilitres (1 tsp = 4.92892 ml).
public func tspToMl(_ teaspoons: Double) -> Double {
    teaspoons * 4.92892
}

// Patch 158 (W6-06): the long-form aliases tablespoonsToMl,
// teaspoonsToMl and fluidOuncesToMl were deleted — whole-tree
// grep showed zero callers; the short forms above stay, and
// flOzToMl below stays (test-only).
/// Fluid ounces to millilitres; alias of ozToMl.
public func flOzToMl(_ fluidOunces: Double) -> Double {
    ozToMl(fluidOunces)
}

// MARK: - Serving-weight bridge

/// Grams for a number of servings, given the serving weight in grams.
/// Returns nil when `servingWeightGrams` is nil or not positive: the
/// weight is never guessed.
public func gramsForServings(_ servings: Double, servingWeightGrams: Double?) -> Double? {
    guard let servingWeightGrams, servingWeightGrams > 0 else { return nil }
    return servings * servingWeightGrams
}

/// Servings for a weight in grams, given the serving weight in grams.
/// Returns nil when `servingWeightGrams` is nil or not positive: the
/// weight is never guessed.
public func servingsForGrams(_ grams: Double, servingWeightGrams: Double?) -> Double? {
    guard let servingWeightGrams, servingWeightGrams > 0 else { return nil }
    return grams / servingWeightGrams
}

/// Verified grams in one unit of a named household unit, from the
/// food's own `unitWeightsGrams` (Patch 93.1). Keys are matched
/// case-insensitively and trimmed; a non-positive stored weight is
/// ignored, never used. Nil when the food carries no verified
/// weight for that unit.
public func gramsPerHouseholdUnit(_ unit: String, unitWeightsGrams: [String: Double]?) -> Double? {
    guard let unitWeightsGrams else { return nil }
    let wanted = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    for (key, value) in unitWeightsGrams {
        if key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted,
           value > 0, value.isFinite {
            return value
        }
    }
    return nil
}

/// Grams in ONE listed serving, from every verified datum the food
/// carries, in priority order: the explicit serving weight; the
/// listed serving expressed in a mass unit (pure unit math, no
/// data needed — 100 g is 100 g); the listed serving expressed in
/// a weighted household unit. Nil means no verified
/// grams-per-serving exists and mass/household conversion is
/// honestly unavailable.
public func gramsPerListedServing(
    serving: Double,
    servingUnit: String,
    servingWeightGrams: Double?,
    unitWeightsGrams: [String: Double]? = nil
) -> Double? {
    if let servingWeightGrams, servingWeightGrams > 0, servingWeightGrams.isFinite {
        return servingWeightGrams
    }
    if let perUnit = gramsPerMassUnit(servingUnit), perUnit > 0, perUnit.isFinite {
        let grams = serving * perUnit
        guard grams > 0, grams.isFinite else { return nil }
        return grams
    }
    if let perUnit = gramsPerHouseholdUnit(servingUnit, unitWeightsGrams: unitWeightsGrams) {
        let grams = serving * perUnit
        guard grams > 0, grams.isFinite else { return nil }
        return grams
    }
    return nil
}

// MARK: - Food amount scale

/// Grams in ONE unit of `unit` for a food listed as
/// (`serving` × `servingUnit`, `servingWeightGrams` grams per
/// listed serving), derived from the shared scale engine
/// itself (Patch 93.4): the scale of one unit is its fraction
/// of a listed serving, times the grams in a listed serving —
/// so the result always agrees with the numbers the Add Food
/// page computes for the same portion. Nil when the engine
/// cannot convert one unit (no verified bridge): never
/// guessed. Used to resolve a snapshot's per-unit weight at
/// construction time, when the listed serving is known.
public func gramsInOneUnit(
    unit: String,
    serving: Double,
    servingUnit: String,
    servingWeightGrams: Double?,
    unitWeightsGrams: [String: Double]? = nil
) -> Double? {
    guard let scale = scaleForAmount(
        amount: 1,
        selectedUnit: unit,
        serving: serving,
        servingUnit: servingUnit,
        servingWeightGrams: servingWeightGrams,
        gramsPerUnit: gramsPerMassUnit(unit),
        unitWeightsGrams: unitWeightsGrams
    ), let gramsPerListed = gramsPerListedServing(
        serving: serving,
        servingUnit: servingUnit,
        servingWeightGrams: servingWeightGrams,
        unitWeightsGrams: unitWeightsGrams
    ) else { return nil }
    let grams = scale * gramsPerListed
    guard grams > 0, grams.isFinite else { return nil }
    return grams
}

/// Scale factor from a chosen amount/unit to one listed serving, for
/// Add Food. Nutrients in `FoodItem` are per ONE listed serving
/// (`serving` in `servingUnit`), and `servingWeightGrams` is the
/// grams in ONE listed serving — so `servingsForGrams` already
/// returns listed servings and must NOT be divided by `serving`
/// again (that double division under-scaled mass amounts ~100x for
/// foods whose serving is 100 g).
///
/// - `gramsPerUnit`: grams in one unit of the chosen unit, or nil
///   when the chosen unit is not a weight unit (the caller resolves
///   it from its weight-unit table). Nil serving weight means the
///   mass branch is honestly unavailable: it is never guessed from
///   the serving unit — except when the listed serving itself is
///   expressed in a mass unit, where grams-per-serving is pure
///   unit math (see `gramsPerListedServing`).
/// - `unitWeightsGrams`: the food's verified grams per household
///   unit (Patch 93.1). When present, a household-unit amount is
///   pivoted through grams: amount × grams-per-unit ÷
///   grams-per-listed-serving. Without it, household-unit amounts
///   convert only to the listed serving unit itself.
/// - The volume branch divides by `serving` because `mlPerVolumeUnit`
///   gives millilitres per ONE unit, not per listed serving.
/// - The "serving" unit (Patch 197): one serving is one listed
///   serving by definition, so its scale is the amount itself,
///   gated on a verified grams-per-listed-serving existing.
/// Returns nil for any non-positive or non-finite amount, serving,
/// divisor, or result, so no infinite scale can ever be produced.
public func scaleForAmount(
    amount: Double,
    selectedUnit: String,
    serving: Double,
    servingUnit: String,
    servingWeightGrams: Double?,
    gramsPerUnit: Double?,
    unitWeightsGrams: [String: Double]? = nil
) -> Double? {
    guard amount > 0, amount.isFinite else { return nil }
    guard serving > 0, serving.isFinite else { return nil }
    let perListedServing = gramsPerListedServing(
        serving: serving, servingUnit: servingUnit,
        servingWeightGrams: servingWeightGrams, unitWeightsGrams: unitWeightsGrams
    )
    let result: Double?
    if selectedUnit == servingUnit {
        result = amount / serving
    } else if let gramsPerUnit, gramsPerUnit > 0, gramsPerUnit.isFinite,
              let servings = servingsForGrams(amount * gramsPerUnit, servingWeightGrams: perListedServing) {
        result = servings
    } else if let chosenGramsPerUnit = gramsPerHouseholdUnit(selectedUnit, unitWeightsGrams: unitWeightsGrams)
                ?? gramsPerMassUnit(selectedUnit),
              chosenGramsPerUnit > 0, chosenGramsPerUnit.isFinite,
              let servings = servingsForGrams(amount * chosenGramsPerUnit, servingWeightGrams: perListedServing) {
        // Household-unit pivot (Patch 93.1): a verified per-unit
        // weight turns the chosen amount into grams, and
        // grams-per-listed-serving turns grams into servings.
        // This is the branch that lets peanut butter log as both
        // grams and tablespoons with identical macros.
        result = servings
    } else if selectedUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "serving",
              let perListed = perListedServing, perListed > 0, perListed.isFinite {
        // "Serving" unit (Patch 197): one serving IS one listed
        // serving by definition, so the scale is the amount
        // itself — 3 servings of a 28 g-serving food is 3
        // listed servings. This branch runs only when the
        // household branch above did not: a `unitWeightsGrams`
        // "serving" entry (verified per-unit data) keeps its
        // own pivot. The `perListed` gate is the honesty
        // check: with no verified grams-per-listed-serving
        // from any datum, the amount cannot convert and falls
        // through to nil below.
        result = amount
    } else if let selectedMl = mlPerVolumeUnit(selectedUnit),
              selectedMl > 0, selectedMl.isFinite,
              let servingMl = mlPerVolumeUnit(servingUnit),
              servingMl > 0, servingMl.isFinite {
        result = (amount * selectedMl / servingMl) / serving
    } else {
        result = nil
    }
    guard let result, result > 0, result.isFinite else { return nil }
    return result
}

// MARK: - Volume units

/// Millilitres in one unit of a volume unit, or nil when the unit is
/// not a volume unit. Volume-to-volume conversion is exact (both
/// sides are volumes). Volume-to-mass conversion is offered ONLY
/// through a food's verified `unitWeightsGrams` (Patch 93.1: the
/// per-unit weight IS the density datum for that unit); without
/// one it is never approximated. Patch 93.3: litres ("l") and the
/// plural serving-unit form "cups" (23 bundled entries serve in
/// cups — e.g. spinach, rice — genuinely volume servings) join
/// the canonical volume units; both are exact unit semantics,
/// not density data.
public func mlPerVolumeUnit(_ unit: String) -> Double? {
    switch unit {
    case "ml": return 1
    case "l": return 1000
    case "fl oz": return 29.5735
    case "cup", "cups": return 236.588
    case "tbsp": return 14.7868
    case "tsp": return 4.92892
    default: return nil
    }
}

/// Whether a unit string is one of the volume units above.
public func isVolumeUnit(_ unit: String) -> Bool {
    mlPerVolumeUnit(unit) != nil
}
