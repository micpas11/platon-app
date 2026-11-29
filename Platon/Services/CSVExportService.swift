import Foundation

/// CSV export: one CSV per section, RFC 4180 escaping, headers only
/// when a section is empty. Callers pass in the arrays to export; this
/// service never reads SwiftData itself, so it stays testable and
/// free of invented data.
enum CSVExportService {
    struct ExportFile {
        let filename: String
        let csv: String
    }

    static func exportFiles(
        weighIns: [WeighIn],
        foodEntries: [FoodEntry],
        sessions: [WorkoutSession],
        hydrationEntries: [HydrationEntry],
        photoSets: [ProgressPhotoSet],
        activities: [ActivityLog] = [],
        checkIns: [CheckInRecord] = [],
        cycleStates: [CycleState] = [],
        profiles: [Profile] = [],
        customFoods: [CustomFood] = [],
        savedMeals: [SavedMeal] = []
    ) -> [ExportFile] {
        [
            ExportFile(filename: "weigh-ins.csv", csv: weighInsCSV(weighIns)),
            ExportFile(filename: "food-entries.csv", csv: foodEntriesCSV(foodEntries)),
            ExportFile(filename: "workouts.csv", csv: workoutsCSV(sessions)),
            ExportFile(filename: "hydration.csv", csv: hydrationCSV(hydrationEntries)),
            ExportFile(filename: "tape-measurements.csv", csv: tapeCSV(photoSets)),
            ExportFile(filename: "activities.csv", csv: activitiesCSV(activities)),
            ExportFile(filename: "check-ins.csv", csv: checkInsCSV(checkIns)),
            ExportFile(filename: "cycle-starts.csv", csv: cycleStartsCSV(cycleStates)),
            ExportFile(filename: "profile-targets.csv", csv: profileCSV(profiles)),
            ExportFile(filename: "custom-foods.csv", csv: customFoodsCSV(customFoods)),
            ExportFile(filename: "saved-meals.csv", csv: savedMealsCSV(savedMeals)),
        ]
    }

    // MARK: - Sections

