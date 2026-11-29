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
    value.cleanNumber
}

/// Remaining/over text for a consumed amount against the top of its
/// target range. Over the top: "<over> <unit> over". Under the top:
/// "<remaining> <unit> remaining". Exactly at the top:
/// "0 <unit> remaining". Amounts use `Double.cleanNumber` (whole or
/// one decimal) via `barAmountText`, matching every other number
/// on the Nutrition cards.
public func remainingText(consumed: Double, top: Double, unit: String) -> String {
    if consumed > top {
        return "\(barAmountText(consumed - top)) \(unit) over"
    }
    if consumed < top {
        return "\(barAmountText(top - consumed)) \(unit) remaining"
    }
    return "0 \(unit) remaining"
}

// MARK: - Unit conversions

/// Pounds to kilograms (1 lb = 0.45359237 kg).
public func lbsToKg(_ pounds: Double) -> Double {
    pounds * 0.45359237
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

/// Tablespoons to millilitres; long-form alias of tbspToMl.
public func tablespoonsToMl(_ tablespoons: Double) -> Double {
    tbspToMl(tablespoons)
}

/// Teaspoons to millilitres (1 tsp = 4.92892 ml).
public func tspToMl(_ teaspoons: Double) -> Double {
    teaspoons * 4.92892
}

/// Teaspoons to millilitres; long-form alias of tspToMl.
public func teaspoonsToMl(_ teaspoons: Double) -> Double {
    tspToMl(teaspoons)
}

/// Fluid ounces to millilitres; alias of ozToMl.
public func flOzToMl(_ fluidOunces: Double) -> Double {
    ozToMl(fluidOunces)
}

/// Fluid ounces to millilitres; long-form alias of ozToMl.
public func fluidOuncesToMl(_ fluidOunces: Double) -> Double {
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

// MARK: - Food amount scale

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
///   the serving unit.
/// - The volume branch divides by `serving` because `mlPerVolumeUnit`
///   gives millilitres per ONE unit, not per listed serving.
/// Returns nil for any non-positive or non-finite amount, serving,
/// divisor, or result, so no infinite scale can ever be produced.
public func scaleForAmount(
    amount: Double,
    selectedUnit: String,
    serving: Double,
    servingUnit: String,
    servingWeightGrams: Double?,
    gramsPerUnit: Double?
) -> Double? {
    guard amount > 0, amount.isFinite else { return nil }
    guard serving > 0, serving.isFinite else { return nil }
    let result: Double?
    if selectedUnit == servingUnit {
        result = amount / serving
    } else if let gramsPerUnit, gramsPerUnit > 0, gramsPerUnit.isFinite,
              let servings = servingsForGrams(amount * gramsPerUnit, servingWeightGrams: servingWeightGrams) {
        result = servings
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
/// sides are volumes); volume-to-mass conversion is NOT offered
/// anywhere in the app, because it needs the food's density, which
/// no bundled or fetched food record carries. Never approximate it.
public func mlPerVolumeUnit(_ unit: String) -> Double? {
    switch unit {
    case "ml": return 1
    case "fl oz": return 29.5735
    case "cup": return 236.588
    case "tbsp": return 14.7868
    case "tsp": return 4.92892
    default: return nil
    }
}

/// Whether a unit string is one of the volume units above.
public func isVolumeUnit(_ unit: String) -> Bool {
    mlPerVolumeUnit(unit) != nil
}
