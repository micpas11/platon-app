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
        photoSets: [ProgressPhotoSet]
    ) -> [ExportFile] {
        [
            ExportFile(filename: "weigh-ins.csv", csv: weighInsCSV(weighIns)),
            ExportFile(filename: "food-entries.csv", csv: foodEntriesCSV(foodEntries)),
            ExportFile(filename: "workouts.csv", csv: workoutsCSV(sessions)),
            ExportFile(filename: "hydration.csv", csv: hydrationCSV(hydrationEntries)),
            ExportFile(filename: "tape-measurements.csv", csv: tapeCSV(photoSets)),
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
}