    static func weighInsCSV(_ weighIns: [WeighIn]) -> String {
        var rows = ["date,weight_lbs,period_started"]
        for entry in weighIns.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(entry.date),
                number(entry.weightLbs),
                entry.periodStarted ? "true" : "false",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func foodEntriesCSV(_ entries: [FoodEntry]) -> String {
        var rows = ["date,meal,food,brand,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,serving_amount,serving_unit,serving_weight_grams,is_custom"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(entry.date),
                entry.meal.rawValue,
                entry.foodName,
                entry.brand ?? "",
                number(entry.calories),
                number(entry.protein),
                number(entry.carbs),
                number(entry.fat),
                optionalNumber(entry.fiber),
                optionalNumber(entry.sugar),
                optionalNumber(entry.sodium),
                number(entry.servingAmount),
                entry.servingUnit,
                optionalNumber(entry.servingWeightGrams),
                entry.isCustom ? "true" : "false",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func workoutsCSV(_ sessions: [WorkoutSession]) -> String {
        var rows = ["date,workout_name,duration_minutes,exercise,set_index,set_type,weight_lbs,reps,effort,is_complete"]
        for session in sessions.sorted(by: { $0.date < $1.date }) {
            if session.exercises.isEmpty {
                rows.append([isoDate(session.date), session.workoutName,
                             optionalInt(session.durationMinutes), "", "", "", "", "", "", ""]
                    .map(escape).joined(separator: ","))
            }
            for exercise in session.exercises {
                if exercise.sets.isEmpty {
                    // A set-less exercise still gets a placeholder
                    // row, so it does not silently disappear.
                    rows.append([isoDate(session.date), session.workoutName,
                                 optionalInt(session.durationMinutes), exercise.exerciseName,
                                 "", "", "", "", "", ""]
                        .map(escape).joined(separator: ","))
                }
                for (index, set) in exercise.sets.enumerated() {
                    rows.append([
                        isoDate(session.date),
                        session.workoutName,
                        optionalInt(session.durationMinutes),
                        exercise.exerciseName,
                        String(index + 1),
                        String(describing: set.type),
                        number(set.weight),
                        String(set.reps),
                        set.effort?.rawValue ?? "",
                        set.isComplete ? "true" : "false",
                    ].map(escape).joined(separator: ","))
                }
            }
        }
        return rows.joined(separator: "\n")
    }

    static func hydrationCSV(_ entries: [HydrationEntry]) -> String {
        var rows = ["date,drink,amount_oz,is_custom_drink"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(entry.date),
                entry.drinkName,
                number(entry.amountOz),
                entry.isCustomDrink ? "true" : "false",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func tapeCSV(_ photoSets: [ProgressPhotoSet]) -> String {
        var rows = ["date,site,first,second,unit,note"]
        for set in photoSets.sorted(by: { $0.date < $1.date }) {
            for tape in set.tapeMeasurements {
                rows.append([
                    isoDate(set.date),
                    tape.site,
                    number(tape.first),
                    number(tape.second),
                    tape.unit,
                    set.note ?? "",
                ].map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    /// Cardio and other activities logged via Add Activity
    /// (ActivityLog): every stored field, blanks for values that
    /// were not recorded ("not listed" is a UI phrase; CSV uses
    /// an empty field for a missing value).
    static func activitiesCSV(_ activities: [ActivityLog]) -> String {
        var rows = ["date,kind,custom_text,duration_minutes,calories,distance,distance_unit,avg_watts,avg_speed,incline,avg_hr,note"]
        for activity in activities.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(activity.date),
                activity.kind.rawValue,
                activity.customText ?? "",
                optionalNumber(activity.durationMinutes),
                optionalNumber(activity.calories),
                optionalNumber(activity.distance),
                activity.distanceUnit,
                optionalNumber(activity.avgWatts),
                optionalNumber(activity.avgSpeed),
                optionalNumber(activity.incline),
                optionalNumber(activity.avgHR),
                activity.note ?? "",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Weekly check-ins. The calorie column is headed "suggested":
    /// recording a suggestion never changed a calorie target (the
    /// stored field predates the wording fix and keeps its name).
    static func checkInsCSV(_ checkIns: [CheckInRecord]) -> String {
        var rows = ["week_start_date,verdict,suggested_calorie_change"]
        for record in checkIns.sorted(by: { $0.weekStartDate < $1.weekStartDate }) {
            rows.append([
                isoDate(record.weekStartDate),
                record.verdict,
                optionalInt(record.appliedCalorieChange),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Logged period starts, one row per start. The state's current
    /// average cycle length repeats on each of its rows.
    static func cycleStartsCSV(_ cycleStates: [CycleState]) -> String {
        var rows = ["start_date,average_cycle_length_days"]
        for state in cycleStates {
            for start in state.periodStarts.sorted() {
                rows.append([
                    isoDate(start),
                    optionalInt(state.averageCycleLengthDays),
                ].map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    /// Profile and nutrition/mesocycle targets: stored fields only,
    /// empty fields for values never set. One row per saved profile
    /// (normally one).
    static func profileCSV(_ profiles: [Profile]) -> String {
        var rows = ["first_name,sex,age_years,height_inches,weight_lbs,goal,pace_lbs_per_week,activity_level,units_weight,units_length,units_distance,week_start,check_in_weekday,hydration_goal_oz,custom_calorie_center,custom_protein_top,custom_carbs_top,custom_fat_top,mesocycle_enabled,mesocycle_hard_weeks,mesocycle_deload_reps_pct,mesocycle_deload_sets_pct,mesocycle_deload_weight_pct,dexa_enabled,dexa_date,cycle_tracking_enabled,cycle_discreet_mode,health_sync_enabled,created_at"]
        for profile in profiles.sorted(by: { $0.createdAt < $1.createdAt }) {
            rows.append([
                profile.firstName,
                profile.sex?.rawValue ?? "",
                optionalInt(profile.ageYears),
                optionalNumber(profile.heightInches),
                optionalNumber(profile.weightLbs),
                profile.goal.rawValue,
                number(profile.paceLbsPerWeek),
                profile.activityLevel.rawValue,
                profile.unitsWeight.rawValue,
                profile.unitsLength.rawValue,
                profile.unitsDistance.rawValue,
                profile.weekStart.rawValue,
                String(profile.checkInWeekday),
                number(profile.hydrationGoalOz),
                optionalNumber(profile.customCalorieCenter),
                optionalNumber(profile.customProteinTop),
                optionalNumber(profile.customCarbsTop),
                optionalNumber(profile.customFatTop),
                profile.mesocycleEnabled ? "true" : "false",
                String(profile.mesocycleHardWeeks),
                number(profile.mesocycleDeloadRepsPct),
                number(profile.mesocycleDeloadSetsPct),
                number(profile.mesocycleDeloadWeightPct),
                profile.dexaEnabled ? "true" : "false",
                optionalDate(profile.dexaDate),
                profile.cycleTrackingEnabled ? "true" : "false",
                profile.cycleDiscreetMode ? "true" : "false",
                profile.healthSyncEnabled ? "true" : "false",
                isoDate(profile.createdAt),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func customFoodsCSV(_ customFoods: [CustomFood]) -> String {
        var rows = ["name,brand,serving_amount,serving_unit,serving_weight_grams,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,barcode"]
        for food in customFoods.sorted(by: { $0.name < $1.name }) {
            rows.append([
                food.name,
                food.brand ?? "",
                number(food.servingAmount),
                food.servingUnit,
                optionalNumber(food.servingWeightGrams),
                number(food.calories),
                number(food.protein),
                number(food.carbs),
                number(food.fat),
                optionalNumber(food.fiber),
                optionalNumber(food.sugar),
                optionalNumber(food.sodium),
                food.barcode ?? "",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Saved meals, one row per snapshot item (including the new
    /// optional fiber/sugar/sodium/brand/foodKey fields). A saved
    /// meal with no items still gets one placeholder row so the
    /// meal itself is not lost.
    static func savedMealsCSV(_ savedMeals: [SavedMeal]) -> String {
        var rows = ["meal_name,created_at,item_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,fiber_g,sugar_g,sodium_mg,brand,food_key"]
        for meal in savedMeals.sorted(by: { $0.createdAt < $1.createdAt }) {
            let items = meal.snapshotEntries
            if items.isEmpty {
                rows.append([meal.name, isoDate(meal.createdAt), "", "", "", "", "", "", "", "", "", "", "", ""]
                    .map(escape).joined(separator: ","))
            }
            for item in items {
                rows.append([
                    meal.name,
                    isoDate(meal.createdAt),
                    item.name,
                    number(item.calories),
                    number(item.protein),
                    number(item.carbs),
                    number(item.fat),
                    number(item.servingAmount),
                    item.servingUnit,
                    optionalNumber(item.fiber),
                    optionalNumber(item.sugar),
                    optionalNumber(item.sodium),
                    item.brand ?? "",
                    item.foodKey ?? "",
                ].map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    // MARK: - RFC 4180 escaping

    static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    private static func isoDate(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func number(_ value: Double) -> String { String(value) }
    private static func optionalNumber(_ value: Double?) -> String {
        value.map { String(describing: $0) } ?? ""
    }
    private static func optionalInt(_ value: Int?) -> String {
        value.map { String(describing: $0) } ?? ""
    }
    private static func optionalDate(_ value: Date?) -> String {
        value.map { isoDate($0) } ?? ""
    }
}
