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

private func barAmountText(_ value: Double) -> String {
    // Two decimals, then trailing zeros and a trailing point are
    // stripped, so whole numbers print without a decimal part
    // ("30", not "30.00") and halves print compactly ("0.5").
    var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    while text.hasSuffix("0") {
        text.removeLast()
    }
    if text.hasSuffix(".") {
        text.removeLast()
    }
    return text
}

/// Remaining/over text for a consumed amount against the top of its
/// target range. Over the top: "<over> <unit> over". Under the top:
/// "<remaining> <unit> remaining". Exactly at the top:
/// "0 <unit> remaining".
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
