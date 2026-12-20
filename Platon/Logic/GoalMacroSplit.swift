import Foundation

/// Goal percentage splits for the calorie-override path ONLY (Patch 49).
///
/// When the user enters their own calorie target on the Nutrition
/// targets page, blank macro fields are worked out from the goal
/// percentage split, adjusted to the entered calories. The
/// recommendation engine (`macroTargets` in TDEE.swift) is NOT
/// involved: it derives ranges from body weight, which is the wrong
/// shape for "same split, new calorie target".
///
/// The three splits below are ASSISTANT-CHOSEN defaults, flagged for
/// the user's correction: each sits inside the ranges the user cited
/// Nov 30, 2026 (fat loss 30–40% protein / 30–40% carbs / 20–30%
/// fat; muscle gain 25–35% / 40–50% / 20–30%; maintenance 20–30% /
/// 40–55% / 25–35%) and each sums to 100%. Correcting a split is a
/// one-line change to the constant below; nothing else reads these
/// percentages. The split is picked from the stored goal value the
/// recommendation already uses (`Profile.goal`); an unset/unknown
/// goal falls back to the maintenance split.
public struct GoalMacroSplit {
    /// Share of calories from protein, 0...1.
    public let proteinPct: Double
    /// Share of calories from carbs, 0...1.
    public let carbsPct: Double
    /// Share of calories from fat, 0...1.
    public let fatPct: Double

    /// Fat loss: 40% protein, 30% carbs, 30% fat.
    public static let fatLoss = GoalMacroSplit(proteinPct: 0.40, carbsPct: 0.30, fatPct: 0.30)
    /// Muscle gain: 30% protein, 45% carbs, 25% fat.
    public static let muscleGain = GoalMacroSplit(proteinPct: 0.30, carbsPct: 0.45, fatPct: 0.25)
    /// Maintenance: 25% protein, 45% carbs, 30% fat.
    public static let maintenance = GoalMacroSplit(proteinPct: 0.25, carbsPct: 0.45, fatPct: 0.30)

    /// The split for a goal. `nil` (unset/unknown) falls back to the
    /// maintenance split.
    public static func split(for goal: Goal?) -> GoalMacroSplit {
        switch goal {
        case .loseFat:
            return .fatLoss
        case .leanBulk:
            return .muscleGain
        case .maintain, nil:
            return .maintenance
        }
    }

    /// Whole-gram macros for a calorie target under this split.
    /// Protein rounds from its calorie share, fat rounds from its
    /// calorie share, and carbs take the remainder, so the grams
    /// sum back to the target (up to rounding): protein =
    /// round(cal × proteinPct / 4), fat = round(cal × fatPct / 9),
    /// carbs = round((cal − 4·protein − 9·fat) / 4).
    public func macros(calories: Int) -> (protein: Int, carbs: Int, fat: Int) {
        let calories = max(0, calories)
        let protein = Int((Double(calories) * proteinPct / 4).rounded())
        let fat = Int((Double(calories) * fatPct / 9).rounded())
        let carbs = max(0, Int((Double(calories - 4 * protein - 9 * fat) / 4).rounded()))
        return (protein: protein, carbs: carbs, fat: fat)
    }
}
