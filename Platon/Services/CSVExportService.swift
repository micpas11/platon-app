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
        savedMeals: [SavedMeal] = [],
        trainingPrograms: [TrainingProgram] = [],
        favoriteFoods: [FavoriteFood] = [],
        customDrinks: [CustomDrink] = [],
        recipes: [Recipe] = [],
        // Patch 100: DEXA results export (appended last; the
        // parameter defaults to empty so existing call sites
        // keep compiling unchanged).
        dexaResults: [DEXAResult] = [],
        // Patch 103: Steps export (appended last; the
        // parameter defaults to empty so existing call sites
        // keep compiling unchanged).
        stepEntries: [StepEntry] = [],
        // Patch 265 (P1-14): day-plan additions/names
        // (appended; defaulted so existing call sites keep
        // compiling unchanged).
        dayPlanAdditions: [DayPlanAddition] = [],
        dayPlanNames: [DayPlanName] = [],
        // Patch 275: daily check-in history (appended;
        // defaulted so existing call sites keep compiling).
        dailyCheckIns: [DailyCheckInEntry] = [],
        // Patch 206 (F183/W6-11): UserDefaults user data
        // (custom food units, last-used servings, favorite
        // drink names). Defaults to the standard defaults so
        // existing call sites keep compiling unchanged; tests
        // pass an isolated suite.
        userDefaults: UserDefaults = .standard
    ) -> [ExportFile] {
        [
            ExportFile(filename: "weigh-ins.csv", csv: weighInsCSV(weighIns)),
            ExportFile(filename: "food-entries.csv", csv: foodEntriesCSV(foodEntries)),
            ExportFile(filename: "workouts.csv", csv: workoutsCSV(sessions)),
            ExportFile(filename: "hydration.csv", csv: hydrationCSV(hydrationEntries)),
            ExportFile(filename: "tape-measurements.csv", csv: tapeCSV(photoSets)),
            ExportFile(filename: "activities.csv", csv: activitiesCSV(activities)),
            ExportFile(filename: "check-ins.csv", csv: checkInsCSV(checkIns)),
            ExportFile(filename: dailyCheckInsFilename, csv: dailyCheckInsCSV(dailyCheckIns)),
            ExportFile(filename: "cycle-starts.csv", csv: cycleStartsCSV(cycleStates)),
            ExportFile(filename: "profile-targets.csv", csv: profileCSV(profiles, weighIns: weighIns)),
            ExportFile(filename: "custom-foods.csv", csv: customFoodsCSV(customFoods)),
            ExportFile(filename: "saved-meals.csv", csv: savedMealsCSV(savedMeals)),
            ExportFile(filename: "training-programs.csv", csv: trainingProgramsCSV(trainingPrograms)),
            ExportFile(filename: "favorite-foods.csv", csv: favoriteFoodsCSV(favoriteFoods)),
            ExportFile(filename: "custom-drinks.csv", csv: customDrinksCSV(customDrinks)),
            ExportFile(filename: "recipes.csv", csv: recipesCSV(recipes)),
            // Patch 100: DEXA results.
            ExportFile(filename: "dexa-results.csv", csv: dexaResultsCSV(dexaResults)),
            // Patch 103: Steps.
            ExportFile(filename: "steps.csv", csv: stepsCSV(stepEntries)),
            // Patch 265 (P1-14): day-plan additions/names.
            ExportFile(filename: dayPlanFilename, csv: dayPlanCSV(dayPlanAdditions, dayPlanNames)),
            // Patch 206 (F183/W6-11): UserDefaults user data.
            ExportFile(filename: userDefaultsFilename, csv: userDefaultsCSV(userDefaults)),
        ]
    }

    // MARK: - Patch 127: merged single-file export

    /// The section-marker line prefix in a merged export file.
    /// One marker line opens each section: `###SECTION:<filename>`
    /// on its own line, followed by that section's CSV text
    /// byte-identical to its per-section file (header row first,
    /// headers-only when empty). The prefix cannot collide with
    /// a real data row: every section row carries comma-separated
    /// fields, and no stored value is ever this exact line — the
    /// import side detects markers at the parsed-row level (see
    /// `CSVImportService.splitMergedSections`), so a marker-like
    /// string inside a quoted field is field content, never a
    /// boundary. The one theoretical exception is a stored
    /// favorite-food key literally equal to a marker line; see
    /// the Patch 127 companion.
    static let mergedSectionMarkerPrefix = "###SECTION:"

    /// The single file Export All shares: every section merged
    /// into one CSV, in `exportFiles` order.
    static let mergedExportFilename = "platon-export.csv"

    /// Builds the merged export: each file's CSV text, preceded
    /// by its marker line, sections joined with "\n" and no
    /// trailing newline, no blank lines between sections.
    static func mergedCSV(_ files: [(filename: String, csv: String)]) -> String {
        files
            .map { "\(mergedSectionMarkerPrefix)\($0.filename)\n\($0.csv)" }
            .joined(separator: "\n")
    }

    /// Patch 206 (W6-16): the merged join off the main actor.
    /// Only plain `(filename, csv)` strings cross into the
    /// detached task — building each section's CSV string
    /// still happens wherever the SwiftData models live (the
    /// caller's main actor), because models must not be read
    /// off their context's actor. This moves the (potentially
    /// multi-megabyte) concatenation, not the model reads.
    static func mergedCSVOffMain(_ files: [(filename: String, csv: String)]) async -> String {
        await Task.detached(priority: .userInitiated) {
            mergedCSV(files)
        }.value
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
        // Patch 100: 9 micro columns appended after food_key
        // (append-only, so older exports still parse — import
        // reads by header name).
        var rows = ["date,meal,food,brand,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,serving_amount,serving_unit,serving_weight_grams,is_custom,food_key,cholesterol_mg,vitamin_c_mg,vitamin_d_mcg,vitamin_b12_mcg,calcium_mg,iron_mg,magnesium_mg,potassium_mg,zinc_mg,sort_order"]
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
                entry.foodKey ?? "",
                // Patch 100: micro columns, same order as the header.
                optionalNumber(entry.cholesterol),
                optionalNumber(entry.vitaminC),
                optionalNumber(entry.vitaminD),
                optionalNumber(entry.vitaminB12),
                optionalNumber(entry.calcium),
                optionalNumber(entry.iron),
                optionalNumber(entry.magnesium),
                optionalNumber(entry.potassium),
                optionalNumber(entry.zinc),
                // Patch 275: drag order rides the backup.
                String(entry.sortOrder),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func workoutsCSV(_ sessions: [WorkoutSession]) -> String {
        // Patch 154.1 (F130): `set_note`, `exercise_note`,
        // `is_superset_with_next`, and `is_outside_workout` are
        // APPEND-ONLY columns at the end, so older exports
        // (without them) still parse — import reads by header
        // name and an absent column leaves the stored value
        // untouched (see `importWorkouts`). No `seconds`
        // column: hold durations stay out by the known Patch
        // 185 veto — do not add one here.
        // Patch 206 (F213): `removed_exercise_ids` is another
        // APPEND-ONLY column: the Patch 204 Review-deletion
        // tombstones as a JSON array of exercise ids, repeated
        // on every row of the session (empty when nothing was
        // removed). Older exports lack the column; import then
        // keeps any stored tombstones untouched.
        // Patch 265 (P1-14): `exercise_id` and
        // `exercise_feedback` (Patch 246 post-workout
        // feedback) are APPEND-ONLY columns, same rule as
        // above: older exports still parse, and import keeps
        // stored values when a column is absent.
        // Patch 295: `is_accessory_workout` append-only —
        // accessory sessions restored as main workouts before.
        // Patch 514: `session_occurrence` append-only — the
        // 1-based index of this session among same-day,
        // same-name sessions (date order), repeated on every
        // row. Before it, a main + accessory "Push" on one
        // day (or two accessory sessions) exported as
        // indistinguishable row groups and restored merged
        // into ONE session. Older exports lack the column
        // and import exactly as before (occurrence 1).
        // Patch 522: `session_id` append-only — the
        // session's stable identity (`WorkoutSession
        // .sessionUUID`), repeated on every row, empty for
        // a pre-522 session that has none yet. Occurrence
        // alone matched by position in date order, and two
        // same-day same-name main sessions share one
        // timestamp (the plan date), so their order — and
        // which restored contents landed in which record
        // on a re-import — was unspecified. Import now
        // matches by `session_id` first and keeps
        // occurrence as the fallback, so older exports
        // (no column, or an empty cell) import exactly as
        // before.
        // Patch 723: `mesocycle_week_label` append-only —
        // the stamped cycle week ("Ramp Week 1" / "Peak
        // Week" / "Deload"), repeated on every row, empty
        // when unstamped. Older exports lack the column;
        // import then keeps any stored label untouched.
        var rows = ["date,workout_name,duration_minutes,exercise,set_index,set_type,weight_lbs,reps,effort,is_complete,set_note,exercise_note,is_superset_with_next,is_outside_workout,removed_exercise_ids,exercise_id,exercise_feedback,is_accessory_workout,session_occurrence,session_id,mesocycle_week_label"]
        // Same day definition the importer groups by
        // (gregorian calendar, local time zone).
        let exportCalendar = Calendar(identifier: .gregorian)
        var occurrenceCounts: [String: Int] = [:]
        for session in sessions.sorted(by: { $0.date < $1.date }) {
            let occurrenceKey = "\(exportCalendar.startOfDay(for: session.date).timeIntervalSince1970)|\(session.workoutName)"
            let occurrence = occurrenceCounts[occurrenceKey, default: 0] + 1
            occurrenceCounts[occurrenceKey] = occurrence
            let removedIds = removedExerciseIdsField(session.removedExerciseIds)
            if session.exercises.isEmpty {
                rows.append([isoDate(session.date), session.workoutName,
                             optionalInt(session.durationMinutes), "", "", "", "", "", "", "", "", "", "",
                             session.isOutsideWorkout ? "true" : "false", removedIds, "", "",
                             session.isAccessoryWorkout == true ? "true" : "false",
                             String(occurrence),
                             session.sessionUUID?.uuidString ?? "", session.mesocycleWeekLabel ?? ""]
                    .map(escape).joined(separator: ","))
            }
            for exercise in session.exercises {
                if exercise.sets.isEmpty {
                    // A set-less exercise still gets a placeholder
                    // row, so it does not silently disappear. It
                    // carries the exercise-level columns; only
                    // the set note is empty (there is no set).
                    rows.append([isoDate(session.date), session.workoutName,
                                 optionalInt(session.durationMinutes), exercise.exerciseName,
                                 "", "", "", "", "", "", "", exercise.note ?? "",
                                 exercise.isSupersetWithNext ? "true" : "false",
                                 session.isOutsideWorkout ? "true" : "false", removedIds,
                                 exercise.exerciseId, exercise.feedback?.rawValue ?? "",
                                 session.isAccessoryWorkout == true ? "true" : "false",
                                 String(occurrence),
                                 session.sessionUUID?.uuidString ?? "", session.mesocycleWeekLabel ?? ""]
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
                        set.note ?? "",
                        exercise.note ?? "",
                        exercise.isSupersetWithNext ? "true" : "false",
                        session.isOutsideWorkout ? "true" : "false",
                        removedIds,
                        exercise.exerciseId,
                        exercise.feedback?.rawValue ?? "",
                        session.isAccessoryWorkout == true ? "true" : "false",
                        String(occurrence),
                        session.sessionUUID?.uuidString ?? "",
                        session.mesocycleWeekLabel ?? "",
                    ].map(escape).joined(separator: ","))
                }
            }
        }
        return rows.joined(separator: "\n")
    }

    static func hydrationCSV(_ entries: [HydrationEntry]) -> String {
        var rows = ["date,drink,amount_oz,is_custom_drink,sort_order"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(entry.date),
                entry.drinkName,
                number(entry.amountOz),
                entry.isCustomDrink ? "true" : "false",
                // Patch 545: drag order rides the backup
                // (append-only column, like food sort_order).
                String(entry.sortOrder),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Photo/tape sets: one row per tape measurement, plus one
    /// placeholder row for a set with no tapes, so a photo-only
    /// set is never lost from the export. `photo_filenames` lists the
    /// stored filenames joined by ";" — Patch 265 (P1-14):
    /// the REFERENCES round-trip on import (merged into the
    /// day's set), so a restore on a device still holding
    /// the files in Documents/ProgressPhotos relinks them.
    /// The photo files themselves are not carried in the CSV
    /// (a merged CSV is text; embedding JPEGs would bloat it
    /// beyond share-sheet use) — a reference whose file is
    /// absent renders as the existing placeholder, never a
    /// crash. `body_fat_pct`
    /// repeats the set's stored body-fat estimate on every row.
    static func tapeCSV(_ photoSets: [ProgressPhotoSet]) -> String {
        var rows = ["date,site,first,second,unit,photo_filenames,body_fat_pct,photo_slots"]
        for set in photoSets.sorted(by: { $0.date < $1.date }) {
            let filenames = set.photoFilenames.joined(separator: ";")
            let bodyFat = set.bodyFatPct.map(number) ?? ""
            if set.tapeMeasurements.isEmpty {
                rows.append([
                    isoDate(set.date),
                    "", "", "", "",
                    filenames,
                    bodyFat,
                    set.photoSlotsRaw,
                ].map(escape).joined(separator: ","))
            }
            for tape in set.tapeMeasurements {
                rows.append([
                    isoDate(set.date),
                    tape.site,
                    number(tape.first),
                    number(tape.second),
                    tape.unit,
                    filenames,
                    bodyFat,
                    set.photoSlotsRaw,
                ].map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    /// Cardio and other activities logged via Add Activity
    /// (ActivityLog): every stored field, blanks for values that
    /// were not recorded ("not listed" is a UI phrase; CSV uses
    /// an empty field for a missing value). The trailing
    /// Peloton columns (Patch 31) carry the import provenance
    /// and the Peloton summary metrics; they are empty for
    /// activities that did not come from Peloton.
    static func activitiesCSV(_ activities: [ActivityLog]) -> String {
        var rows = ["date,kind,custom_text,duration_minutes,calories,distance,distance_unit,avg_watts,avg_speed,incline,avg_hr,note,source,peloton_workout_id,max_watts,avg_cadence,max_cadence,max_hr,avg_resistance,resistance,max_resistance,total_work_kj"]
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
                activity.source ?? "",
                activity.pelotonWorkoutId ?? "",
                optionalNumber(activity.maxWatts),
                optionalNumber(activity.avgCadence),
                optionalNumber(activity.maxCadence),
                optionalNumber(activity.maxHR),
                optionalNumber(activity.avgResistance),
                optionalNumber(activity.resistance),
                optionalNumber(activity.maxResistance),
                optionalNumber(activity.totalWorkKJ),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Weekly check-ins. The calorie column is headed "suggested":
    /// recording a suggestion never changed a calorie target (the
    /// stored field predates the wording fix and keeps its name).
    static func checkInsCSV(_ checkIns: [CheckInRecord]) -> String {
        // Patch 265 (P1-14): `evidence_snapshot` (Patch 255)
        // is an APPEND-ONLY column; older exports still
        // parse and import keeps a stored snapshot when the
        // column is absent.
        var rows = ["week_start_date,verdict,suggested_calorie_change,evidence_snapshot"]
        for record in checkIns.sorted(by: { $0.weekStartDate < $1.weekStartDate }) {
            rows.append([
                isoDate(record.weekStartDate),
                record.verdict,
                optionalInt(record.appliedCalorieChange),
                record.evidenceSnapshot ?? "",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Patch 275: daily check-in section filename.
    static let dailyCheckInsFilename = "daily-check-ins.csv"

    /// Daily soreness/sleep/effort history, one row per day.
    /// Blank answers export blank — nothing invented.
    static func dailyCheckInsCSV(_ entries: [DailyCheckInEntry]) -> String {
        var rows = ["date,soreness,sleep_quality,sleep_hours,effort"]
        for entry in entries.sorted(by: { $0.dayKey < $1.dayKey }) {
            rows.append([
                entry.dayKey,
                entry.soreness > 0 ? String(entry.soreness) : "",
                entry.sleepQuality,
                entry.sleepHours.map { number($0) } ?? "",
                entry.effort,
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

    /// Profile and nutrition/mesocycle targets: stored fields,
    /// empty fields for values never set — except `weight_lbs`,
    /// which is the current weight and therefore pulls the
    /// rolling 7-day trend from `weighIns` when any past weigh-in
    /// exists (Patch 359; the stored value is the fallback, and
    /// is itself kept synced to the trend). One row per saved
    /// profile (normally one).
    static func profileCSV(_ profiles: [Profile], weighIns: [WeighIn] = []) -> String {
        let trendWeight = Platon.currentTrendWeight(
            weighIns: weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date(),
            days: 7
        )
        // Patch 154 (F116): `mesocycle_deload_weeks` and
        // `daily_step_goal` are APPEND-ONLY columns at the end,
        // so older exports (without them) still parse — import
        // reads by header name and an absent column leaves the
        // stored value untouched.
        var rows = ["first_name,sex,age_years,height_inches,weight_lbs,goal,pace_lbs_per_week,activity_level,units_weight,units_length,units_distance,week_start,check_in_weekday,hydration_goal_oz,custom_calorie_center,custom_protein_top,custom_carbs_top,custom_fat_top,mesocycle_enabled,mesocycle_hard_weeks,mesocycle_deload_reps_pct,mesocycle_deload_sets_pct,mesocycle_deload_weight_pct,dexa_enabled,dexa_date,cycle_tracking_enabled,cycle_discreet_mode,health_sync_enabled,created_at,mesocycle_start_date,mesocycle_deload_extension_weeks,mesocycle_deload_weeks,daily_step_goal,mesocycle_ramp_enabled,mesocycle_ramp_start_reps_pct,mesocycle_ramp_end_reps_pct,peloton_enabled,peloton_account_email,peloton_last_sync_at,equipment_profile_tags,injury_areas,age_recorded_at,rest_seconds_preference,goal_changed_at,transition_origin_goal,transition_started_at,transition_destination_centre,custom_targets_source,custom_macro_engine_version,custom_targets_refresh_dismissed_key,mesocycle_paused_at,mesocycle_percentage_schedule,mesocycle_ramp_start_pct_user_set,exercise_rest_seconds,superset_rest_seconds"]
        for profile in profiles.sorted(by: { $0.createdAt < $1.createdAt }) {
            rows.append([
                profile.firstName,
                profile.sex?.rawValue ?? "",
                optionalInt(profile.ageYears),
                optionalNumber(profile.heightInches),
                optionalNumber(trendWeight ?? profile.weightLbs),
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
                optionalDate(profile.mesocycleStartDate),
                optionalInt(profile.mesocycleDeloadExtensionWeeks),
                // Patch 154 (F116): append-only columns, same
                // order as the header above.
                String(profile.mesocycleDeloadWeeks),
                String(profile.dailyStepGoal),
                // Patch 268: append-only ramp columns.
                profile.mesocycleRampEnabled ? "true" : "false",
                number(profile.mesocycleRampStartRepsPct),
                number(profile.mesocycleRampEndRepsPct),
                // Patch 275: Peloton + wizard/rest/age fields.
                profile.pelotonEnabled ? "true" : "false",
                profile.pelotonAccountEmail ?? "",
                optionalDate(profile.pelotonLastSyncAt),
                profile.equipmentProfileTags,
                profile.injuryAreasRaw,
                optionalDate(profile.ageRecordedAt),
                String(profile.restSecondsPreference),
                // Patch 514: goal-transition state (Patch 462)
                // rides the backup — append-only, so older
                // exports still parse and leave it untouched.
                // Without these a restore lost when the goal
                // changed and any in-progress move into
                // maintenance, restarting check-in stepping.
                optionalDate(profile.goalChangedAt),
                profile.transitionOriginGoalRaw ?? "",
                optionalDate(profile.transitionStartedAt),
                optionalNumber(profile.transitionDestinationCentre),
                // Patch 644: saved-split provenance + refresh
                // dismissal, append-only like the columns above
                // — a restore keeps both, so it cannot resurrect
                // the update offer or lose who wrote the split.
                profile.customTargetsSourceRaw ?? "",
                optionalInt(profile.customMacroEngineVersion),
                profile.customTargetsRefreshDismissedKey ?? "",
                // Patch 677: pause state + percentage
                // schedule ride the backup, append-only —
                // a restore resumes the paused week and
                // keeps past sessions at their percentages.
                optionalDate(profile.mesocyclePausedAt),
                profile.mesocyclePercentageScheduleRaw ?? "",
                // Patch 702: append-only explicit-pick
                // marker; empty = never picked / pre-702.
                profile.mesocycleRampStartPctUserSet
                    .map { $0 ? "true" : "false" } ?? "",
                // Patch 703: append-only rest maps.
                profile.exerciseRestSecondsRaw ?? "",
                profile.supersetRestSecondsRaw ?? "",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Training programs: one row per program-day exercise, plus a
    /// placeholder row for an exercise-less day and for an
    /// exercise-less accessory routine, so no day or routine is
    /// lost. A program with no days and no routines still gets one
    /// placeholder row. Days and routines keep their stored order.
    static func trainingProgramsCSV(_ programs: [TrainingProgram]) -> String {
        // Patch 265 (P1-14): `is_superset_with_next` and
        // `is_day_only` are APPEND-ONLY columns; older
        // exports still parse and import as flags off.
        var rows = ["program_name,is_custom,is_active,created_at,day_weekday,day_workout_name,is_rest,exercise_id,exercise_sets,rep_range_lower,rep_range_upper,exercise_note,accessory_routine_name,is_superset_with_next,is_day_only"]
        for program in programs.sorted(by: { $0.createdAt < $1.createdAt }) {
            var programRows: [[String]] = []
            for day in program.days {
                if day.exercises.isEmpty {
                    programRows.append(programRow(program, day: day, exercise: nil, routineName: ""))
                }
                for exercise in day.exercises {
                    programRows.append(programRow(program, day: day, exercise: exercise, routineName: ""))
                }
            }
            for routine in program.accessoryRoutines {
                if routine.exercises.isEmpty {
                    programRows.append(programRow(program, day: nil, exercise: nil, routineName: routine.name))
                }
                for exercise in routine.exercises {
                    programRows.append(programRow(program, day: nil, exercise: exercise, routineName: routine.name))
                }
            }
            if programRows.isEmpty {
                programRows.append(programRow(program, day: nil, exercise: nil, routineName: ""))
            }
            for row in programRows {
                rows.append(row.map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    private static func programRow(_ program: TrainingProgram, day: ProgramDay?, exercise: ProgramExercise?, routineName: String) -> [String] {
        [
            program.name,
            program.isCustom ? "true" : "false",
            program.isActive ? "true" : "false",
            isoDate(program.createdAt),
            day.map { String($0.weekday) } ?? "",
            day?.workoutName ?? "",
            day.map { $0.isRest ? "true" : "false" } ?? "",
            exercise?.exerciseId ?? "",
            exercise.map { String($0.sets) } ?? "",
            exercise.map { String($0.repRangeLower) } ?? "",
            exercise.map { String($0.repRangeUpper) } ?? "",
            exercise?.note ?? "",
            routineName,
            exercise.map { $0.isSupersetWithNext ? "true" : "false" } ?? "",
            exercise.map { $0.isDayOnly ? "true" : "false" } ?? "",
        ]
    }

    static func favoriteFoodsCSV(_ favorites: [FavoriteFood]) -> String {
        var rows = ["food_key"]
        for favorite in favorites.sorted(by: { $0.foodKey < $1.foodKey }) {
            rows.append([favorite.foodKey].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    static func customDrinksCSV(_ drinks: [CustomDrink]) -> String {
        // Patch 93.4: the brand column was missing — brands
        // (Patch 91.1) showed in the UI but were silently
        // dropped from the export. Export-only format; no
        // importer reads these files.
        var rows = ["name,brand,default_amount_oz"]
        for drink in drinks.sorted(by: { $0.name < $1.name }) {
            rows.append([
                drink.name,
                drink.brand ?? "",
                number(drink.defaultAmountOz),
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Patch 265 (P1-14): append-only snapshot columns
    /// shared by saved-meals.csv and recipes.csv — the 9
    /// micros plus the serving-weight fields a
    /// `SavedMealItem` carries. `unit_weights_grams` is a
    /// JSON object (unit -> grams in one unit), empty when
    /// none was recorded. Older exports lack these columns;
    /// import then leaves the fields nil, as before.
    static let snapshotAppendHeader = "cholesterol_mg,vitamin_c_mg,vitamin_d_mcg,vitamin_b12_mcg,calcium_mg,iron_mg,magnesium_mg,potassium_mg,zinc_mg,serving_weight_grams,weight_per_serving_unit,unit_weights_grams"

    static func snapshotAppendFields(_ item: SavedMealItem?) -> [String] {
        guard let item else { return Array(repeating: "", count: 12) }
        let unitWeights: String
        if let weights = item.unitWeightsGrams, !weights.isEmpty,
           let data = try? JSONEncoder().encode(weights),
           let text = String(data: data, encoding: .utf8) {
            unitWeights = text
        } else {
            unitWeights = ""
        }
        return [
            optionalNumber(item.cholesterol),
            optionalNumber(item.vitaminC),
            optionalNumber(item.vitaminD),
            optionalNumber(item.vitaminB12),
            optionalNumber(item.calcium),
            optionalNumber(item.iron),
            optionalNumber(item.magnesium),
            optionalNumber(item.potassium),
            // Patch 350: never re-export the shifted-file
            // gram weight sitting in zinc (see listedZinc).
            optionalNumber(item.listedZinc),
            optionalNumber(item.servingWeightGrams),
            optionalNumber(item.weightPerServingUnit),
            unitWeights,
        ]
    }

    /// Recipes: one row per ingredient, instructions repeated on
    /// every row. A recipe with no ingredients still gets one
    /// placeholder row carrying its instructions, so the recipe
    /// itself is never lost. Patch 346: append-only
    /// `recipe_index` (1-based occurrence among recipes sharing
    /// a name, in the deterministic order below) so two
    /// same-named recipes — even with identical servings,
    /// weight, and instructions — stay two recipes on import
    /// instead of merging into one. Older exports lack the
    /// column; import then groups by the repeated fields, as
    /// before.
    static func recipesCSV(_ recipes: [Recipe]) -> String {
        var rows = ["recipe_name,servings,total_weight_grams,ingredient_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,fiber_g,sugar_g,sodium_mg,brand,food_key,instructions,\(snapshotAppendHeader),recipe_index"]
        let ordered = recipes.sorted(by: {
            if $0.name != $1.name { return $0.name < $1.name }
            if $0.servings != $1.servings { return $0.servings < $1.servings }
            let weight0 = $0.totalWeightGrams ?? -1
            let weight1 = $1.totalWeightGrams ?? -1
            if weight0 != weight1 { return weight0 < weight1 }
            let steps0 = $0.instructionSteps.joined(separator: "\u{1F}")
            let steps1 = $1.instructionSteps.joined(separator: "\u{1F}")
            if steps0 != steps1 { return steps0 < steps1 }
            return $0.ingredientItems.map(\.name).joined(separator: "\u{1F}")
                < $1.ingredientItems.map(\.name).joined(separator: "\u{1F}")
        })
        var indexByName: [String: Int] = [:]
        for recipe in ordered {
            indexByName[recipe.name, default: 0] += 1
            let recipeIndex = String(indexByName[recipe.name] ?? 1)
            // Patch 331: JSON-encode steps — a step containing
            // " | " used to split into multiple steps on import.
            let instructions = (try? JSONEncoder().encode(recipe.instructionSteps))
                .map { String(decoding: $0, as: UTF8.self) }
                ?? recipe.instructionSteps.joined(separator: " | ")
            if recipe.ingredientItems.isEmpty {
                rows.append(([
                    recipe.name,
                    String(recipe.servings),
                    optionalNumber(recipe.totalWeightGrams),
                    // Patch 265: 12 empties (ingredient_name
                    // through food_key) — this row carried 11,
                    // landing instructions in the food_key
                    // column and losing them on round trip.
                    "", "", "", "", "", "", "", "", "", "", "", "",
                    instructions,
                ] + snapshotAppendFields(nil) + [recipeIndex]).map(escape).joined(separator: ","))
            }
            for item in recipe.ingredientItems {
                rows.append(([
                    recipe.name,
                    String(recipe.servings),
                    optionalNumber(recipe.totalWeightGrams),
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
                    instructions,
                ] + snapshotAppendFields(item) + [recipeIndex]).map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    static func customFoodsCSV(_ customFoods: [CustomFood]) -> String {
        // Patch 100: 9 micro columns appended after barcode
        // (append-only, so older exports still parse — import
        // reads by header name).
        var rows = ["name,brand,serving_amount,serving_unit,serving_weight_grams,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,barcode,cholesterol_mg,vitamin_c_mg,vitamin_d_mcg,vitamin_b12_mcg,calcium_mg,iron_mg,magnesium_mg,potassium_mg,zinc_mg,nutrition_edited"]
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
                // Patch 100: micro columns, same order as the header.
                optionalNumber(food.cholesterol),
                optionalNumber(food.vitaminC),
                optionalNumber(food.vitaminD),
                optionalNumber(food.vitaminB12),
                optionalNumber(food.calcium),
                optionalNumber(food.iron),
                optionalNumber(food.magnesium),
                optionalNumber(food.potassium),
                optionalNumber(food.zinc),
                // Patch 387: appended column; older exports
                // lack it and import as not edited.
                food.nutritionEdited ? "1" : "0",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Saved meals, one row per snapshot item (including the new
    /// optional fiber/sugar/sodium/brand/foodKey fields). A saved
    /// meal with no items still gets one placeholder row so the
    /// meal itself is not lost.
    static func savedMealsCSV(_ savedMeals: [SavedMeal]) -> String {
        var rows = ["meal_name,created_at,item_name,calories,protein_g,carbs_g,fat_g,serving_amount,serving_unit,fiber_g,sugar_g,sodium_mg,brand,food_key,\(snapshotAppendHeader)"]
        for meal in savedMeals.sorted(by: { $0.createdAt < $1.createdAt }) {
            let items = meal.snapshotEntries
            if items.isEmpty {
                rows.append(([meal.name, isoDate(meal.createdAt), "", "", "", "", "", "", "", "", "", "", "", ""]
                    + snapshotAppendFields(nil)).map(escape).joined(separator: ","))
            }
            for item in items {
                rows.append(([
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
                ] + snapshotAppendFields(item)).map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    /// Patch 100: DEXA results. One row per scan, sorted by date
    /// ascending. Every marker except date/weight is optional:
    /// empty fields for nil, never zero — the values are stored
    /// as reported, never computed in-app. The optional columns
    /// are listed in the same order as the DEXAResult stored
    /// properties, so the header and the row below stay aligned
    /// by inspection.
    static func dexaResultsCSV(_ results: [DEXAResult]) -> String {
        var rows = ["date,weight_lbs,body_fat_pct,fat_mass_lbs,lean_mass_lbs,visceral_fat_lbs,arms_fat_pct,arms_fat_lbs,arms_fat_left_lbs,arms_fat_right_lbs,arms_lean_pct,arms_lean_lbs,arms_lean_left_lbs,arms_lean_right_lbs,trunk_fat_pct,trunk_fat_lbs,trunk_fat_left_lbs,trunk_fat_right_lbs,trunk_lean_pct,trunk_lean_lbs,trunk_lean_left_lbs,trunk_lean_right_lbs,legs_fat_pct,legs_fat_lbs,legs_fat_left_lbs,legs_fat_right_lbs,legs_lean_pct,legs_lean_lbs,legs_lean_left_lbs,legs_lean_right_lbs,almi,ffmi,ag_ratio,android_fat_pct,gynoid_fat_pct,bone_mineral_lbs,t_score,z_score,total_bmd,total_bmd_percentile,trunk_bmd,trunk_bmd_percentile,head_bmd,head_bmd_percentile,arms_bmd,arms_bmd_percentile,legs_bmd,legs_bmd_percentile,ribs_bmd,ribs_bmd_percentile,spine_bmd,spine_bmd_percentile,pelvis_bmd,pelvis_bmd_percentile,notes"]
        for result in results.sorted(by: { $0.date < $1.date }) {
            let values: [String] = [
                isoDate(result.date),
                number(result.weightLbs),
            ] + [
                result.bodyFatPct,
                result.fatMassLbs,
                result.leanMassLbs,
                result.visceralFatLbs,
                result.armsFatPct,
                result.armsFatLbs,
                result.armsFatLeftLbs,
                result.armsFatRightLbs,
                result.armsLeanPct,
                result.armsLeanLbs,
                result.armsLeanLeftLbs,
                result.armsLeanRightLbs,
                result.trunkFatPct,
                result.trunkFatLbs,
                result.trunkFatLeftLbs,
                result.trunkFatRightLbs,
                result.trunkLeanPct,
                result.trunkLeanLbs,
                result.trunkLeanLeftLbs,
                result.trunkLeanRightLbs,
                result.legsFatPct,
                result.legsFatLbs,
                result.legsFatLeftLbs,
                result.legsFatRightLbs,
                result.legsLeanPct,
                result.legsLeanLbs,
                result.legsLeanLeftLbs,
                result.legsLeanRightLbs,
                result.almi,
                result.ffmi,
                result.agRatio,
                result.androidFatPct,
                result.gynoidFatPct,
                result.boneMineralLbs,
                result.tScore,
                result.zScore,
                result.totalBMD,
                result.totalBMDPercentile,
                result.trunkBMD,
                result.trunkBMDPercentile,
                result.headBMD,
                result.headBMDPercentile,
                result.armsBMD,
                result.armsBMDPercentile,
                result.legsBMD,
                result.legsBMDPercentile,
                result.ribsBMD,
                result.ribsBMDPercentile,
                result.spineBMD,
                result.spineBMDPercentile,
                result.pelvisBMD,
                result.pelvisBMDPercentile,
            ].map(optionalNumber) + [result.notes ?? ""]
            rows.append(values.map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    /// Steps: one row per manually logged day (Patch 101
    /// rows are the only step data; one entry per day, its
    /// date already normalised to the day's start).
    static func stepsCSV(_ entries: [StepEntry]) -> String {
        var rows = ["date,steps"]
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            rows.append([
                isoDate(entry.date),
                "\(entry.steps)",
            ].map(escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    // MARK: - Patch 265 (P1-14): day-plan additions/names

    /// The merged-export section carrying the date-keyed
    /// day-only stores (`DayPlanAddition` / `DayPlanName`),
    /// which no section covered before Patch 265.
    static let dayPlanFilename = "day-plan.csv"

    /// One row per record: `kind` is `addition` (one
    /// exercise added to one date) or `name` (that date's
    /// workout name). Addition rows carry the row's stable
    /// `row_id` so import upserts the same row instead of
    /// duplicating it; name rows leave the exercise columns
    /// empty. Sorted by date, names before additions, then
    /// `order_index`, for a stable, diffable export.
    static func dayPlanCSV(_ additions: [DayPlanAddition], _ names: [DayPlanName]) -> String {
        var rows = ["date,kind,name,row_id,exercise_id,sets,rep_range_lower,rep_range_upper,note,is_superset_with_next,order_index,plan_index,is_rest_override,replaces_template"]
        let sortedNames = names.sorted { $0.date < $1.date }
        let sortedAdditions = additions.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.orderIndex != $1.orderIndex { return $0.orderIndex < $1.orderIndex }
            return $0.rowId.uuidString < $1.rowId.uuidString
        }
        // Merge the two sorted lists by date so one date's
        // name row sits with its addition rows.
        var nameIndex = 0
        var additionIndex = 0
        while nameIndex < sortedNames.count || additionIndex < sortedAdditions.count {
            let nextNameDate = nameIndex < sortedNames.count ? sortedNames[nameIndex].date : nil
            let nextAdditionDate = additionIndex < sortedAdditions.count ? sortedAdditions[additionIndex].date : nil
            if let nextNameDate, nextAdditionDate == nil || nextNameDate <= nextAdditionDate! {
                let record = sortedNames[nameIndex]
                nameIndex += 1
                rows.append([
                    isoDate(record.date), "name", record.name,
                    "", "", "", "", "", "", "", "", "",
                    // Patch 529: append-only columns — the
                    // this-week-only override flags (empty =
                    // legacy day-only name). Old files without
                    // them import as nil.
                    record.isRestOverride.map { $0 ? "true" : "false" } ?? "",
                    record.replacesTemplate.map { $0 ? "true" : "false" } ?? "",
                ].map(escape).joined(separator: ","))
            } else {
                let record = sortedAdditions[additionIndex]
                additionIndex += 1
                rows.append([
                    isoDate(record.date), "addition", "",
                    record.rowId.uuidString, record.exerciseId,
                    String(record.sets), String(record.repRangeLower),
                    String(record.repRangeUpper), record.note ?? "",
                    record.isSupersetWithNext ? "true" : "false",
                    String(record.orderIndex),
                    // Patch 269: append-only column — the
                    // day-only row's full-plan position
                    // (empty = append after the template,
                    // the pre-269 rule). Old files without
                    // the column import as empty.
                    record.planIndex.map(String.init) ?? "",
                    "", "",
                ].map(escape).joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n")
    }

    /// Patch 206 (F213): tombstone ids as a JSON array string
    /// (empty field when none), so ids containing commas or
    /// quotes round-trip exactly through CSV escaping.
    static func removedExerciseIdsField(_ ids: [String]) -> String {
        guard !ids.isEmpty,
              let data = try? JSONEncoder().encode(ids),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    // MARK: - Patch 206 (F183/W6-11): UserDefaults user data

    /// The merged-export section carrying the UserDefaults
    /// user data below. ExportView must list this section and
    /// dispatch imports of it to
    /// `CSVImportService.prepareUserDefaultsImport` (see the
    /// Patch 206 report: that view is another worker's file).
    static let userDefaultsFilename = "user-defaults.csv"

    // The defaults keys are owned by other files and
    // duplicated here as literals (the owning declarations are
    // private): `platon.customFoodUnits.v1` and
    // `platon.lastUsedAmounts.v1` in AddFoodView.swift,
    // `platonFavoriteDrinkNames` in HydrationView.swift /
    // FoodDatabase.swift, `platon.liveFoodCache.v1` in
    // OpenFoodFactsService.swift (Patch 208). If a key ever
    // changes there, it must change here in the same patch or
    // backups silently lose that data again.
    static let customFoodUnitsDefaultsKey = "platon.customFoodUnits.v1"
    static let lastUsedAmountsDefaultsKey = "platon.lastUsedAmounts.v1"
    static let favoriteDrinkNamesDefaultsKey = "platonFavoriteDrinkNames"
    static let liveFoodCacheDefaultsKey = "platon.liveFoodCache.v1"
    /// Patch 295: custom exercises (ExerciseLibrary store)
    /// ride the backup as `custom_exercise` rows; before,
    /// Export All silently omitted them.
    static let customExercisesDefaultsKey = "platon.customExercises.v1"
    /// Patch 275: AppStorage/settings keys that ride the
    /// backup as `app_storage` rows (unit = value type).
    /// Transient/live keys (in-progress workout, rest
    /// deadline, migration/seed flags, debug switches) are
    /// deliberately excluded.
    // Patch 279 (QA S3): solar latitude/longitude/stored are
    // deliberately NOT backed up — precise location never
    // leaves the device (Settings privacy promise). Old
    // exports carrying those rows have them skipped on
    // import by the allowlist check.
    static let appStorageBackupKeys: [String] = [
        "platonAppearance",
        "nutrition.display.showConsumed",
        "nutrition.display.showCalChip",
        "nutrition.display.showProteinChip",
        "nutrition.display.showCarbsChip",
        "nutrition.display.showFatChip",
        "nutrition.display.smartSuggestions",
        "progress.selectedMicros",
        "platon.weighInReminderEnabled",
        "platon.weighInReminderMinutes",
        "platon.fatigue.soreness", "platon.fatigue.sleep",
        "platon.fatigue.sleepHrs", "platon.fatigue.effort",
        "platon.fatigue.checkInDays", "platon.fatigue.history",
        "platon.fatigue.appliedCondition",
        "platon.fatigue.dismissedCondition",
        "platon.fatigue.appliedSuggestion",
        "platon.fatigue.readinessAppliedDay",
        "platon.fatigue.readinessDismissedDay",
        "platon.prDecisions", "platon.reviewConsumedBlockKeys",
        // Patch 514: the calibrated logged-TDEE prior the
        // check-in calibration anchors on (Patch 420) — a
        // restore without it re-anchored from the live
        // centre, the ratchet that patch removed. And the
        // DEXA seed flag, so restoring a pre-cutoff profile
        // (or one whose scans were deleted) never re-seeds
        // the compiled-in scans.
        // Patch 637: the due-week stamp rides along, or a
        // restore re-blends the recorded week once.
        // Patch 643: the estimator version rides along
        // too, or a restore of a repriced prior reads as
        // stale and reprices again (and a restore of a
        // contaminated pair stays contaminated either
        // way — no version beside the stamp is exactly
        // the stale signal).
        "platon.calibratedLoggedTDEE", "platon.calibratedLoggedTDEEWeek",
        "platon.calibratedLoggedTDEEEstimatorVersion",
        "platon.dexaSeededV1",
    ]

    /// One row per stored record: `kind,key,unit,value`.
    /// - `custom_food_unit`: key = foodKey, unit = unit name,
    ///   value = grams in one unit.
    /// - `last_used_serving`: key = foodKey, unit = serving
    ///   unit, value = amount last logged.
    /// - `favorite_drink`: key = drink name, unit/value empty.
    /// - `live_food` (Patch 208): key = canonical foodKey,
    ///   unit empty, value = the cached entry as JSON
    ///   (`LiveFoodCache.Entry`), so a restored backup still
    ///   renders logged/favorited live foods offline.
    /// - `blob_quarantine` (Patch 265, P0-2): key = the
    ///   quarantine defaults key, unit empty, value = the
    ///   preserved original blob bytes, base64. Export All
    ///   is the recovery path for a quarantined blob, so
    ///   the copy rides the backup; import restores it to
    ///   quarantine, never over live data.
    /// Invalid stored records (non-positive/non-finite numbers,
    /// blank keys/units) are not exported — the same validity
    /// rule the owning readers apply, so a backup never carries
    /// a record the app itself would ignore. Rows are sorted
    /// for a stable, diffable export.
    static func userDefaultsCSV(_ defaults: UserDefaults = .standard) -> String {
        var rows = ["kind,key,unit,value"]
        if let data = defaults.data(forKey: customFoodUnitsDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            for foodKey in decoded.keys.sorted() where !foodKey.isEmpty {
                let units = decoded[foodKey] ?? [:]
                for unit in units.keys.sorted() {
                    guard let grams = units[unit], grams > 0, grams.isFinite,
                          !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    else { continue }
                    rows.append(["custom_food_unit", foodKey, unit, number(grams)]
                        .map(escape).joined(separator: ","))
                }
            }
        }
        if let data = defaults.data(forKey: lastUsedAmountsDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: LastUsedServingRecord].self, from: data) {
            for foodKey in decoded.keys.sorted() where !foodKey.isEmpty {
                guard let record = decoded[foodKey],
                      record.amount > 0, record.amount.isFinite,
                      !record.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                rows.append(["last_used_serving", foodKey, record.unit, number(record.amount)]
                    .map(escape).joined(separator: ","))
            }
        }
        if let raw = defaults.string(forKey: favoriteDrinkNamesDefaultsKey),
           let data = raw.data(using: .utf8),
           let names = try? JSONDecoder().decode([String].self, from: data) {
            var seen: Set<String> = []
            for name in names where !name.isEmpty && seen.insert(name).inserted {
                rows.append(["favorite_drink", name, "", ""]
                    .map(escape).joined(separator: ","))
            }
        }
        // Patch 208: cached live foods, one JSON entry per
        // row. The owning reader's validity rule applies
        // (OFF source + barcode), via `LiveFoodCache.decode`.
        // Patch 265 (P0-2): quarantined blob copies. Read
        // from the same defaults being exported (the index
        // lives in standard defaults; an isolated test suite
        // simply has none).
        if defaults === UserDefaults.standard {
            for record in BlobQuarantine.records.sorted(by: { $0.key < $1.key }) {
                rows.append(["blob_quarantine", record.key, "",
                             record.data.base64EncodedString()]
                    .map(escape).joined(separator: ","))
            }
        }
        let liveCache = LiveFoodCache.decode(defaults.data(forKey: liveFoodCacheDefaultsKey))
        for foodKey in liveCache.keys.sorted() {
            guard let entry = liveCache[foodKey],
                  let data = try? JSONEncoder().encode(entry),
                  let json = String(data: data, encoding: .utf8) else { continue }
            rows.append(["live_food", foodKey, "", json]
                .map(escape).joined(separator: ","))
        }
        // Patch 295: custom exercises, one JSON entry per
        // row (key = exercise id), same shape as live_food.
        if let data = defaults.data(forKey: customExercisesDefaultsKey),
           let decoded = try? JSONDecoder().decode([ExerciseEntry].self, from: data) {
            for entry in decoded where entry.isCustomExercise && !entry.name.isEmpty {
                guard let entryData = try? JSONEncoder().encode(entry),
                      let json = String(data: entryData, encoding: .utf8) else { continue }
                rows.append(["custom_exercise", entry.id, "", json]
                    .map(escape).joined(separator: ","))
            }
        }
        // Patch 275: settings/AppStorage backup rows.
        for key in appStorageBackupKeys {
            guard let value = defaults.object(forKey: key) else { continue }
            switch value {
            case let text as String:
                rows.append(["app_storage", key, "string", text]
                    .map(escape).joined(separator: ","))
            case let data as Data:
                rows.append(["app_storage", key, "data",
                             data.base64EncodedString()]
                    .map(escape).joined(separator: ","))
            case let number as NSNumber:
                // Bool is an NSNumber subclass; CF type check
                // keeps true/false distinct from 1/0.
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    rows.append(["app_storage", key, "bool",
                                 number.boolValue ? "true" : "false"]
                        .map(escape).joined(separator: ","))
                } else {
                    rows.append(["app_storage", key, "number",
                                 number.stringValue]
                        .map(escape).joined(separator: ","))
                }
            case let dict as [String: String]:
                // Patch 514: `platon.prDecisions` is a
                // [String: String] dictionary — the switch
                // used to skip it silently, so PR decisions
                // never reached the backup despite the
                // allowlist. JSON, sorted keys for a stable
                // diffable export; import merges per key.
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                guard let data = try? encoder.encode(dict),
                      let json = String(data: data, encoding: .utf8) else { continue }
                rows.append(["app_storage", key, "string-dict", json]
                    .map(escape).joined(separator: ","))
            case let list as [String]:
                // Patch 514: `platon.reviewConsumedBlockKeys`
                // is a [String] — same silent skip, same fix.
                // Import unions, so consumed blocks stay
                // consumed after a restore.
                guard let data = try? JSONEncoder().encode(list),
                      let json = String(data: data, encoding: .utf8) else { continue }
                rows.append(["app_storage", key, "string-array", json]
                    .map(escape).joined(separator: ","))
            default:
                continue
            }
        }
        return rows.joined(separator: "\n")
    }

    /// The stored shape of one last-used serving (mirrors
    /// `LastUsedServing` in AddFoodView.swift, which this file
    /// cannot reference for the key but can for the shape; a
    /// local copy keeps the backup format explicit).
    struct LastUsedServingRecord: Codable {
        var amount: Double
        var unit: String
    }

    // MARK: - Patch 206 (W6-16): export temp files

    /// Writes one export file into a fresh unique temporary
    /// directory (`platon-export-<UUID>/<filename>`), so the
    /// share sheet still shows the real filename while no
    /// fixed-name export lingers in tmp across shares (the old
    /// fixed `platon-export.csv` / section names persisted
    /// until iOS purged tmp). Call `cleanupExportFiles` with
    /// the shared URLs once the share completes. Pure file
    /// work: safe to call from a detached task; the CSV string
    /// itself must still be built wherever the models live.
    static func writeExportFile(filename: String, csv: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("platon-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(filename)
        try csv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Removes the unique directories `writeExportFile`
    /// created. Only directories whose name carries the
    /// `platon-export-` prefix are removed; anything else is
    /// left untouched.
    static func cleanupExportFiles(_ urls: [URL]) {
        for url in urls {
            let directory = url.deletingLastPathComponent()
            guard directory.lastPathComponent.hasPrefix("platon-export-") else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - RFC 4180 escaping

    static func escape(_ field: String) -> String {
        // Patch 206 (W6-13): formula-injection guard. A cell
        // whose first character is `=`, `+`, `-`, `@`, tab, or
        // carriage return is prefixed with a single quote so
        // Excel/Sheets show it as text instead of evaluating
        // it (food/drink names come partly from Open Food
        // Facts). Pure numbers are exempt: "-5" is a value,
        // not a formula, and guarding it would turn every
        // negative number in the backup into text. A field
        // that already starts with quote+trigger is guarded
        // again, so import stripping exactly one guard quote
        // (see `CSVImportService.unguardedField`) round-trips
        // the original text exactly.
        var guarded = field
        if needsFormulaGuard(field) {
            guarded = "'" + field
        }
        // Patch 93.4: a lone carriage return also forces
        // quoting (RFC 4180) — rows are joined with "\n", so
        // an unquoted "\r" splits the row in strict parsers.
        if guarded.contains(",") || guarded.contains("\"") || guarded.contains("\n") || guarded.contains("\r") {
            return "\"" + guarded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return guarded
    }

    private static func needsFormulaGuard(_ field: String) -> Bool {
        guard let first = field.first else { return false }
        let triggers: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]
        if triggers.contains(first) {
            // A plain finite number ("-5", "+2.5") evaluates to
            // itself; leave it numeric.
            if let value = Double(field), value.isFinite { return false }
            return true
        }
        // Already quote(s)+trigger: guard again for exact
        // round-trip (import strips exactly one quote from
        // any quote-run before a trigger, so each export of
        // such a value adds one and each import removes one).
        if first == "'" {
            let rest = field.drop(while: { $0 == "'" })
            if let next = rest.first { return triggers.contains(next) }
        }
        return false
    }

    // Patch 388: the exporter's own shared formatter. Patch
    // 377 pointed isoDate at `isoFormatter`, but that name is
    // CSVImportService's private static further down this
    // file — out of scope here, which broke the build.
    private static let isoFormatter = ISO8601DateFormatter()

    private static func isoDate(_ date: Date) -> String {
        // Patch 377: reuse the shared formatter (was a fresh
        // ISO8601DateFormatter per exported row).
        isoFormatter.string(from: date)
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

// MARK: - Patch 100: CSV import (backup/restore counterpart to CSVExportService)
//
// The import side of the Q8 backup/restore decision: files the
// exporter writes can be chosen in ExportView and merged back
// into the on-device store.
//
// APPROACH: pure functions, no SwiftData here. Each import
// function takes parsed rows plus the currently stored arrays
// and returns an ImportOutcome: counts, brand-new objects for
// the caller to insert, and (existing object, apply) update
// pairs for the caller to run. This service never fetches,
// never touches a ModelContext, and never deletes anything —
// the caller (ExportView) owns all persistence and runs every
// insert/update on the main actor. Updates to objects this run
// itself created are applied directly inside the function (the
// objects are not managed yet), so `toUpdate` only ever targets
// objects the caller passed in.
//
// COUNTS: `inserted`/`updated` count entities (sessions,
// programs, days, profiles — one per merged group, not per
// row); `skipped` counts rows that were invalid or exact
// duplicates and contributed nothing. One bad row never drops
// the whole file: it is counted skipped and the rest imports.
//
// MERGE SEMANTICS (the chosen defaults — see the fix log):
// weigh-ins, check-ins, DEXA: same-day (startOfDay) upsert.
// Food entries, hydration, activities: append with
// COUNT-AWARE de-dupe (Patch 206, F163): N identical rows in
// the file import N entries into an empty store — the same
// food logged twice in one meal is real data, not a
// duplicate — and only copies beyond the file's own count
// are skipped against rows already stored, so re-importing
// the same file adds nothing. Workouts: rows grouped by
// (day, workout name); same-day+name upserts replace exercises
// and duration. Tape: grouped by day and merged into that
// day's ProgressPhotoSet (created if none). Cycle: starts merged into the single
// CycleState (the first one, if several exist; created if
// none). Profile: the first Profile is updated with imported
// fields (created if none); Peloton fields are never touched
// (no Peloton columns exist in the CSV). Custom foods: upsert
// by name+brand (+barcode when present). Saved meals and
// training programs: upsert by name+created_at (Patch 206,
// W6-12 — two same-named records created at different times
// are different records); recipes by
// name+recipe_index (Patch 346; legacy files by
// name+servings+total weight+instructions, and a unique
// name updates in place when those fields were edited);
// custom drinks by
// name+brand. Snapshots / ingredients / days+routines are
// replaced on upsert; an imported active program deactivates
// the others (not counted). Favorite foods: insert missing
// keys. Day-plan (Patch 265): additions upsert by row_id
// (falling back to date+order+exercise), names upsert by
// day. Tape photo references merge (union) into the day's
// set — import never removes a reference. UserDefaults
// data (Patch 206, F183/W6-11): custom
// units and last-used servings merge per key, favorite drink
// names union — see `prepareUserDefaultsImport`.
//
// GAPS, FLAGGED (do not paper over — see the report):
// - Patch 265 (P1-14) closed the former gaps here:
//   DayPlanAddition / DayPlanName export and import as
//   day-plan.csv; tape `photo_filenames` REFERENCES
//   round-trip (merged into the day's set); workouts.csv
//   carries `exercise_id` and `exercise_feedback`; program
//   rows carry superset/day-only flags; saved-meal / recipe
//   snapshots carry micros and serving weights. Append-only
//   columns throughout, so older exports still parse: an
//   absent column keeps the stored value where the importer
//   says so, and reads as empty/off elsewhere.
// - The progress-photo FILES are still not carried: the CSV
//   holds filenames only, so a reference restored on a
//   device without the file in Documents/ProgressPhotos
//   renders as the existing placeholder. Carrying the JPEGs
//   needs a non-CSV container and is not claimed here.
// - LoggedSet hold durations (`seconds`) stay out by the
//   known Patch 185 veto — no column, either direction.
// - Profile: an empty column leaves the existing value
//   untouched (it cannot mean "clear this" — the exporter
//   writes empty for "never set"). DEXA differs deliberately:
//   a same-day DEXA upsert replaces ALL fields, empty to nil,
//   so a re-imported export restores nils exactly.
// - Dates use the ISO8601 strings the exporter writes (plus a
//   plain yyyy-MM-dd fallback for hand-edited files); a row
//   whose date will not parse is skipped. Numbers: invalid
//   means nil for optionals, row skipped for required
//   numerics. Bools: "true"/"false" only. Enums: rawValue
//   init; an unknown value skips the row (an unknown effort on
//   a set row only drops the effort, not the set).
// - Patch 206 (W6-14): values are also range-checked at this
//   boundary (check-in weekday 1...7, non-negative
//   calories/weights, sane sets/reps, …). The exporter cannot
//   produce out-of-range values; a hand-edited or corrupted
//   file's absurd row is counted skipped instead of putting
//   the store into a state the UI cannot represent. Ranges
//   are deliberately wide — they reject nonsense, not
//   unusual-but-real data.
// - Patch 206 (W6-13): the exporter's formula-injection guard
//   quote is stripped here, exactly one quote, only before a
//   trigger character — see `unguardedField`.
enum CSVImportService {

    // MARK: Outcome types

    struct ImportCounts: Sendable {
        var inserted = 0
        var updated = 0
        var skipped = 0
        /// Patch 700: plain-English reasons for skipped rows,
        /// where the importer knows them (profile, tape), so
        /// the summary never reports a bare "1 skipped" with
        /// no explanation. De-duplicated, first-seen order.
        var skipReasons: [String] = []

        mutating func noteSkip(_ reason: String) {
            if !skipReasons.contains(reason) {
                skipReasons.append(reason)
            }
        }
    }

    /// One import run's result for a single model type. `toInsert`
    /// holds brand-new objects the caller inserts; `toUpdate`
    /// holds (existing object, apply) pairs the caller runs on
    /// the main actor. Nothing is ever deleted.
    struct ImportOutcome<Model> {
        var counts = ImportCounts()
        var toInsert: [Model] = []
        var toUpdate: [(existing: Model, apply: (Model) -> Void)] = []
    }

    enum CSVImportError: Error, LocalizedError {
        case emptyFile
        case malformed(String)

        var errorDescription: String? {
            switch self {
            case .emptyFile:
                return "The file is empty."
            case .malformed(let message):
                return message
            }
        }
    }

    // MARK: RFC 4180 parser

    private enum ParserState {
        case fieldStart
        case unquoted
        case quoted
        case quoteInQuoted
    }

    /// Parses CSV text into rows keyed by header name. Quoted
    /// fields may contain commas, newlines, and doubled quotes;
    /// \r\n and lone \r are line endings; a leading BOM is
    /// stripped. Unknown columns are ignored (callers read by
    /// header name); a row with fewer fields than the header
    /// gets "" for the missing ones; extra fields are dropped.
    /// Blank lines produce no row. A malformed file (an
    /// unterminated quoted field, no header) throws — it never
    /// crashes and never invents data.
    static func parseRows(_ text: String) throws -> [[String: String]] {
        try dictionaries(from: parseRawRows(text))
    }

    /// Patch 304.4: section detection by header signature,
    /// not filename alone. A picked copy can arrive renamed
    /// or de-duplicated by Files/iCloud ("saved-meals 2.csv"),
    /// and exact-name matching then reported the file
    /// skipped / 0 added with no review, even though its
    /// contents were a valid saved-meals export (22 meals,
    /// user video Dec 18, 2026). Distinctive header columns
    /// identify the section; unknown signatures return nil
    /// and the caller falls back to the normalized filename.
    static func sectionFilename(forHeaderText text: String) -> String? {
        guard let header = try? parseRawRows(text).first else { return nil }
        let columns = Set(header.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        })
        if columns.contains("meal_name"), columns.contains("item_name") {
            return "saved-meals.csv"
        }
        if columns.contains("recipe_name"), columns.contains("ingredient_name") {
            return "recipes.csv"
        }
        if columns.contains("program_name"), columns.contains("exercise_id") {
            return "training-programs.csv"
        }
        if columns.contains("date"), columns.contains("meal"), columns.contains("food") {
            return "food-entries.csv"
        }
        if columns.contains("date"), columns.contains("weight_lbs"),
           columns.contains("period_started") {
            return "weigh-ins.csv"
        }
        return nil
    }

    /// Patch 304.4: filename fallback normalization —
    /// lowercased, with a Files/iCloud duplicate suffix
    /// ("saved-meals 2.csv", "saved-meals (1).csv") removed.
    static func normalizedSectionFilename(_ filename: String) -> String {
        var name = filename.lowercased()
        guard name.hasSuffix(".csv") else { return name }
        name = String(name.dropLast(4))
        if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
            let inside = name[name.index(after: open)..<name.index(before: name.endIndex)]
            if !inside.isEmpty, inside.allSatisfy(\.isNumber) {
                name = String(name[..<open]).trimmingCharacters(in: .whitespaces)
            }
        } else if let space = name.lastIndex(of: " ") {
            let suffix = name[name.index(after: space)...]
            if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) {
                name = String(name[..<space])
            }
        }
        return name + ".csv"
    }

    /// The same RFC 4180 parse as `parseRows`, but returning
    /// the raw field rows (header row first) instead of
    /// header-keyed dictionaries. Split out of `parseRows`
    /// (Patch 127) so the merged-file splitter can walk rows
    /// and detect section markers at the parsed-row level —
    /// a marker-like line inside a quoted field stays field
    /// content and is never mistaken for a boundary.
    static func parseRawRows(_ text: String) throws -> [[String]] {
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        // Patch 304.7: iterate unicode scalars, not
        // Characters. Swift treats "\r\n" as ONE Character
        // (a grapheme cluster), so ch == "\r" / "\n" never
        // matched a CRLF line ending: the delivered
        // saved-meals.csv (CRLF, 21 KB, meal_name header)
        // parsed as a single header row with every data
        // row folded into extra fields — 0 data rows,
        // 0/0/0, even though section detection matched
        // saved-meals.csv. Scalars see \r and \n apart.
        let chars = Array(source.unicodeScalars)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var rowHasContent = false
        var state: ParserState = .fieldStart

        func appendField() {
            row.append(field)
            field = ""
        }
        func appendRow() {
            appendField()
            rows.append(row)
            row = []
            rowHasContent = false
            state = .fieldStart
        }
        func endLine() {
            if rowHasContent || !row.isEmpty {
                appendRow()
            } else {
                state = .fieldStart
            }
        }

        var index = 0
        while index < chars.count {
            let ch = chars[index]
            var extraSkip = 0
            switch state {
            case .fieldStart:
                if ch == "\"" {
                    state = .quoted
                    rowHasContent = true
                } else if ch == "," {
                    appendField()
                    rowHasContent = true
                } else if ch == "\r" || ch == "\n" {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                        extraSkip = 1
                    }
                    endLine()
                } else {
                    field.unicodeScalars.append(ch)
                    state = .unquoted
                    rowHasContent = true
                }
            case .unquoted:
                if ch == "," {
                    appendField()
                    state = .fieldStart
                } else if ch == "\r" || ch == "\n" {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                        extraSkip = 1
                    }
                    endLine()
                } else {
                    // A quote mid-field is literal (lenient).
                    field.unicodeScalars.append(ch)
                }
            case .quoted:
                if ch == "\"" {
                    state = .quoteInQuoted
                } else {
                    // Commas, newlines, and \r inside quotes are
                    // field content, never delimiters.
                    field.unicodeScalars.append(ch)
                }
            case .quoteInQuoted:
                if ch == "\"" {
                    field.append("\"")
                    state = .quoted
                } else if ch == "," {
                    appendField()
                    state = .fieldStart
                } else if ch == "\r" || ch == "\n" {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                        extraSkip = 1
                    }
                    endLine()
                } else {
                    // Lenient: characters after a closing quote
                    // join the field ("abc"def -> abcdef).
                    field.unicodeScalars.append(ch)
                    state = .unquoted
                }
            }
            index += 1 + extraSkip
        }

        switch state {
        case .quoted:
            throw CSVImportError.malformed("Unterminated quoted field.")
        case .quoteInQuoted:
            appendRow()
        case .fieldStart, .unquoted:
            if rowHasContent || !field.isEmpty || !row.isEmpty {
                appendRow()
            }
        }

        return rows
    }

    /// Maps raw parsed rows to header-keyed dictionaries: the
    /// first row is the header (first occurrence wins for a
    /// repeated name); later rows map by header name, "" for
    /// missing fields, extra fields dropped; blank rows produce
    /// nothing. Split out of `parseRows` (Patch 127) so the
    /// merged-file splitter can reuse the header mapping per
    /// section chunk without re-parsing.
    static func dictionaries(from rows: [[String]]) throws -> [[String: String]] {
        guard let headerRow = rows.first else {
            throw CSVImportError.emptyFile
        }
        let headers = headerRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard headers.contains(where: { !$0.isEmpty }) else {
            throw CSVImportError.malformed("The first row has no column names.")
        }
        // First occurrence wins for a repeated header name.
        var headerIndexes: [(name: String, index: Int)] = []
        var seenHeaders: Set<String> = []
        for (idx, name) in headers.enumerated() where !name.isEmpty {
            guard !seenHeaders.contains(name) else { continue }
            seenHeaders.insert(name)
            headerIndexes.append((name, idx))
        }
        var result: [[String: String]] = []
        for fields in rows.dropFirst() {
            guard fields.contains(where: { !$0.isEmpty }) else { continue }
            var dict: [String: String] = [:]
            for (name, idx) in headerIndexes {
                // Patch 206 (W6-13): strip the exporter's
                // formula-guard quote so guarded text imports
                // as the original value.
                dict[name] = unguardedField(idx < fields.count ? fields[idx] : "")
            }
            result.append(dict)
        }
        return result
    }

    /// Patch 206 (W6-13): removes exactly one leading guard
    /// quote when it precedes a formula trigger (`= + - @`,
    /// tab, carriage return) — the inverse of the exporter's
    /// `escape` guard. Any other leading quote is data and
    /// stays. A hand-written file whose value genuinely starts
    /// with quote+trigger loses that one quote; the exporter
    /// double-guards such values, so app-written backups
    /// round-trip exactly.
    static func unguardedField(_ field: String) -> String {
        guard field.first == "'" else { return field }
        // Strip one quote only when the quote run precedes a
        // trigger — the exact inverse of the export guard,
        // including double-guarded values ("''=x" -> "'=x").
        let rest = field.drop(while: { $0 == "'" })
        let triggers: Set<Character> = ["=", "+", "-", "@", "\t", "\r"]
        guard let next = rest.first, triggers.contains(next) else { return field }
        return String(field.dropFirst())
    }

    // MARK: - Patch 206 (W6-16): off-main parsing
    //
    // Parsing is pure string work with no model access, so it
    // is safe off the main actor. Applying outcomes (inserts /
    // updates / save) stays on the caller's main actor, where
    // the SwiftData context lives. The caller (ExportView)
    // must adopt these wrappers for the freeze to actually
    // go away — see the Patch 206 report.

    /// `parseRows` on a detached task.
    static func parseRowsOffMain(_ text: String) async throws -> [[String: String]] {
        try await Task.detached(priority: .userInitiated) {
            try parseRows(text)
        }.value
    }

    /// `splitMergedSections` on a detached task.
    static func splitMergedSectionsOffMain(_ text: String) async throws -> [MergedChunk]? {
        try await Task.detached(priority: .userInitiated) {
            try splitMergedSections(text)
        }.value
    }

    // MARK: - Patch 127: merged single-file import

    /// One section of a merged export file: either parsed rows
    /// ready for the existing per-section importer, or a
    /// malformed chunk the caller reports instead of dropping.
    enum MergedChunk: Sendable {
        case section(filename: String, rows: [[String: String]])
        case malformed(filename: String, message: String)
    }

    /// The section filename named by a marker row, or nil when
    /// the row is not a marker: exactly one field, the
    /// `###SECTION:` prefix, and a non-empty (whitespace-trimmed)
    /// remainder. Data rows never match: every section row
    /// carries comma-separated fields, and the only
    /// single-column section (favorite foods) holds food keys,
    /// never this prefix.
    private static func markerFilename(from row: [String]) -> String? {
        guard row.count == 1,
              row[0].hasPrefix(CSVExportService.mergedSectionMarkerPrefix) else { return nil }
        let name = row[0]
            .dropFirst(CSVExportService.mergedSectionMarkerPrefix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name)
    }

    /// Splits a merged export file (Patch 127) into its
    /// sections, or returns nil when the text is not a merged
    /// file. Detection is by content, never by filename: a
    /// merged file is one whose FIRST parsed row is a section
    /// marker (a legacy single-section CSV starts with its
    /// multi-column header, never a marker). Rows are walked
    /// at the parsed-row level, so quoted newlines inside a
    /// field can never fake a boundary. A chunk with no rows
    /// after its marker, or whose header mapping fails, comes
    /// back `.malformed` with its message — the caller reports
    /// it and keeps the other chunks.
    ///
    /// Patch 154 (F118): a whole-file parse failure no longer
    /// fails the whole import. When the single whole-file
    /// parse throws (an unterminated quoted field), the text
    /// is re-split at its marker lines and each chunk is
    /// parsed on its own, so only the chunk holding the
    /// broken field degrades to `.malformed` and the other
    /// sections still import — the per-chunk isolation the
    /// UI promises. The fallback runs only for text whose
    /// first line is a section marker; anything else still
    /// throws, exactly like today's single-file import.
    static func splitMergedSections(_ text: String) throws -> [MergedChunk]? {
        let rawRows: [[String]]
        do {
            rawRows = try parseRawRows(text)
        } catch {
            return try splitMergedSectionsRecovering(from: text, originalError: error)
        }
        guard let firstFilename = rawRows.first.flatMap(markerFilename(from:)) else {
            return nil
        }
        return chunks(from: rawRows, firstFilename: firstFilename)
    }

    /// Walks parsed rows into `.section` / `.malformed`
    /// chunks: rows after a marker belong to that marker's
    /// section until the next marker. Shared by the
    /// whole-file path and the Patch 154 per-chunk fallback,
    /// so both isolate a chunk the same way.
    private static func chunks(from rawRows: [[String]], firstFilename: String) -> [MergedChunk] {
        var chunks: [MergedChunk] = []
        var currentFilename = firstFilename
        var currentRows: [[String]] = []
        func finishChunk() {
            if currentRows.isEmpty {
                chunks.append(.malformed(
                    filename: currentFilename,
                    message: "The section has no header row."))
            } else {
                do {
                    chunks.append(.section(
                        filename: currentFilename,
                        rows: try dictionaries(from: currentRows)))
                } catch {
                    chunks.append(.malformed(
                        filename: currentFilename,
                        message: error.localizedDescription))
                }
            }
            currentRows = []
        }
        for row in rawRows.dropFirst() {
            if let filename = markerFilename(from: row) {
                finishChunk()
                currentFilename = filename
            } else {
                currentRows.append(row)
            }
        }
        finishChunk()
        return chunks
    }

    /// A marker line at the raw-text level (Patch 154
    /// fallback only): the parsed-row rule already requires a
    /// single field, so a text line carrying a comma can never
    /// be a marker line — it is a data row, even when it
    /// starts with the marker prefix.
    private static func markerFilenameFromLine(_ line: String) -> String? {
        guard !line.contains(",") else { return nil }
        return markerFilename(from: [line])
    }

    /// Patch 154 (F118): per-chunk fallback for a merged file
    /// whose whole-file parse threw. The raw text is split at
    /// its marker lines (a line whose single field is a
    /// marker) and each chunk's text is parsed independently:
    /// a chunk that still fails to parse becomes one
    /// `.malformed` chunk with the parse error's message, and
    /// the surviving chunks import unchanged. Text before the
    /// first marker cannot occur in a merged file — the
    /// whole-file parse failed, so the first line is checked
    /// directly, and anything that is not a marker-led file
    /// rethrows the original error.
    ///
    /// Patch 206 (W6-17): the split is quote-aware. Lines are
    /// cut only at newlines OUTSIDE quoted fields (tracked
    /// with the same field-state rules as `parseRawRows`), so
    /// a quoted field containing a newline followed by a
    /// marker-looking line (e.g. a workout note) is never a
    /// false section boundary, and `\r` inside a quoted field
    /// is preserved verbatim instead of normalized away. The
    /// chunk holding the unterminated quote still degrades to
    /// `.malformed` on its own parse, exactly as before.
    private static func splitMergedSectionsRecovering(from text: String, originalError: Error) throws -> [MergedChunk]? {
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = quoteAwareLines(source)
        guard let firstLine = lines.first,
              markerFilenameFromLine(firstLine) != nil else {
            throw originalError
        }
        var chunks: [MergedChunk] = []
        var currentFilename = markerFilenameFromLine(firstLine)!
        var currentLines: [String] = []
        func finishChunkLines() {
            // The marker line itself is not CSV data: drop it
            // before parsing the chunk on its own.
            let chunkText = currentLines.dropFirst().joined(separator: "\n")
            do {
                let chunkRows = try parseRawRows(chunkText)
                if chunkRows.isEmpty {
                    chunks.append(.malformed(
                        filename: currentFilename,
                        message: "The section has no header row."))
                } else {
                    do {
                        chunks.append(.section(
                            filename: currentFilename,
                            rows: try dictionaries(from: chunkRows)))
                    } catch {
                        chunks.append(.malformed(
                            filename: currentFilename,
                            message: error.localizedDescription))
                    }
                }
            } catch {
                chunks.append(.malformed(
                    filename: currentFilename,
                    message: error.localizedDescription))
            }
            currentLines = []
        }
        currentLines.append(firstLine)
        for line in lines.dropFirst() {
            if let filename = markerFilenameFromLine(line) {
                finishChunkLines()
                currentFilename = filename
                currentLines.append(line)
            } else {
                currentLines.append(line)
            }
        }
        finishChunkLines()
        return chunks
    }

    /// Splits raw CSV text into lines at newlines that fall
    /// outside quoted fields (Patch 206, W6-17). A "line" that
    /// contains a quoted newline keeps that newline (and any
    /// `\r`) verbatim inside the returned string, so joining
    /// the lines with "\n" reconstructs the chunk text for
    /// `parseRawRows` without altering field content. `\r\n`
    /// and lone `\r` outside quotes are line endings, matching
    /// the parser. Field-state tracking mirrors
    /// `parseRawRows`: a quote opens a quoted field only at
    /// field start, a doubled quote inside one is content,
    /// and a quote mid-field is literal.
    private static func quoteAwareLines(_ source: String) -> [String] {
        // Patch 304.7: scalars, not Characters — "\r\n" is
        // one Character and never equalled "\r" or "\n",
        // so CRLF merged files never split into lines.
        let chars = Array(source.unicodeScalars)
        var lines: [String] = []
        var line = ""
        var state: ParserState = .fieldStart
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            let isNewline = ch == "\r" || ch == "\n"
            switch state {
            case .quoted:
                // Newlines and \r inside quotes are content.
                line.unicodeScalars.append(ch)
                if ch == "\"" { state = .quoteInQuoted }
                index += 1
            case .quoteInQuoted:
                if ch == "\"" {
                    line.unicodeScalars.append(ch)
                    state = .quoted
                    index += 1
                } else if isNewline {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                        index += 1
                    }
                    lines.append(line)
                    line = ""
                    state = .fieldStart
                    index += 1
                } else if ch == "," {
                    line.unicodeScalars.append(ch)
                    state = .fieldStart
                    index += 1
                } else {
                    line.unicodeScalars.append(ch)
                    state = .unquoted
                    index += 1
                }
            case .fieldStart, .unquoted:
                if isNewline {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" {
                        index += 1
                    }
                    lines.append(line)
                    line = ""
                    state = .fieldStart
                    index += 1
                } else if ch == "," {
                    line.unicodeScalars.append(ch)
                    state = .fieldStart
                    index += 1
                } else if ch == "\"", state == .fieldStart {
                    line.unicodeScalars.append(ch)
                    state = .quoted
                    index += 1
                } else {
                    line.unicodeScalars.append(ch)
                    state = .unquoted
                    index += 1
                }
            }
        }
        lines.append(line)
        return lines
    }

    // MARK: Field parsing helpers

    private static let gregorianCalendar = Calendar(identifier: .gregorian)
    private static let isoFormatter = ISO8601DateFormatter()
    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    // Patch 295: no GMT date-only formatter — midnight UTC
    // is the previous evening in US time zones, so a
    // hand-edited yyyy-MM-dd imported a day early. Date-only
    // values parse as local calendar days below.

    private static func startOfDay(_ date: Date) -> Date {
        gregorianCalendar.startOfDay(for: date)
    }

    /// The ISO8601 strings the exporter writes, plus a plain
    /// yyyy-MM-dd fallback for hand-edited files. Anything else
    /// is nil, and the caller skips the row.
    private static func parseDate(_ value: String?) -> Date? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        if let date = isoFormatter.date(from: trimmed) { return date }
        if let date = isoFractionalFormatter.date(from: trimmed) { return date }
        // Patch 295: yyyy-MM-dd as a LOCAL day, validated by
        // round-tripping the components (2026-02-31 is nil).
        let parts = trimmed.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4,
              let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]) else { return nil }
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        let calendar = Calendar.current
        guard let date = calendar.date(from: components) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    /// Finite numbers only: "nan"/"inf" never become data.
    private static func parseDouble(_ value: String?) -> Double? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let number = Double(trimmed), number.isFinite else { return nil }
        return number
    }

    private static func optionalDouble(_ row: [String: String], _ key: String) -> Double? {
        parseDouble(row[key])
    }

    private static func parseInt(_ value: String?) -> Int? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return Int(trimmed)
    }

    private static func parseBool(_ value: String?) -> Bool? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        switch trimmed.lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    /// A flag column: empty means false; a non-empty value that is
    /// not "true"/"false" returns nil so the caller skips the row
    /// instead of guessing.
    private static func requiredBool(_ row: [String: String], _ key: String) -> Bool? {
        let raw = row[key] ?? ""
        if raw.isEmpty { return false }
        return parseBool(raw)
    }

    private static func nonEmptyString(_ row: [String: String], _ key: String) -> String? {
        let value = row[key] ?? ""
        return value.isEmpty ? nil : value
    }

    private static func optionalString(_ row: [String: String], _ key: String) -> String? {
        nonEmptyString(row, key)
    }

    /// Header/value text for enum matching: surrounding
    /// whitespace trimmed, so a hand-edited " lunch " still
    /// matches; the stored raw value itself is never altered.
    private static func rawText(_ row: [String: String], _ key: String) -> String {
        (row[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Instructions are joined with " | " on every export row;
    /// split them back, dropping empty pieces.
    private static func splitInstructions(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        // Patch 331: JSON form first, legacy " | " fallback.
        if let data = value.data(using: .utf8),
           let steps = try? JSONDecoder().decode([String].self, from: data) {
            return steps
        }
        return value.components(separatedBy: " | ").filter { !$0.isEmpty }
    }

    // MARK: Patch 206 helpers (count-aware de-dupe, ranges)

    /// Count-aware de-dupe (F163): tracks how many copies of
    /// each key are already stored and how many the file has
    /// presented so far. A file row is a duplicate only while
    /// its running count is within the stored count — so N
    /// identical rows import N entries into an empty store
    /// (the same food twice in one meal is real data), and
    /// re-importing the same file over those N stored copies
    /// adds nothing. The caller must pass CURRENT store state
    /// as `existing` (including rows inserted earlier in the
    /// same multi-file run) or a second copy of the file in
    /// one run duplicates — that tracking lives in ExportView
    /// (F217, another worker's file; see the Patch 206
    /// report).
    private struct CountAwareDedupe<Key: Hashable> {
        private var storedCounts: [Key: Int] = [:]
        private var fileCounts: [Key: Int] = [:]

        init(existingKeys: [Key]) {
            for key in existingKeys {
                storedCounts[key, default: 0] += 1
            }
        }

        /// True when this occurrence is already accounted for
        /// by a stored copy and must be skipped.
        mutating func isDuplicate(_ key: Key) -> Bool {
            fileCounts[key, default: 0] += 1
            return fileCounts[key, default: 0] <= storedCounts[key, default: 0]
        }
    }

    /// De-dupe keys compare dates at whole-second precision:
    /// the exporter writes ISO8601 seconds, so a stored
    /// timestamp with fractional seconds must still match its
    /// own exported row on re-import.
    private static func keyDate(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
    }

    /// Range check (W6-14): finite and inside a deliberately
    /// wide sane range. Rejects nonsense (negatives, absurd
    /// magnitudes) without second-guessing unusual real data.
    private static func isSane(_ value: Double, _ range: ClosedRange<Double>) -> Bool {
        value.isFinite && range.contains(value)
    }

    /// True when every PRESENT optional numeric cell in the
    /// row parses inside its range. An absent/empty cell is
    /// fine (nil); a present-but-absurd or unparseable cell
    /// fails, so the caller skips the row instead of storing
    /// a value the UI cannot represent.
    private static func optionalCellsSane(
        _ row: [String: String],
        _ cells: [(key: String, range: ClosedRange<Double>)]
    ) -> Bool {
        for cell in cells {
            let text = rawText(row, cell.key)
            guard !text.isEmpty else { continue }
            guard let value = parseDouble(text), isSane(value, cell.range) else { return false }
        }
        return true
    }

    /// The nutrient ranges shared by food-bearing sections.
    /// Upper bounds are far beyond any real portion; the
    /// point is rejecting negatives and corruption.
    private static let nutrientCells: [(key: String, range: ClosedRange<Double>)] = [
        ("fiber_g", 0...10_000), ("sugar_g", 0...10_000),
        ("sodium_mg", 0...1_000_000), ("serving_weight_grams", 0.000_001...100_000),
        // Patch 265 (P1-14): snapshot weight bridge.
        ("weight_per_serving_unit", 0.000_001...100_000),
        ("cholesterol_mg", 0...1_000_000), ("vitamin_c_mg", 0...1_000_000),
        ("vitamin_d_mcg", 0...1_000_000), ("vitamin_b12_mcg", 0...1_000_000),
        ("calcium_mg", 0...1_000_000), ("iron_mg", 0...1_000_000),
        ("magnesium_mg", 0...1_000_000), ("potassium_mg", 0...1_000_000),
        ("zinc_mg", 0...1_000_000),
    ]

    // MARK: Profile field validation (throwing helpers)

    private static func validatedDouble(_ row: [String: String], _ key: String) throws -> Double? {
        let text = rawText(row, key)
        guard !text.isEmpty else { return nil }
        guard let value = Double(text), value.isFinite else {
            throw CSVImportError.malformed("Invalid number in the \"\(key)\" column.")
        }
        return value
    }

    /// Patch 700: a mesocycle percentage column, stored and
    /// exported as a fraction (0.60 = 60%). A hand-written
    /// file naturally writes the whole percent (60), which
    /// the 0...2 range check used to reject — skipping the
    /// whole profile with no reason shown (Dec 30 seed:
    /// 60/67/100/70/100). Values above the fraction range
    /// and up to 200 are read as whole percents and divided
    /// by 100; a value at or below 2 keeps the exporter's
    /// fraction meaning, so a real export round-trips
    /// unchanged. Anything else is left for the caller's
    /// range check to reject, with its reason reported.
    private static func validatedPercentFraction(_ row: [String: String], _ key: String) throws -> Double? {
        guard let value = try validatedDouble(row, key) else { return nil }
        return value > 2 && value <= 200 ? value / 100 : value
    }

    private static func validatedInt(_ row: [String: String], _ key: String) throws -> Int? {
        let text = rawText(row, key)
        guard !text.isEmpty else { return nil }
        guard let value = Int(text) else {
            throw CSVImportError.malformed("Invalid whole number in the \"\(key)\" column.")
        }
        return value
    }

    private static func validatedBool(_ row: [String: String], _ key: String) throws -> Bool? {
        let text = rawText(row, key)
        guard !text.isEmpty else { return nil }
        guard let value = parseBool(text) else {
            throw CSVImportError.malformed("Invalid true/false value in the \"\(key)\" column.")
        }
        return value
    }

    private static func validatedDate(_ row: [String: String], _ key: String) throws -> Date? {
        let text = rawText(row, key)
        guard !text.isEmpty else { return nil }
        guard let value = parseDate(text) else {
            throw CSVImportError.malformed("Invalid date in the \"\(key)\" column.")
        }
        return value
    }

    private static func optionalEnum<E: RawRepresentable>(_ row: [String: String], _ key: String) throws -> E? where E.RawValue == String {
        let text = rawText(row, key)
        guard !text.isEmpty else { return nil }
        guard let value = E(rawValue: text) else {
            throw CSVImportError.malformed("Unknown value in the \"\(key)\" column.")
        }
        return value
    }

    // MARK: Weigh-ins (same-day upsert)

    static func importWeighIns(_ rows: [[String: String]], existing: [WeighIn]) -> ImportOutcome<WeighIn> {
        var outcome = ImportOutcome<WeighIn>()
        var insertedByDay: [Date: WeighIn] = [:]
        for row in rows {
            guard let date = parseDate(row["date"]),
                  let weight = parseDouble(row["weight_lbs"]),
                  // Patch 206 (W6-14): a weigh-in outside any
                  // plausible body weight is corruption, not
                  // data (the editor itself allows 50-600 lb;
                  // import stays wider).
                  isSane(weight, 20...1_500),
                  let periodStarted = requiredBool(row, "period_started") else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            if let inserted = insertedByDay[day] {
                inserted.date = date
                inserted.weightLbs = weight
                inserted.periodStarted = periodStarted
                outcome.counts.updated += 1
            } else if let match = existing.first(where: { startOfDay($0.date) == day }) {
                outcome.toUpdate.append((existing: match, apply: { existing in
                    existing.date = date
                    existing.weightLbs = weight
                    existing.periodStarted = periodStarted
                }))
                outcome.counts.updated += 1
            } else {
                let entry = WeighIn(date: date, weightLbs: weight, periodStarted: periodStarted)
                insertedByDay[day] = entry
                outcome.toInsert.append(entry)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Food entries (append, count-aware de-dupe)

    /// Every exported field (Patch 206, F163): the old key
    /// omitted macros/micros/serving weight/foodKey, so two
    /// entries differing only there collided — and identical
    /// entries collided with each other. Multiplicity is
    /// handled by `CountAwareDedupe`, not by the key.
    private struct FoodEntryKey: Hashable {
        let date: Date
        let meal: Meal
        let name: String
        let brand: String
        let calories: Double
        let protein: Double
        let carbs: Double
        let fat: Double
        let fiber: Double?
        let sugar: Double?
        let sodium: Double?
        let servingAmount: Double
        let servingUnit: String
        let servingWeightGrams: Double?
        let isCustom: Bool
        let foodKey: String
        let cholesterol: Double?
        let vitaminC: Double?
        let vitaminD: Double?
        let vitaminB12: Double?
        let calcium: Double?
        let iron: Double?
        let magnesium: Double?
        let potassium: Double?
        let zinc: Double?
    }

    static func importFoodEntries(_ rows: [[String: String]], existing: [FoodEntry]) -> ImportOutcome<FoodEntry> {
        var outcome = ImportOutcome<FoodEntry>()
        var dedupe = CountAwareDedupe(existingKeys: existing.map {
            FoodEntryKey(date: keyDate($0.date), meal: $0.meal, name: $0.foodName, brand: $0.brand ?? "",
                         calories: $0.calories, protein: $0.protein, carbs: $0.carbs, fat: $0.fat,
                         fiber: $0.fiber, sugar: $0.sugar, sodium: $0.sodium,
                         servingAmount: $0.servingAmount, servingUnit: $0.servingUnit,
                         servingWeightGrams: $0.servingWeightGrams, isCustom: $0.isCustom,
                         foodKey: $0.foodKey ?? "",
                         cholesterol: $0.cholesterol, vitaminC: $0.vitaminC, vitaminD: $0.vitaminD,
                         vitaminB12: $0.vitaminB12, calcium: $0.calcium, iron: $0.iron,
                         magnesium: $0.magnesium, potassium: $0.potassium, zinc: $0.zinc)
        })
        for row in rows {
            let mealText = rawText(row, "meal")
            guard let date = parseDate(row["date"]),
                  !mealText.isEmpty, let meal = Meal(rawValue: mealText),
                  let foodName = nonEmptyString(row, "food"),
                  let calories = parseDouble(row["calories"]),
                  let protein = parseDouble(row["protein_g"]),
                  let carbs = parseDouble(row["carbs_g"]),
                  let fat = parseDouble(row["fat_g"]),
                  let servingAmount = parseDouble(row["serving_amount"]),
                  let servingUnit = nonEmptyString(row, "serving_unit"),
                  let isCustom = requiredBool(row, "is_custom"),
                  // Patch 206 (W6-14): range validation.
                  isSane(calories, 0...100_000),
                  isSane(protein, 0...10_000), isSane(carbs, 0...10_000),
                  isSane(fat, 0...10_000),
                  isSane(servingAmount, 0.000_001...100_000),
                  optionalCellsSane(row, nutrientCells) else {
                outcome.counts.skipped += 1
                continue
            }
            let brand = optionalString(row, "brand")
            let key = FoodEntryKey(
                date: keyDate(date), meal: meal, name: foodName, brand: brand ?? "",
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: optionalDouble(row, "fiber_g"), sugar: optionalDouble(row, "sugar_g"),
                sodium: optionalDouble(row, "sodium_mg"),
                servingAmount: servingAmount, servingUnit: servingUnit,
                servingWeightGrams: optionalDouble(row, "serving_weight_grams"), isCustom: isCustom,
                foodKey: optionalString(row, "food_key") ?? "",
                cholesterol: optionalDouble(row, "cholesterol_mg"),
                vitaminC: optionalDouble(row, "vitamin_c_mg"),
                vitaminD: optionalDouble(row, "vitamin_d_mcg"),
                vitaminB12: optionalDouble(row, "vitamin_b12_mcg"),
                calcium: optionalDouble(row, "calcium_mg"), iron: optionalDouble(row, "iron_mg"),
                magnesium: optionalDouble(row, "magnesium_mg"),
                potassium: optionalDouble(row, "potassium_mg"),
                zinc: optionalDouble(row, "zinc_mg"))
            guard !dedupe.isDuplicate(key) else {
                outcome.counts.skipped += 1
                continue
            }
            let entry = FoodEntry(
                date: date, meal: meal, foodName: foodName, brand: brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: optionalDouble(row, "fiber_g"), sugar: optionalDouble(row, "sugar_g"),
                sodium: optionalDouble(row, "sodium_mg"),
                servingAmount: servingAmount, servingUnit: servingUnit,
                servingWeightGrams: optionalDouble(row, "serving_weight_grams"), isCustom: isCustom,
                foodKey: optionalString(row, "food_key"),
                cholesterol: optionalDouble(row, "cholesterol_mg"), vitaminC: optionalDouble(row, "vitamin_c_mg"),
                vitaminD: optionalDouble(row, "vitamin_d_mcg"), vitaminB12: optionalDouble(row, "vitamin_b12_mcg"),
                calcium: optionalDouble(row, "calcium_mg"), iron: optionalDouble(row, "iron_mg"),
                magnesium: optionalDouble(row, "magnesium_mg"), potassium: optionalDouble(row, "potassium_mg"),
                zinc: optionalDouble(row, "zinc_mg"))
            entry.sortOrder = optionalDouble(row, "sort_order") ?? 0
            outcome.toInsert.append(entry)
            outcome.counts.inserted += 1
        }
        return outcome
    }

    // MARK: Workouts (grouped by day + name; same-day+name upsert replaces)

    private struct SessionKey: Hashable {
        let day: Date
        let name: String
        // Patch 514: 1-based index among same-day,
        // same-name sessions (`session_occurrence`).
        // Absent column (older export) reads as 1 for
        // every row — exactly the old grouping.
        let occurrence: Int
    }

    private struct PendingSet {
        let sortIndex: Int?
        let order: Int
        let set: LoggedSet
    }

    private struct PendingExercise {
        let name: String
        var sets: [PendingSet]
        // Patch 154.1 (F130): exercise-level columns, captured
        // from the exercise's first row (mirroring the
        // first-wins duration rule below).
        var note: String? = nil
        var isSupersetWithNext: Bool = false
        // Patch 265 (P1-14): library id + post-workout
        // feedback from the exercise's first row. Nil means
        // the column was absent or empty; resolution against
        // the existing exercise happens at build time below.
        var exerciseId: String? = nil
        var feedback: ExerciseFeedback? = nil
        // Patch 206 (W6-12): true once a set-less placeholder
        // row has claimed this occurrence — a placeholder is a
        // whole exercise, so a later same-named row starts a
        // new occurrence instead of merging into it.
        var isPlaceholder: Bool = false
    }

    private struct PendingSession {
        let day: Date
        let name: String
        // Patch 514: see SessionKey.occurrence.
        let occurrence: Int
        let firstDate: Date
        var durationMinutes: Int?
        var exercises: [PendingExercise]
        // Patch 154.1 (F130): session-level column, captured
        // from the session's first row (so an exercise-less
        // session's placeholder row still carries it).
        var isOutsideWorkout: Bool = false
        var hasOutsideWorkoutValue: Bool = false
        // Patch 206 (F213): Patch 204 tombstones from the
        // session's first row. Nil means "unknown" — column
        // absent (older export) or unparseable — and the
        // upsert then keeps stored tombstones; a parsed array
        // (including empty) applies exactly.
        var removedExerciseIds: [String]? = nil
        var hasRemovedExerciseIdsValue: Bool = false
        // Patch 295: accessory flag, first row wins; nil =
        // column absent (older export), keep stored value.
        var isAccessoryWorkout: Bool? = nil
        var hasAccessoryValue: Bool = false
        // Patch 522: stable session identity from the
        // file's `session_id`, first row wins; nil =
        // column absent (older export), empty cell
        // (pre-522 session), or unparseable — import then
        // matches by occurrence exactly as before.
        var sessionUUID: UUID? = nil
        var hasSessionUUIDValue: Bool = false
        // Patch 723: stamped mesocycle week label, first
        // row wins; nil = column absent (older export),
        // keep stored value. Empty cell with the column
        // present clears, like the other session columns.
        var mesocycleWeekLabel: String? = nil
        var hasMesocycleWeekLabelValue: Bool = false
    }

    static func importWorkouts(_ rows: [[String: String]], existing: [WorkoutSession]) -> ImportOutcome<WorkoutSession> {
        // Patch 154.1 (F130): the four new columns round-trip
        // here. Column presence is per column, read from the
        // row dictionaries themselves: `dictionaries(from:)`
        // keys a column only when it is in the header, so a
        // key present in any row means the column exists in
        // this file. When a column is ABSENT (an older
        // export), the same-day+name upsert keeps the
        // existing session's values for that field — set
        // notes by set position within the matching exercise,
        // exercise note/superset flag by matching exercise
        // name, `isOutsideWorkout` from the session — instead
        // of replacing the session stripped of them. When a
        // column is PRESENT, its file values apply exactly
        // (empty = no note / false), including clearing a
        // stored value. A fresh insert has nothing to keep,
        // so absent columns stay nil/false. No `seconds`
        // column is read: hold durations stay out by the
        // known Patch 185 veto.
        let hasSetNoteColumn = rows.contains { $0["set_note"] != nil }
        let hasExerciseNoteColumn = rows.contains { $0["exercise_note"] != nil }
        let hasSupersetColumn = rows.contains { $0["is_superset_with_next"] != nil }
        let hasOutsideWorkoutColumn = rows.contains { $0["is_outside_workout"] != nil }
        // Patch 206 (F213): tombstone column, same
        // absent-column rule as the F130 columns above.
        let hasRemovedExerciseIdsColumn = rows.contains { $0["removed_exercise_ids"] != nil }
        // Patch 265 (P1-14): same absent-column rule.
        let hasExerciseIdColumn = rows.contains { $0["exercise_id"] != nil }
        let hasFeedbackColumn = rows.contains { $0["exercise_feedback"] != nil }
        let hasAccessoryColumn = rows.contains { $0["is_accessory_workout"] != nil }
        let hasMesocycleWeekLabelColumn = rows.contains { $0["mesocycle_week_label"] != nil }
        var outcome = ImportOutcome<WorkoutSession>()
        var sessions: [PendingSession] = []
        var sessionIndexes: [SessionKey: Int] = [:]
        for (order, row) in rows.enumerated() {
            guard let date = parseDate(row["date"]),
                  let workoutName = nonEmptyString(row, "workout_name") else {
                outcome.counts.skipped += 1
                continue
            }
            // Patch 514: absent/empty/unparseable occurrence
            // is 1 (older exports group exactly as before);
            // a sane positive index separates same-day,
            // same-name sessions the exporter numbered.
            let parsedOccurrence = parseInt(row["session_occurrence"]) ?? 1
            let occurrence = (1...1_000).contains(parsedOccurrence) ? parsedOccurrence : 1
            let key = SessionKey(day: startOfDay(date), name: workoutName,
                                 occurrence: occurrence)
            let sessionIndex: Int
            if let found = sessionIndexes[key] {
                sessionIndex = found
            } else {
                sessionIndex = sessions.count
                sessionIndexes[key] = sessionIndex
                sessions.append(PendingSession(day: key.day, name: workoutName,
                                               occurrence: occurrence, firstDate: date,
                                               durationMinutes: nil, exercises: []))
            }
            if sessions[sessionIndex].durationMinutes == nil,
               let duration = parseInt(row["duration_minutes"]),
               // Patch 206 (W6-14): an absurd duration is
               // dropped (nil), never stored; the session and
               // its sets still import.
               (0...10_080).contains(duration) {
                sessions[sessionIndex].durationMinutes = duration
            }
            // Patch 206 (F213): first row wins for tombstones,
            // captured before the exercise guard so an
            // exercise-less session's placeholder row still
            // carries them. Empty field = no tombstones (a
            // parsed empty array, which clears on upsert);
            // unparseable JSON stays nil = keep stored values,
            // never a guessed clear.
            if hasRemovedExerciseIdsColumn, !sessions[sessionIndex].hasRemovedExerciseIdsValue {
                sessions[sessionIndex].hasRemovedExerciseIdsValue = true
                let raw = row["removed_exercise_ids"] ?? ""
                if raw.isEmpty {
                    sessions[sessionIndex].removedExerciseIds = []
                } else if let data = raw.data(using: .utf8),
                          let ids = try? JSONDecoder().decode([String].self, from: data) {
                    sessions[sessionIndex].removedExerciseIds = ids
                }
            }
            // Patch 154.1 (F130): first row wins for the
            // session-level flag, captured before the
            // exercise guard so an exercise-less session's
            // placeholder row still carries it. An unparseable
            // value reads as false, like `is_complete` below.
            if !sessions[sessionIndex].hasOutsideWorkoutValue {
                sessions[sessionIndex].isOutsideWorkout = parseBool(row["is_outside_workout"]) ?? false
                sessions[sessionIndex].hasOutsideWorkoutValue = true
            }
            if hasAccessoryColumn, !sessions[sessionIndex].hasAccessoryValue {
                sessions[sessionIndex].hasAccessoryValue = true
                sessions[sessionIndex].isAccessoryWorkout =
                    parseBool(row["is_accessory_workout"]) ?? false
            }
            // Patch 522: first row wins for the session
            // identity, captured before the exercise guard
            // so an exercise-less session's placeholder row
            // still carries it. An absent column, empty
            // cell, or unparseable value stays nil and the
            // occurrence match below decides, as before.
            if !sessions[sessionIndex].hasSessionUUIDValue {
                sessions[sessionIndex].hasSessionUUIDValue = true
                if let raw = nonEmptyString(row, "session_id") {
                    sessions[sessionIndex].sessionUUID = UUID(uuidString: raw)
                }
            }
            if hasMesocycleWeekLabelColumn, !sessions[sessionIndex].hasMesocycleWeekLabelValue {
                sessions[sessionIndex].hasMesocycleWeekLabelValue = true
                sessions[sessionIndex].mesocycleWeekLabel =
                    nonEmptyString(row, "mesocycle_week_label")
            }
            guard let exerciseName = nonEmptyString(row, "exercise") else {
                // Placeholder row for a session with no exercises.
                continue
            }
            // A set row carries a set index, a weight, or reps. A
            // row with none of those is a set-less exercise
            // placeholder and contributes no set.
            let hasSetCells = nonEmptyString(row, "set_index") != nil
                || nonEmptyString(row, "weight_lbs") != nil
                || nonEmptyString(row, "reps") != nil
            // Patch 206 (W6-12): the same exercise logged as two
            // entries in one session exports as two blocks with
            // the same name; keying by name alone merged them
            // into one entry (second note/superset flag lost).
            // Occurrence rule, from the export's own shape: a
            // placeholder row is a whole set-less exercise, and
            // a set block's indexes run 1,2,3… — so a row
            // starts a NEW occurrence when the last same-named
            // exercise is already a placeholder, when this row
            // is a placeholder and any same-named exercise
            // exists, or when its set index does not advance
            // past the last occurrence's highest index (the
            // second block restarts at 1). Ordinary single
            // blocks are untouched.
            let setIndex = parseInt(row["set_index"])
            let lastSameName = sessions[sessionIndex].exercises.lastIndex(where: { $0.name == exerciseName })
            var startsNewOccurrence = lastSameName == nil
            if let lastSameName {
                let last = sessions[sessionIndex].exercises[lastSameName]
                if last.isPlaceholder || !hasSetCells {
                    startsNewOccurrence = true
                } else if let setIndex,
                          let highest = last.sets.compactMap(\.sortIndex).max(),
                          setIndex <= highest {
                    startsNewOccurrence = true
                }
            }
            let exerciseIndex: Int
            let isNewExercise: Bool
            if !startsNewOccurrence, let lastSameName {
                exerciseIndex = lastSameName
                isNewExercise = false
            } else {
                exerciseIndex = sessions[sessionIndex].exercises.count
                isNewExercise = true
                sessions[sessionIndex].exercises.append(PendingExercise(name: exerciseName, sets: []))
            }
            if isNewExercise {
                // Patch 154.1 (F130): exercise-level columns,
                // captured from the exercise's first row —
                // before the set-cells guard, so a set-less
                // exercise's placeholder row carries them.
                // An unparseable flag reads as false, like
                // `is_complete` below.
                sessions[sessionIndex].exercises[exerciseIndex].note = optionalString(row, "exercise_note")
                sessions[sessionIndex].exercises[exerciseIndex].isSupersetWithNext = parseBool(row["is_superset_with_next"]) ?? false
                // Patch 265 (P1-14): an unknown feedback value
                // drops just the feedback, never the exercise
                // (the effort rule).
                sessions[sessionIndex].exercises[exerciseIndex].exerciseId = optionalString(row, "exercise_id")
                sessions[sessionIndex].exercises[exerciseIndex].feedback =
                    ExerciseFeedback(rawValue: rawText(row, "exercise_feedback"))
            }
            guard hasSetCells else {
                sessions[sessionIndex].exercises[exerciseIndex].isPlaceholder = true
                continue
            }
            guard let weight = parseDouble(row["weight_lbs"]),
                  let reps = parseInt(row["reps"]),
                  // Patch 206 (W6-14): sane set values only.
                  isSane(weight, 0...10_000),
                  (0...10_000).contains(reps) else {
                outcome.counts.skipped += 1
                continue
            }
            // Unknown set_type falls back to working; only a bad
            // weight/reps drops the row. An unknown effort drops
            // just the effort, never the set.
            let setType = SetType(rawValue: rawText(row, "set_type")) ?? .working
            let effort = Effort(rawValue: rawText(row, "effort"))
            let isComplete = parseBool(row["is_complete"]) ?? false
            // Patch 154.1 (F130): the set note comes from the
            // file only when the column exists; otherwise nil
            // here, and the upsert below keeps the existing
            // set's note by position.
            let setNote = hasSetNoteColumn ? optionalString(row, "set_note") : nil
            let set = LoggedSet(weight: weight, reps: reps, type: setType,
                                effort: effort, note: setNote, isComplete: isComplete)
            sessions[sessionIndex].exercises[exerciseIndex].sets.append(
                PendingSet(sortIndex: setIndex, order: order, set: set))
        }
        // Patch 522: a stored session is claimed by at
        // most one pending session in this import. Two
        // file sessions carrying the same identity (a
        // hand-edited or duplicated backup) must not both
        // write into one record — the second inserts as
        // its own session instead of overwriting the
        // first. Identities already stored, and identities
        // inserted by this import, are tracked so an
        // insert never duplicates one either.
        var claimedSessionIDs: Set<ObjectIdentifier> = []
        var storedSessionUUIDs = Set(existing.compactMap(\.sessionUUID))
        for pending in sessions {
            // Patch 522: identity first. A `session_id`
            // match must still be the same day + name (a
            // hand-edited file pointing an identity at a
            // different workout falls through to the
            // occurrence match instead of overwriting it).
            // Patch 514: otherwise match the occurrence-th
            // stored same-day, same-name session in date
            // order — the order the exporter numbered them
            // in. An occurrence beyond the stored count
            // inserts a new session instead of merging
            // into the first; occurrence 1 (every older
            // export) matches the first, exactly as
            // before. A candidate already claimed by an
            // earlier pending session is never reused.
            let sameDayName = existing
                .filter { startOfDay($0.date) == pending.day && $0.workoutName == pending.name }
                .sorted { $0.date < $1.date }
            var match: WorkoutSession? = nil
            if let pendingUUID = pending.sessionUUID {
                match = sameDayName.first {
                    $0.sessionUUID == pendingUUID
                        && !claimedSessionIDs.contains(ObjectIdentifier($0))
                }
            }
            if match == nil, pending.occurrence <= sameDayName.count {
                let candidate = sameDayName[pending.occurrence - 1]
                if !claimedSessionIDs.contains(ObjectIdentifier(candidate)) {
                    match = candidate
                }
            }
            if let match {
                claimedSessionIDs.insert(ObjectIdentifier(match))
            }
            // Patch 206 (W6-12): same-named occurrences match
            // existing same-named exercises by occurrence
            // order, not all against the first.
            var occurrenceCounts: [String: Int] = [:]
            let exercises = pending.exercises.map { pendingExercise in
                let occurrence = occurrenceCounts[pendingExercise.name, default: 0]
                occurrenceCounts[pendingExercise.name] = occurrence + 1
                let orderedSets = pendingExercise.sets
                    .sorted { ($0.sortIndex ?? Int.max, $0.order) < ($1.sortIndex ?? Int.max, $1.order) }
                    .map(\.set)
                // Patch 154.1 (F130): when a column is absent,
                // keep the matching existing values (exercise
                // by name, set by position within it); when
                // present, the pending values above apply.
                let sameNameExisting = match?.exercises.filter { $0.exerciseName == pendingExercise.name } ?? []
                let existingExercise = occurrence < sameNameExisting.count
                    ? sameNameExisting[occurrence] : nil
                var resolvedSets = orderedSets
                // Patch 331: workouts.csv has no seconds column,
                // so re-importing over stored sessions erased
                // hold durations. Keep them by position, like
                // every other absent column.
                if let existingExercise {
                    for index in resolvedSets.indices where index < existingExercise.sets.count {
                        resolvedSets[index].seconds = existingExercise.sets[index].seconds
                    }
                }
                if !hasSetNoteColumn, let existingExercise {
                    for index in resolvedSets.indices where index < existingExercise.sets.count {
                        resolvedSets[index].note = existingExercise.sets[index].note
                    }
                }
                let exerciseNote = hasExerciseNoteColumn ? pendingExercise.note : existingExercise?.note
                let isSupersetWithNext = hasSupersetColumn
                    ? pendingExercise.isSupersetWithNext
                    : (existingExercise?.isSupersetWithNext ?? false)
                // Patch 265 (P1-14): the library id round-trips
                // when the column exists. Absent column (older
                // export) keeps the matching existing id; an
                // empty cell in a present column, or no match,
                // falls back to the name (never a guessed
                // slug). Feedback follows the same rule: a
                // present column applies exactly (empty clears),
                // an absent one keeps the stored value.
                let exerciseId = hasExerciseIdColumn
                    ? (pendingExercise.exerciseId ?? pendingExercise.name)
                    : (existingExercise?.exerciseId ?? pendingExercise.name)
                let feedback = hasFeedbackColumn
                    ? pendingExercise.feedback
                    : existingExercise?.feedback
                return LoggedExercise(exerciseId: exerciseId,
                                      exerciseName: pendingExercise.name, sets: resolvedSets,
                                      note: exerciseNote, isSupersetWithNext: isSupersetWithNext,
                                      feedback: feedback)
            }
            let isOutsideWorkout = hasOutsideWorkoutColumn
                ? pending.isOutsideWorkout
                : (match?.isOutsideWorkout ?? false)
            // Patch 295: a partial grouped import must not
            // replace a complete record. File exercises
            // substitute same-name occurrences in place;
            // stored exercises the file never mentions are
            // kept, and a matched exercise keeps stored sets
            // beyond the file's set count. New file exercises
            // append. (Import deletes nothing.)
            var mergedExercises = exercises
            if let match {
                var fileByName: [String: [LoggedExercise]] = [:]
                for exercise in exercises {
                    fileByName[exercise.exerciseName, default: []].append(exercise)
                }
                var usedByName: [String: Int] = [:]
                mergedExercises = match.exercises.map { stored in
                    let occurrence = usedByName[stored.exerciseName, default: 0]
                    usedByName[stored.exerciseName] = occurrence + 1
                    guard let candidates = fileByName[stored.exerciseName],
                          occurrence < candidates.count else { return stored }
                    var merged = candidates[occurrence]
                    if merged.sets.count < stored.sets.count {
                        merged.sets += stored.sets[merged.sets.count...]
                    }
                    return merged
                }
                var appendedByName: [String: Int] = [:]
                for exercise in exercises {
                    let occurrence = appendedByName[exercise.exerciseName, default: 0]
                    appendedByName[exercise.exerciseName] = occurrence + 1
                    let storedCount = match.exercises.filter {
                        $0.exerciseName == exercise.exerciseName
                    }.count
                    if occurrence >= storedCount {
                        mergedExercises.append(exercise)
                    }
                }
            }
            // Patch 206 (F213): parsed tombstones apply exactly
            // (empty clears); absent/unparseable keeps the
            // stored list on upsert and stays empty on insert.
            let removedIds = pending.removedExerciseIds
            if let match {
                let duration = pending.durationMinutes ?? match.durationMinutes
                let outsideWorkout = isOutsideWorkout
                let accessory = pending.isAccessoryWorkout
                let finalExercises = mergedExercises
                // Patch 522: complete a missing identity,
                // never change an existing one. A matched
                // pre-522 session adopts the file's
                // `session_id` when it has one, so the next
                // export/restore matches by identity; with
                // no file identity it mints one here for
                // the same reason. Content and counts are
                // exactly as before either way.
                let identityToAssign: UUID? = match.sessionUUID == nil
                    ? (pending.sessionUUID.flatMap {
                        storedSessionUUIDs.contains($0) ? nil : $0
                    } ?? UUID())
                    : nil
                if let identityToAssign {
                    storedSessionUUIDs.insert(identityToAssign)
                }
                outcome.toUpdate.append((existing: match, apply: { session in
                    // Same day by construction; keep the
                    // stored timestamp and duration when the
                    // file carries neither (Patch 295).
                    session.durationMinutes = duration
                    session.isOutsideWorkout = outsideWorkout
                    session.exercises = finalExercises
                    if let accessory {
                        session.isAccessoryWorkout = accessory ? true : nil
                    }
                    if let removedIds {
                        session.removedExerciseIds = removedIds
                    }
                    if session.sessionUUID == nil, let identityToAssign {
                        session.sessionUUID = identityToAssign
                    }
                    if pending.hasMesocycleWeekLabelValue {
                        session.mesocycleWeekLabel = pending.mesocycleWeekLabel
                    }
                }))
                outcome.counts.updated += 1
            } else {
                // Patch 522: the restored session keeps
                // the identity it exported, so re-importing
                // the same backup matches it instead of
                // inserting a twin. An identity already
                // stored (claimed above, or under a
                // different day/name) is never duplicated:
                // the insert mints a fresh one instead.
                let insertUUID: UUID? = pending.sessionUUID.flatMap {
                    storedSessionUUIDs.contains($0) ? nil : $0
                }
                let session = WorkoutSession(date: pending.firstDate, workoutName: pending.name,
                                             isOutsideWorkout: isOutsideWorkout,
                                             durationMinutes: pending.durationMinutes, exercises: exercises,
                                             removedExerciseIds: removedIds ?? [],
                                             isAccessoryWorkout: pending.isAccessoryWorkout == true ? true : nil,
                                             sessionUUID: insertUUID,
                                             mesocycleWeekLabel: pending.mesocycleWeekLabel)
                if let assigned = session.sessionUUID {
                    storedSessionUUIDs.insert(assigned)
                }
                outcome.toInsert.append(session)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Hydration (append, count-aware de-dupe)

    private struct HydrationKey: Hashable {
        let date: Date
        let drink: String
        let amount: Double
        let isCustom: Bool
    }

    static func importHydration(_ rows: [[String: String]], existing: [HydrationEntry]) -> ImportOutcome<HydrationEntry> {
        var outcome = ImportOutcome<HydrationEntry>()
        // Patch 206 (F163 shape): count-aware, so two identical
        // same-second logs both restore.
        var dedupe = CountAwareDedupe(existingKeys: existing.map {
            HydrationKey(date: keyDate($0.date), drink: $0.drinkName, amount: $0.amountOz, isCustom: $0.isCustomDrink)
        })
        for row in rows {
            guard let date = parseDate(row["date"]),
                  let drink = nonEmptyString(row, "drink"),
                  let amount = parseDouble(row["amount_oz"]),
                  // Patch 206 (W6-14): positive, plausible ounces.
                  isSane(amount, 0.000_001...10_000),
                  let isCustom = requiredBool(row, "is_custom_drink") else {
                outcome.counts.skipped += 1
                continue
            }
            let key = HydrationKey(date: keyDate(date), drink: drink, amount: amount, isCustom: isCustom)
            guard !dedupe.isDuplicate(key) else {
                outcome.counts.skipped += 1
                continue
            }
            let entry = HydrationEntry(date: date, drinkName: drink, amountOz: amount, isCustomDrink: isCustom)
            // Patch 545: restore drag order when the column
            // is present; older exports leave 0 (log order).
            entry.sortOrder = optionalDouble(row, "sort_order") ?? 0
            outcome.toInsert.append(entry)
            outcome.counts.inserted += 1
        }
        return outcome
    }

    // MARK: Tape measurements (grouped by day; merged into the day's set)

    private struct PendingTapeGroup {
        let day: Date
        let firstDate: Date
        var measurements: [TapeMeasurement]
        /// Placeholder rows that carried nothing restorable (no
        /// measurement): counted skipped only when no set is
        /// created for the day.
        var placeholderRows: Int
        /// The set's body-fat estimate (Patch 102): first
        /// non-empty `body_fat_pct` value in the group wins.
        var bodyFatPct: Double?
        /// Patch 275: Front/Side/Back slots, first non-empty wins.
        var photoSlotsRaw: String = ""
        /// Patch 265 (P1-14): progress-photo filename
        /// references from `photo_filenames`, unioned across
        /// the group's rows in first-seen order.
        var photoFilenames: [String] = []
    }

    /// Patch 265 (P1-14): one `photo_filenames` cell split
    /// into safe references. Only plain basenames survive:
    /// anything carrying a path separator or a dot-segment
    /// is dropped, never stored — the reference must name a
    /// file inside Documents/ProgressPhotos and nothing
    /// else. A missing file is fine (placeholder render);
    /// a path escaping the folder is not.
    private static func photoFilenameRefs(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        var refs: [String] = []
        for piece in value.split(separator: ";") {
            let name = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != ".", name != "..",
                  !name.contains("/"), !name.contains("\\"),
                  !refs.contains(name) else { continue }
            refs.append(name)
        }
        return refs
    }

    /// Patch 700: the tape site spellings the app stores and
    /// looks up exactly (ProgressView's measuring order, plus
    /// Height), matched case-insensitively on import.
    private static func canonicalTapeSite(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let known = [
            "Neck", "Shoulder", "Chest", "Waist", "Abdomen", "Hip",
            "L-Thigh", "L-Calf", "R-Thigh", "R-Calf",
            "L-Forearm", "L-Bicep", "R-Forearm", "R-Bicep", "Height",
        ]
        return known.first { $0.lowercased() == trimmed.lowercased() } ?? trimmed
    }

    static func importTapeMeasurements(_ rows: [[String: String]], existing: [ProgressPhotoSet]) -> ImportOutcome<ProgressPhotoSet> {
        var outcome = ImportOutcome<ProgressPhotoSet>()
        var groups: [PendingTapeGroup] = []
        var groupIndexes: [Date: Int] = [:]
        for row in rows {
            guard let date = parseDate(row["date"]) else {
                outcome.counts.skipped += 1
                outcome.counts.noteSkip(
                    "A tape row was skipped: its \"date\" could not be read.")
                continue
            }
            let day = startOfDay(date)
            let groupIndex: Int
            if let found = groupIndexes[day] {
                groupIndex = found
            } else {
                groupIndex = groups.count
                groupIndexes[day] = groupIndex
                groups.append(PendingTapeGroup(day: day, firstDate: date, measurements: [], placeholderRows: 0, bodyFatPct: nil))
            }
            // Body-fat estimate (Patch 102): first non-empty
            // value in the group wins; captured before the site
            // guard so a body-fat-only set (no tapes) keeps it.
            if groups[groupIndex].bodyFatPct == nil, let importedBF = optionalDouble(row, "body_fat_pct"),
               isSane(importedBF, 0...100) {
                groups[groupIndex].bodyFatPct = importedBF
            }
            // Patch 265 (P1-14): photo references, captured
            // before the site guard so a photo-only set's
            // placeholder row carries them.
            if groups[groupIndex].photoSlotsRaw.isEmpty,
               let slots = nonEmptyString(row, "photo_slots") {
                groups[groupIndex].photoSlotsRaw = slots
            }
            for ref in photoFilenameRefs(row["photo_filenames"])
            where !groups[groupIndex].photoFilenames.contains(ref) {
                groups[groupIndex].photoFilenames.append(ref)
            }
            guard let rawSite = nonEmptyString(row, "site") else {
                groups[groupIndex].placeholderRows += 1
                continue
            }
            // Patch 700: a known site written in another case
            // ("waist", "NECK") imports under the spelling the
            // app itself stores and looks up ("Waist", "Neck")
            // — an exact-match lookup would otherwise never
            // see the imported reading. Unknown sites keep
            // their own spelling, trimmed.
            let site = Self.canonicalTapeSite(rawSite)
            guard let first = parseDouble(row["first"]),
                  // Patch 206 (W6-14): tape values are positive
                  // body measurements in inches or centimetres.
                  isSane(first, 0.000_001...1_000) else {
                outcome.counts.skipped += 1
                outcome.counts.noteSkip(
                    "A \(site) tape row was skipped: its \"first\" reading is missing or not a plausible measurement.")
                continue
            }
            // Patch 700: one reading is a complete tape entry.
            // The app's own save stores a single entered
            // reading as first == second, so an empty "second"
            // means exactly that — it is not a missing value
            // and must not skip the row (the Dec 30 three-week
            // seed's waist/neck rows all carry one reading).
            // A present-but-invalid second still skips, with
            // the reason reported.
            let second: Double
            if rawText(row, "second").isEmpty {
                second = first
            } else if let parsed = parseDouble(row["second"]),
                      isSane(parsed, 0.000_001...1_000) {
                second = parsed
            } else {
                outcome.counts.skipped += 1
                outcome.counts.noteSkip(
                    "A \(site) tape row was skipped: its \"second\" reading is not a plausible measurement.")
                continue
            }
            let unit = rawText(row, "unit").lowercased()
            let measurement = TapeMeasurement(site: site, first: first, second: second,
                                              unit: unit.isEmpty ? "in" : unit)
            if let found = groups[groupIndex].measurements.firstIndex(where: { $0.site == site }) {
                let current = groups[groupIndex].measurements[found]
                if current.first == first && current.second == second && current.unit == measurement.unit {
                    outcome.counts.skipped += 1
                } else {
                    groups[groupIndex].measurements[found] = measurement
                }
            } else {
                groups[groupIndex].measurements.append(measurement)
            }
        }
        for group in groups {
            if let match = existing.first(where: { startOfDay($0.date) == group.day }) {
                var merged = match.tapeMeasurements
                var changed = false
                for measurement in group.measurements {
                    if let found = merged.firstIndex(where: { $0.site == measurement.site }) {
                        if merged[found].first == measurement.first
                            && merged[found].second == measurement.second
                            && merged[found].unit == measurement.unit {
                            outcome.counts.skipped += 1
                        } else {
                            merged[found] = measurement
                            changed = true
                        }
                    } else {
                        merged.append(measurement)
                        changed = true
                    }
                }
                // Body-fat estimate: an imported value replaces
                // a missing or different stored one, mirroring
                // the measurement merge above.
                var newBodyFatPct = match.bodyFatPct
                if let importedBF = group.bodyFatPct, newBodyFatPct != importedBF {
                    newBodyFatPct = importedBF
                    changed = true
                }
                // Patch 265 (P1-14): photo references merge
                // as a union — import adds references, it
                // never removes one the day already holds.
                var mergedFilenames = match.photoFilenames
                for ref in group.photoFilenames where !mergedFilenames.contains(ref) {
                    mergedFilenames.append(ref)
                    changed = true
                }
                let mergedSlots = group.photoSlotsRaw.isEmpty
                    ? match.photoSlotsRaw : group.photoSlotsRaw
                if mergedSlots != match.photoSlotsRaw { changed = true }
                if changed {
                    outcome.toUpdate.append((existing: match, apply: { set in
                        set.tapeMeasurements = merged
                        set.bodyFatPct = newBodyFatPct
                        set.photoFilenames = mergedFilenames
                        set.photoSlotsRaw = mergedSlots
                    }))
                    outcome.counts.updated += 1
                }
            } else if group.measurements.isEmpty, group.bodyFatPct == nil,
                      group.photoFilenames.isEmpty {
                outcome.counts.skipped += group.placeholderRows
            } else {
                let set = ProgressPhotoSet(date: group.firstDate,
                                           photoFilenames: group.photoFilenames,
                                           tapeMeasurements: group.measurements,
                                           bodyFatPct: group.bodyFatPct,
                                           photoSlotsRaw: group.photoSlotsRaw)
                outcome.toInsert.append(set)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Activities (append, count-aware de-dupe; Peloton columns round-trip)

    // Patch 154 (F115) widened the de-dupe key; Patch 206
    // (F216) completes it: EVERY distinguishing field the
    // export carries is in the key — including incline, note,
    // distance unit, and the Peloton extremes the F115 key
    // still omitted despite its comment — so two activities
    // differing only in incline or note no longer collide.
    // Multiplicity (identical rows) is count-aware (F163
    // shape); Peloton rows additionally de-dupe by workout id
    // first, below.
    private struct ActivityKey: Hashable {
        let date: Date
        let kind: ActivityKind
        let customText: String
        let duration: Double?
        let calories: Double?
        let distance: Double?
        let distanceUnit: String
        let avgWatts: Double?
        let avgSpeed: Double?
        let incline: Double?
        let avgHR: Double?
        let note: String
        let source: String
        let pelotonWorkoutId: String
        let maxWatts: Double?
        let avgCadence: Double?
        let maxCadence: Double?
        let maxHR: Double?
        let avgResistance: Double?
        let resistance: Double?
        let maxResistance: Double?
        let totalWorkKJ: Double?
    }

    static func importActivities(_ rows: [[String: String]], existing: [ActivityLog]) -> ImportOutcome<ActivityLog> {
        var outcome = ImportOutcome<ActivityLog>()
        var dedupe = CountAwareDedupe(existingKeys: existing.map {
            ActivityKey(date: keyDate($0.date), kind: $0.kind, customText: $0.customText ?? "",
                        duration: $0.durationMinutes, calories: $0.calories,
                        distance: $0.distance, distanceUnit: $0.distanceUnit,
                        avgWatts: $0.avgWatts, avgSpeed: $0.avgSpeed,
                        incline: $0.incline, avgHR: $0.avgHR, note: $0.note ?? "",
                        source: $0.source ?? "", pelotonWorkoutId: $0.pelotonWorkoutId ?? "",
                        maxWatts: $0.maxWatts, avgCadence: $0.avgCadence,
                        maxCadence: $0.maxCadence, maxHR: $0.maxHR,
                        avgResistance: $0.avgResistance, resistance: $0.resistance,
                        maxResistance: $0.maxResistance, totalWorkKJ: $0.totalWorkKJ)
        })
        // Patch 154 (F115): Peloton rows de-dupe by
        // `peloton_workout_id` FIRST, before the key above, so
        // re-importing the same workout with a shifted
        // timestamp does not duplicate it. This is the import
        // path's own check; the sync path's `shouldImport`
        // id de-duping (PelotonService) is untouched. A blank
        // id is no id — it never matches anything.
        var seenPelotonIds: Set<String> = Set(existing.compactMap { $0.pelotonWorkoutId })
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for row in rows {
            let kindText = rawText(row, "kind")
            guard let date = parseDate(row["date"]),
                  !kindText.isEmpty, let kind = ActivityKind(rawValue: kindText) else {
                outcome.counts.skipped += 1
                continue
            }
            // Patch 206 (W6-14): present-but-absurd numeric
            // cells skip the row (incline may be negative on a
            // decline trainer; heart rates cap at 300).
            guard optionalCellsSane(row, [
                ("duration_minutes", 0...100_000), ("calories", 0...100_000),
                ("distance", 0...100_000), ("avg_watts", 0...100_000),
                ("avg_speed", 0...10_000), ("incline", -100...100),
                ("avg_hr", 0...300), ("max_watts", 0...100_000),
                ("avg_cadence", 0...10_000), ("max_cadence", 0...10_000),
                ("max_hr", 0...300), ("avg_resistance", 0...10_000),
                ("resistance", 0...10_000), ("max_resistance", 0...10_000),
                ("total_work_kj", 0...1_000_000),
            ]) else {
                outcome.counts.skipped += 1
                continue
            }
            let customText = optionalString(row, "custom_text")
            let duration = optionalDouble(row, "duration_minutes")
            let calories = optionalDouble(row, "calories")
            let distance = optionalDouble(row, "distance")
            let distanceUnit = nonEmptyString(row, "distance_unit") ?? "mi"
            let avgWatts = optionalDouble(row, "avg_watts")
            let avgSpeed = optionalDouble(row, "avg_speed")
            let incline = optionalDouble(row, "incline")
            let avgHR = optionalDouble(row, "avg_hr")
            let note = optionalString(row, "note")
            let source = optionalString(row, "source")
            let pelotonWorkoutId = optionalString(row, "peloton_workout_id")
            let maxWatts = optionalDouble(row, "max_watts")
            let avgCadence = optionalDouble(row, "avg_cadence")
            let maxCadence = optionalDouble(row, "max_cadence")
            let maxHR = optionalDouble(row, "max_hr")
            // ActivityLog's init syncs the two resistance
            // spellings; mirror that here so the key matches
            // the stored row on re-import.
            let avgResistance = optionalDouble(row, "avg_resistance") ?? optionalDouble(row, "resistance")
            let resistance = optionalDouble(row, "resistance") ?? optionalDouble(row, "avg_resistance")
            let maxResistance = optionalDouble(row, "max_resistance")
            let totalWorkKJ = optionalDouble(row, "total_work_kj")
            if let pelotonWorkoutId,
               !pelotonWorkoutId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               seenPelotonIds.contains(pelotonWorkoutId) {
                outcome.counts.skipped += 1
                continue
            }
            let key = ActivityKey(date: keyDate(date), kind: kind, customText: customText ?? "",
                                  duration: duration, calories: calories,
                                  distance: distance, distanceUnit: distanceUnit,
                                  avgWatts: avgWatts, avgSpeed: avgSpeed,
                                  incline: incline, avgHR: avgHR, note: note ?? "",
                                  source: source ?? "", pelotonWorkoutId: pelotonWorkoutId ?? "",
                                  maxWatts: maxWatts, avgCadence: avgCadence,
                                  maxCadence: maxCadence, maxHR: maxHR,
                                  avgResistance: avgResistance, resistance: resistance,
                                  maxResistance: maxResistance, totalWorkKJ: totalWorkKJ)
            guard !dedupe.isDuplicate(key) else {
                outcome.counts.skipped += 1
                continue
            }
            if let pelotonWorkoutId,
               !pelotonWorkoutId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                seenPelotonIds.insert(pelotonWorkoutId)
            }
            let log = ActivityLog(
                date: date, kind: kind, customText: customText,
                durationMinutes: duration, calories: calories,
                distance: distance,
                distanceUnit: distanceUnit,
                avgWatts: avgWatts, avgSpeed: avgSpeed,
                incline: incline, avgHR: avgHR,
                note: note,
                source: source,
                pelotonWorkoutId: pelotonWorkoutId,
                maxWatts: maxWatts,
                avgCadence: avgCadence, maxCadence: maxCadence,
                maxHR: maxHR,
                avgResistance: avgResistance,
                resistance: resistance,
                maxResistance: maxResistance,
                totalWorkKJ: totalWorkKJ)
            outcome.toInsert.append(log)
            outcome.counts.inserted += 1
        }
        return outcome
    }

    // MARK: Check-ins (upsert by week start date)

    static func importCheckIns(_ rows: [[String: String]], existing: [CheckInRecord]) -> ImportOutcome<CheckInRecord> {
        // Patch 265 (P1-14): absent `evidence_snapshot`
        // column (older export) keeps a stored snapshot; a
        // present column applies exactly (empty = none).
        let hasEvidenceColumn = rows.contains { $0["evidence_snapshot"] != nil }
        var outcome = ImportOutcome<CheckInRecord>()
        var insertedByDay: [Date: CheckInRecord] = [:]
        for row in rows {
            guard let date = parseDate(row["week_start_date"]),
                  let verdict = nonEmptyString(row, "verdict") else {
                outcome.counts.skipped += 1
                continue
            }
            let changeText = rawText(row, "suggested_calorie_change")
            let change: Int?
            if changeText.isEmpty {
                change = nil
            } else if let parsed = Int(changeText), (-10_000...10_000).contains(parsed) {
                // Patch 206 (W6-14): a suggested change beyond
                // ±10,000 kcal is corruption, not a suggestion.
                change = parsed
            } else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            let evidence = optionalString(row, "evidence_snapshot")
            if let inserted = insertedByDay[day] {
                inserted.weekStartDate = date
                inserted.verdict = verdict
                inserted.appliedCalorieChange = change
                if hasEvidenceColumn { inserted.evidenceSnapshot = evidence }
                outcome.counts.updated += 1
            } else if let match = existing.first(where: { startOfDay($0.weekStartDate) == day }) {
                outcome.toUpdate.append((existing: match, apply: { record in
                    record.weekStartDate = date
                    record.verdict = verdict
                    record.appliedCalorieChange = change
                    if hasEvidenceColumn { record.evidenceSnapshot = evidence }
                }))
                outcome.counts.updated += 1
            } else {
                let record = CheckInRecord(weekStartDate: date, verdict: verdict,
                                           appliedCalorieChange: change,
                                           evidenceSnapshot: evidence)
                insertedByDay[day] = record
                outcome.toInsert.append(record)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Daily check-ins (Patch 275, prepared merge)

    /// Prepared daily-check-in merge: the merged history raw
    /// string, applied by the caller only after the import's
    /// model save succeeds (same pattern as UserDefaults;
    /// Patch 304.8 removed the review gate).
    struct DailyCheckInImport {
        var mergedRaw: String
        var counts = ImportCounts()
        func apply() {
            UserDefaults.standard.set(mergedRaw, forKey: dailyCheckInHistoryStorageKey)
            // Keep the streak day list in step with history.
            let existing = UserDefaults.standard.string(forKey: mesocycleCheckInDaysStorageKey) ?? ""
            var raw = existing
            for entry in dailyCheckInHistory(from: mergedRaw) {
                if let date = entry.date {
                    raw = recordingMesocycleCheckIn(raw: raw, on: date)
                }
            }
            UserDefaults.standard.set(raw, forKey: mesocycleCheckInDaysStorageKey)
        }
    }

    static func prepareDailyCheckInImport(
        _ rows: [[String: String]], existingRaw: String
    ) -> DailyCheckInImport {
        var result = DailyCheckInImport(mergedRaw: existingRaw)
        var entries = dailyCheckInHistory(from: existingRaw)
        for row in rows {
            let dayKey = rawText(row, "date")
            let probe = DailyCheckInEntry(dayKey: dayKey)
            guard probe.date != nil else {
                result.counts.skipped += 1
                continue
            }
            let sorenessText = rawText(row, "soreness")
            let soreness = sorenessText.isEmpty ? 0 : Int(sorenessText)
            let hoursText = rawText(row, "sleep_hours")
            let hours = hoursText.isEmpty ? nil : Double(hoursText)
            guard let soreness, (0...5).contains(soreness),
                  hoursText.isEmpty || (hours != nil && (0...24).contains(hours!)) else {
                result.counts.skipped += 1
                continue
            }
            let entry = DailyCheckInEntry(
                dayKey: dayKey, soreness: soreness,
                sleepQuality: rawText(row, "sleep_quality"),
                sleepHours: hours, effort: rawText(row, "effort"))
            if entries.contains(where: { $0.dayKey == dayKey }) {
                result.counts.updated += 1
            } else {
                result.counts.inserted += 1
            }
            entries.removeAll { $0.dayKey == dayKey }
            entries.append(entry)
        }
        result.mergedRaw = encodedDailyCheckInHistory(entries)
        return result
    }

    // MARK: Cycle starts (merged into the single CycleState)

    static func importCycleStarts(_ rows: [[String: String]], existing: [CycleState]) -> ImportOutcome<CycleState> {
        var outcome = ImportOutcome<CycleState>()
        var seenDays: Set<Date> = []
        var newDays: [Date] = []
        var average: Int?
        for row in rows {
            guard let start = parseDate(row["start_date"]) else {
                outcome.counts.skipped += 1
                continue
            }
            // The average repeats on every row; the first
            // parseable one wins. An unparseable cell is
            // ignored — the starts still import.
            if average == nil, let parsed = parseInt(row["average_cycle_length_days"]),
               (1...365).contains(parsed) {
                average = parsed
            }
            let day = startOfDay(start)
            guard !seenDays.contains(day) else {
                outcome.counts.skipped += 1
                continue
            }
            seenDays.insert(day)
            newDays.append(day)
        }
        guard !newDays.isEmpty else { return outcome }
        if let state = existing.first {
            // Only the first CycleState is merged (the app
            // holds one); any others are left untouched.
            var merged = state.periodStarts.map { startOfDay($0) }
            var added = false
            for day in newDays {
                if merged.contains(day) {
                    outcome.counts.skipped += 1
                } else {
                    merged.append(day)
                    added = true
                }
            }
            merged.sort()
            let newAverage = average ?? state.averageCycleLengthDays
            if added || newAverage != state.averageCycleLengthDays {
                outcome.toUpdate.append((existing: state, apply: { state in
                    // Assign starts first: the setter recomputes
                    // the average from the gaps, and the imported
                    // average (when present) then overrides it.
                    state.periodStarts = merged
                    state.averageCycleLengthDays = newAverage
                }))
                outcome.counts.updated += 1
            }
        } else {
            let state = CycleState(periodStarts: newDays.sorted(), averageCycleLengthDays: average)
            outcome.toInsert.append(state)
            outcome.counts.inserted += 1
        }
        return outcome
    }

    // MARK: Profile (first row only; empty columns leave values untouched)

    static func importProfile(_ rows: [[String: String]], existing: [Profile]) -> ImportOutcome<Profile> {
        var outcome = ImportOutcome<Profile>()
        guard let row = rows.first else { return outcome }
        // Normally one row: extra rows are skipped, never applied.
        outcome.counts.skipped += rows.count - 1
        if rows.count > 1 {
            outcome.counts.noteSkip(
                "Only the first profile row is imported; the extra profile rows were skipped.")
        }
        do {
            let firstName = nonEmptyString(row, "first_name")
            let sex: Sex? = try optionalEnum(row, "sex")
            let ageYears = try validatedInt(row, "age_years")
            let heightInches = try validatedDouble(row, "height_inches")
            let weightLbs = try validatedDouble(row, "weight_lbs")
            let goal: Goal? = try optionalEnum(row, "goal")
            let pace = try validatedDouble(row, "pace_lbs_per_week")
            let activityLevel: ActivityLevel? = try optionalEnum(row, "activity_level")
            let unitsWeight: UnitPreference? = try optionalEnum(row, "units_weight")
            let unitsLength: UnitPreference? = try optionalEnum(row, "units_length")
            let unitsDistance: UnitPreference? = try optionalEnum(row, "units_distance")
            let weekStart: WeekStart? = try optionalEnum(row, "week_start")
            let checkInWeekday = try validatedInt(row, "check_in_weekday")
            // Patch 142 (F104) — STANDALONE IMPORT CLAMP, PRESERVE VERBATIM:
            // clamp `hydrationGoalOz` to the dialog's 1–1000 oz
            // range (H-29) at the import boundary. An imported 0
            // otherwise renders permanently "Goal reached" and
            // 5000 is unreachable, while the goal dialog
            // prefills the out-of-range value it refuses to
            // save. Empty stays nil (untouched), so an absent
            // column never overwrites the stored goal. Patch 154
            // must preserve this clamp verbatim when it reworks
            // this file — do not fold it into another expression
            // or move it into the `apply` closure below.
            let hydrationGoalOz = try validatedDouble(row, "hydration_goal_oz").map { min(1000, max(1, $0)) }
            let customCalorieCenter = try validatedDouble(row, "custom_calorie_center")
            let customProteinTop = try validatedDouble(row, "custom_protein_top")
            let customCarbsTop = try validatedDouble(row, "custom_carbs_top")
            let customFatTop = try validatedDouble(row, "custom_fat_top")
            let mesocycleEnabled = try validatedBool(row, "mesocycle_enabled")
            let mesocycleHardWeeks = try validatedInt(row, "mesocycle_hard_weeks")
            let mesocycleDeloadRepsPct = try validatedPercentFraction(row, "mesocycle_deload_reps_pct")
            let mesocycleDeloadSetsPct = try validatedPercentFraction(row, "mesocycle_deload_sets_pct")
            let mesocycleDeloadWeightPct = try validatedPercentFraction(row, "mesocycle_deload_weight_pct")
            let dexaEnabled = try validatedBool(row, "dexa_enabled")
            let dexaDate = try validatedDate(row, "dexa_date")
            let cycleTrackingEnabled = try validatedBool(row, "cycle_tracking_enabled")
            let cycleDiscreetMode = try validatedBool(row, "cycle_discreet_mode")
            let healthSyncEnabled = try validatedBool(row, "health_sync_enabled")
            let createdAt = try validatedDate(row, "created_at")
            let mesocycleStartDate = try validatedDate(row, "mesocycle_start_date")
            let mesocycleDeloadExtensionWeeks = try validatedInt(row, "mesocycle_deload_extension_weeks")
            // Patch 154 (F116): append-only columns added to
            // the export in this patch. Absent in older exports
            // (empty/nil here), the stored values stay untouched
            // — the same empty-leaves-untouched rule as every
            // other field below.
            let mesocycleDeloadWeeks = try validatedInt(row, "mesocycle_deload_weeks")
            let dailyStepGoal = try validatedInt(row, "daily_step_goal")
            // Patch 268: absent in older exports -> untouched.
            let mesocycleRampEnabled = try validatedBool(row, "mesocycle_ramp_enabled")
            let mesocycleRampStartRepsPct = try validatedPercentFraction(row, "mesocycle_ramp_start_reps_pct")
            let mesocycleRampEndRepsPct = try validatedPercentFraction(row, "mesocycle_ramp_end_reps_pct")
            // Patch 275: Peloton + wizard/rest/age columns.
            let pelotonEnabled = try validatedBool(row, "peloton_enabled")
            let pelotonAccountEmail = nonEmptyString(row, "peloton_account_email")
            let pelotonLastSyncAt = try validatedDate(row, "peloton_last_sync_at")
            let equipmentProfileTags = nonEmptyString(row, "equipment_profile_tags")
            let injuryAreas = nonEmptyString(row, "injury_areas")
            let ageRecordedAt = try validatedDate(row, "age_recorded_at")
            let restSecondsPreference = try validatedInt(row, "rest_seconds_preference")
            // Patch 514: goal-transition state, append-only
            // columns. Absent in older exports -> untouched;
            // present-but-empty clears (below), so a restore
            // can also return to "no transition".
            let goalChangedAt = try validatedDate(row, "goal_changed_at")
            let transitionOriginGoal: Goal? = try optionalEnum(row, "transition_origin_goal")
            let transitionStartedAt = try validatedDate(row, "transition_started_at")
            let transitionDestinationCentre = try validatedDouble(row, "transition_destination_centre")
            // Patch 644: saved-split provenance, append-only.
            // Absent in older exports -> untouched below, except
            // the imported stamp applied when the file writes a
            // split without provenance (see apply).
            let customTargetsSource = nonEmptyString(row, "custom_targets_source")
            let customMacroEngineVersion = try validatedInt(row, "custom_macro_engine_version")
            let customTargetsRefreshDismissedKey = nonEmptyString(row, "custom_targets_refresh_dismissed_key")
            // Patch 677: append-only pause/schedule columns.
            let mesocyclePausedAt = try validatedDate(row, "mesocycle_paused_at")
            let mesocyclePercentageScheduleRaw = nonEmptyString(row, "mesocycle_percentage_schedule")
            // Patch 702: append-only explicit-pick marker.
            // Absent in older exports -> inferred in apply
            // from the imported ramp values (below).
            let mesocycleRampStartPctUserSet = try validatedBool(row, "mesocycle_ramp_start_pct_user_set")
            // Patch 703: append-only rest maps; keys
            // canonicalized, values range-checked by
            // the Profile decoders. Orphan/custom ids
            // are kept (customs import after profile).
            let exerciseRestSecondsRaw = nonEmptyString(row, "exercise_rest_seconds")
            let supersetRestSecondsRaw = nonEmptyString(row, "superset_rest_seconds")
            if let exerciseRestSecondsRaw,
               Profile.decodeRestMap(exerciseRestSecondsRaw) == nil {
                throw CSVImportError.malformed("Unparseable value in the \"exercise_rest_seconds\" column.")
            }
            if let supersetRestSecondsRaw,
               Profile.decodeSupersetRestMap(supersetRestSecondsRaw) == nil {
                throw CSVImportError.malformed("Unparseable value in the \"superset_rest_seconds\" column.")
            }
            if let mesocyclePercentageScheduleRaw,
               mesocyclePercentageSchedule(from: mesocyclePercentageScheduleRaw) == nil {
                throw CSVImportError.malformed("Unparseable value in the \"mesocycle_percentage_schedule\" column.")
            }
            // Patch 206 (W6-14, incl. F145's import half):
            // range-check every numeric field before applying
            // any of it. The exporter cannot produce these
            // values; a hand-edited/corrupted file that does
            // is rejected whole (the catch below counts the
            // row skipped), exactly like an unparseable field.
            // `check_in_weekday` outside 1...7 crashed the
            // Weight analysis page (weekdaySymbols index);
            // pace is capped at 2.0 by setup, deload/ramp
            // percents are stored as fractions (0.60; Patch 700
            // reads a whole percent like 60 as 0.60 above), and the step
            // goal shares the step editor's 0-200,000 range.
            // Bounds are wide on purpose: nonsense is rejected,
            // unusual-but-real profiles are not.
            func requireSane(_ value: Double?, _ range: ClosedRange<Double>, _ column: String) throws {
                if let value, !isSane(value, range) {
                    throw CSVImportError.malformed("Out-of-range value in the \"\(column)\" column.")
                }
            }
            func requireSaneInt(_ value: Int?, _ range: ClosedRange<Int>, _ column: String) throws {
                if let value, !range.contains(value) {
                    throw CSVImportError.malformed("Out-of-range value in the \"\(column)\" column.")
                }
            }
            try requireSaneInt(ageYears, 1...120, "age_years")
            try requireSane(heightInches, 12...108, "height_inches")
            try requireSane(weightLbs, 20...1_500, "weight_lbs")
            try requireSane(pace, 0...2, "pace_lbs_per_week")
            try requireSaneInt(checkInWeekday, 1...7, "check_in_weekday")
            try requireSane(customCalorieCenter, 0...20_000, "custom_calorie_center")
            try requireSane(customProteinTop, 0...5_000, "custom_protein_top")
            try requireSane(customCarbsTop, 0...5_000, "custom_carbs_top")
            try requireSane(customFatTop, 0...5_000, "custom_fat_top")
            try requireSaneInt(mesocycleHardWeeks, 1...52, "mesocycle_hard_weeks")
            try requireSane(mesocycleDeloadRepsPct, 0...2, "mesocycle_deload_reps_pct")
            try requireSane(mesocycleDeloadSetsPct, 0...2, "mesocycle_deload_sets_pct")
            try requireSane(mesocycleDeloadWeightPct, 0...2, "mesocycle_deload_weight_pct")
            try requireSaneInt(mesocycleDeloadExtensionWeeks, 0...52, "mesocycle_deload_extension_weeks")
            try requireSaneInt(mesocycleDeloadWeeks, 1...52, "mesocycle_deload_weeks")
            try requireSaneInt(dailyStepGoal, 0...200_000, "daily_step_goal")
            try requireSane(mesocycleRampStartRepsPct, 0...2, "mesocycle_ramp_start_reps_pct")
            try requireSane(mesocycleRampEndRepsPct, 0...2, "mesocycle_ramp_end_reps_pct")
            try requireSaneInt(restSecondsPreference, 0...3600, "rest_seconds_preference")
            try requireSane(transitionDestinationCentre, 0...20_000, "transition_destination_centre")
            try requireSaneInt(customMacroEngineVersion, 0...100, "custom_macro_engine_version")
            // Patch 295: a column PRESENT in the file with an
            // empty value clears that optional (the exporter
            // writes empty for "never set", and a restore must
            // be able to return to never-set); a column ABSENT
            // from the file (older export) leaves the stored
            // value untouched. Non-optional fields still only
            // apply when non-empty.
            let apply: (Profile) -> Void = { profile in
                if let firstName { profile.firstName = firstName }
                if let sex { profile.sex = sex }
                if let ageYears { profile.ageYears = ageYears }
                if let heightInches { profile.heightInches = heightInches }
                if let weightLbs { profile.weightLbs = weightLbs }
                if let goal { profile.goal = goal }
                if let pace { profile.paceLbsPerWeek = pace }
                if let activityLevel { profile.activityLevel = activityLevel }
                if let unitsWeight { profile.unitsWeight = unitsWeight }
                if let unitsLength { profile.unitsLength = unitsLength }
                if let unitsDistance { profile.unitsDistance = unitsDistance }
                if let weekStart { profile.weekStart = weekStart }
                if let checkInWeekday { profile.checkInWeekday = checkInWeekday }
                if let hydrationGoalOz { profile.hydrationGoalOz = hydrationGoalOz }
                if let customCalorieCenter { profile.customCalorieCenter = customCalorieCenter }
                if let customProteinTop { profile.customProteinTop = customProteinTop }
                if let customCarbsTop { profile.customCarbsTop = customCarbsTop }
                if let customFatTop { profile.customFatTop = customFatTop }
                if let mesocycleEnabled { profile.mesocycleEnabled = mesocycleEnabled }
                if let mesocycleHardWeeks { profile.mesocycleHardWeeks = mesocycleHardWeeks }
                if let mesocycleDeloadRepsPct { profile.mesocycleDeloadRepsPct = mesocycleDeloadRepsPct }
                if let mesocycleDeloadSetsPct { profile.mesocycleDeloadSetsPct = mesocycleDeloadSetsPct }
                if let mesocycleDeloadWeightPct { profile.mesocycleDeloadWeightPct = mesocycleDeloadWeightPct }
                if let dexaEnabled { profile.dexaEnabled = dexaEnabled }
                if let dexaDate { profile.dexaDate = dexaDate }
                if let cycleTrackingEnabled { profile.cycleTrackingEnabled = cycleTrackingEnabled }
                if let cycleDiscreetMode { profile.cycleDiscreetMode = cycleDiscreetMode }
                if let healthSyncEnabled { profile.healthSyncEnabled = healthSyncEnabled }
                if let mesocycleStartDate { profile.mesocycleStartDate = mesocycleStartDate }
                if let mesocycleDeloadExtensionWeeks { profile.mesocycleDeloadExtensionWeeks = mesocycleDeloadExtensionWeeks }
                // Patch 154 (F116): restore the two new columns.
                if let mesocycleDeloadWeeks { profile.mesocycleDeloadWeeks = mesocycleDeloadWeeks }
                if let dailyStepGoal { profile.dailyStepGoal = dailyStepGoal }
                if let mesocycleRampEnabled { profile.mesocycleRampEnabled = mesocycleRampEnabled }
                if let mesocycleRampStartRepsPct { profile.mesocycleRampStartRepsPct = mesocycleRampStartRepsPct }
                if let mesocycleRampEndRepsPct { profile.mesocycleRampEndRepsPct = mesocycleRampEndRepsPct }
                if let pelotonEnabled { profile.pelotonEnabled = pelotonEnabled }
                if let pelotonAccountEmail { profile.pelotonAccountEmail = pelotonAccountEmail }
                if let pelotonLastSyncAt { profile.pelotonLastSyncAt = pelotonLastSyncAt }
                if let equipmentProfileTags { profile.equipmentProfileTags = equipmentProfileTags }
                if let injuryAreas { profile.injuryAreasRaw = injuryAreas }
                if let ageRecordedAt { profile.ageRecordedAt = ageRecordedAt }
                if let restSecondsPreference { profile.restSecondsPreference = restSecondsPreference }
                // Patch 514: restore goal-transition state.
                if let goalChangedAt { profile.goalChangedAt = goalChangedAt }
                if let transitionOriginGoal { profile.transitionOriginGoalRaw = transitionOriginGoal.rawValue }
                if let transitionStartedAt { profile.transitionStartedAt = transitionStartedAt }
                if let transitionDestinationCentre { profile.transitionDestinationCentre = transitionDestinationCentre }
                // Patch 644: restore provenance when the file
                // carries it; a file that writes a split with
                // NO provenance columns (older export / hand
                // file) stamps imported/unknown, so the split
                // is prompted about, never auto-rewritten and
                // never claimed as app-derived.
                if let customTargetsSource { profile.customTargetsSourceRaw = customTargetsSource }
                if let customMacroEngineVersion { profile.customMacroEngineVersion = customMacroEngineVersion }
                if let customTargetsRefreshDismissedKey { profile.customTargetsRefreshDismissedKey = customTargetsRefreshDismissedKey }
                if let mesocyclePausedAt { profile.mesocyclePausedAt = mesocyclePausedAt }
                if let mesocyclePercentageScheduleRaw { profile.mesocyclePercentageScheduleRaw = mesocyclePercentageScheduleRaw }
                if let exerciseRestSecondsRaw,
                   let map = Profile.decodeRestMap(exerciseRestSecondsRaw) {
                    let canonical = Dictionary(map.map {
                        (ExerciseLibrary.canonicalExerciseId($0.key), $0.value)
                    }, uniquingKeysWith: { _, last in last })
                    profile.exerciseRestSecondsRaw = canonical.isEmpty ? nil
                        : (try? JSONEncoder().encode(canonical)).map { String(decoding: $0, as: UTF8.self) }
                }
                if let supersetRestSecondsRaw { profile.supersetRestSecondsRaw = supersetRestSecondsRaw }
                // Patch 702: restore the explicit-pick
                // marker. An older export without the
                // column still carries the ramp values
                // verbatim (above — an imported % is never
                // rewritten); the marker is then inferred
                // only where the file proves a choice: ramp
                // on, or a start % other than the old 60%
                // default. Ramp off at exactly 60% reads
                // as the untouched default (nil), so the
                // first turn-on adopts 70%. No ramp columns
                // at all leaves the marker untouched, and a
                // fresh profile keeps the 70% default.
                if let mesocycleRampStartPctUserSet {
                    profile.mesocycleRampStartPctUserSet = mesocycleRampStartPctUserSet
                } else if let mesocycleRampStartRepsPct {
                    profile.mesocycleRampStartPctUserSet =
                        (mesocycleRampEnabled == true
                         || abs(mesocycleRampStartRepsPct
                                - mesocycleRampStartLegacyDefaultPct) >= 0.0005)
                        ? true : nil
                }
                if customCalorieCenter != nil || customProteinTop != nil
                    || customCarbsTop != nil || customFatTop != nil {
                    if row["custom_targets_source"] == nil {
                        profile.customTargetsSourceRaw = CustomTargetsSource.imported.rawValue
                    }
                    if row["custom_macro_engine_version"] == nil {
                        profile.customMacroEngineVersion = nil
                    }
                    if row["custom_targets_refresh_dismissed_key"] == nil {
                        profile.customTargetsRefreshDismissedKey = nil
                    }
                }
                // Patch 154 (G11): restore `createdAt` onto an
                // existing profile too, not only on the
                // fresh-insert path below, so ordering by
                // `createdAt` matches after a restore.
                if let createdAt { profile.createdAt = createdAt }
                // Patch 295: clear optionals whose column is
                // present but empty (see above).
                func clearIfPresentEmpty(_ column: String, _ clear: () -> Void) {
                    if let raw = row[column],
                       raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        clear()
                    }
                }
                clearIfPresentEmpty("sex") { profile.sex = nil }
                clearIfPresentEmpty("age_years") { profile.ageYears = nil }
                clearIfPresentEmpty("height_inches") { profile.heightInches = nil }
                clearIfPresentEmpty("weight_lbs") { profile.weightLbs = nil }
                clearIfPresentEmpty("custom_calorie_center") { profile.customCalorieCenter = nil }
                clearIfPresentEmpty("custom_protein_top") { profile.customProteinTop = nil }
                clearIfPresentEmpty("custom_carbs_top") { profile.customCarbsTop = nil }
                clearIfPresentEmpty("custom_fat_top") { profile.customFatTop = nil }
                clearIfPresentEmpty("dexa_date") { profile.dexaDate = nil }
                clearIfPresentEmpty("mesocycle_start_date") { profile.mesocycleStartDate = nil }
                clearIfPresentEmpty("mesocycle_deload_extension_weeks") { profile.mesocycleDeloadExtensionWeeks = nil }
                clearIfPresentEmpty("peloton_account_email") { profile.pelotonAccountEmail = nil }
                clearIfPresentEmpty("peloton_last_sync_at") { profile.pelotonLastSyncAt = nil }
                clearIfPresentEmpty("equipment_profile_tags") { profile.equipmentProfileTags = "" }
                clearIfPresentEmpty("injury_areas") { profile.injuryAreasRaw = "" }
                clearIfPresentEmpty("age_recorded_at") { profile.ageRecordedAt = nil }
                // Patch 514: present-but-empty transition
                // columns clear, like every other optional.
                clearIfPresentEmpty("goal_changed_at") { profile.goalChangedAt = nil }
                clearIfPresentEmpty("transition_origin_goal") { profile.transitionOriginGoalRaw = nil }
                clearIfPresentEmpty("transition_started_at") { profile.transitionStartedAt = nil }
                clearIfPresentEmpty("transition_destination_centre") { profile.transitionDestinationCentre = nil }
                // Patch 644: present-but-empty provenance clears.
                clearIfPresentEmpty("custom_targets_source") { profile.customTargetsSourceRaw = nil }
                clearIfPresentEmpty("custom_macro_engine_version") { profile.customMacroEngineVersion = nil }
                clearIfPresentEmpty("custom_targets_refresh_dismissed_key") { profile.customTargetsRefreshDismissedKey = nil }
                clearIfPresentEmpty("mesocycle_paused_at") { profile.mesocyclePausedAt = nil }
                clearIfPresentEmpty("mesocycle_percentage_schedule") { profile.mesocyclePercentageScheduleRaw = nil }
                clearIfPresentEmpty("mesocycle_ramp_start_pct_user_set") { profile.mesocycleRampStartPctUserSet = nil }
                clearIfPresentEmpty("exercise_rest_seconds") { profile.exerciseRestSecondsRaw = nil }
                clearIfPresentEmpty("superset_rest_seconds") { profile.supersetRestSecondsRaw = nil }
                // Patch 644: no split, no stamps — an older
                // export that clears the split (present-empty
                // custom columns, no provenance columns) must
                // not leave provenance describing a split that
                // no longer exists.
                if profile.customCalorieCenter == nil,
                   profile.customProteinTop == nil,
                   profile.customCarbsTop == nil,
                   profile.customFatTop == nil {
                    profile.customTargetsSourceRaw = nil
                    profile.customMacroEngineVersion = nil
                    profile.customTargetsRefreshDismissedKey = nil
                }
                // Patch 376: an imported profile can never land
                // with cycle tracking on for a non-female sex.
                if profile.sex != .female {
                    profile.cycleTrackingEnabled = false
                    profile.cycleDiscreetMode = false
                }
                // Patch 574: an imported anchor aligns to
                // the (possibly imported) week-start day,
                // like every other write of the start date.
                if let start = profile.mesocycleStartDate {
                    profile.mesocycleStartDate = mesocycleAlignedStartDate(
                        start, weekStart: profile.weekStart)
                }
            }
            if let existingProfile = existing.first {
                outcome.toUpdate.append((existing: existingProfile, apply: apply))
                outcome.counts.updated += 1
            } else {
                let profile = Profile()
                apply(profile)
                if let createdAt { profile.createdAt = createdAt }
                outcome.toInsert.append(profile)
                outcome.counts.inserted += 1
            }
        } catch {
            // Any non-empty, unparseable field skips the whole
            // row rather than applying a half-parsed profile.
            // Patch 700: the reason is reported, not discarded
            // — a bare "1 skipped" left the Dec 30 seed's
            // whole-percent profile unexplained.
            outcome.counts.skipped += 1
            outcome.counts.noteSkip(
                "The profile row was skipped: \((error as? LocalizedError)?.errorDescription ?? "a value in it could not be read.")")
        }
        return outcome
    }

    // MARK: Custom foods (upsert by name + brand + barcode, including micros)

    /// Patch 206 (W6-12): barcode joins the key when present,
    /// so two same-named same-brand foods with different
    /// barcodes no longer collapse into one on restore. A
    /// row with no barcode still matches a stored food by
    /// name+brand alone (older exports / hand-made foods).
    private struct CustomFoodKey: Hashable {
        let name: String
        let brand: String
        let barcode: String
    }

    static func importCustomFoods(_ rows: [[String: String]], existing: [CustomFood]) -> ImportOutcome<CustomFood> {
        var outcome = ImportOutcome<CustomFood>()
        var insertedByKey: [CustomFoodKey: CustomFood] = [:]
        for row in rows {
            guard let name = nonEmptyString(row, "name"),
                  let servingAmount = parseDouble(row["serving_amount"]),
                  let servingUnit = nonEmptyString(row, "serving_unit"),
                  let calories = parseDouble(row["calories"]),
                  let protein = parseDouble(row["protein_g"]),
                  let carbs = parseDouble(row["carbs_g"]),
                  let fat = parseDouble(row["fat_g"]),
                  // Patch 206 (W6-14): range validation.
                  isSane(calories, 0...100_000),
                  isSane(protein, 0...10_000), isSane(carbs, 0...10_000),
                  isSane(fat, 0...10_000),
                  isSane(servingAmount, 0.000_001...100_000),
                  optionalCellsSane(row, nutrientCells) else {
                outcome.counts.skipped += 1
                continue
            }
            let brand = optionalString(row, "brand")
            let barcode = optionalString(row, "barcode")
            let key = CustomFoodKey(name: name, brand: brand ?? "", barcode: barcode ?? "")
            let apply: (CustomFood) -> Void = { food in
                food.name = name
                food.brand = brand
                food.servingAmount = servingAmount
                food.servingUnit = servingUnit
                food.servingWeightGrams = optionalDouble(row, "serving_weight_grams")
                food.calories = calories
                food.protein = protein
                food.carbs = carbs
                food.fat = fat
                food.fiber = optionalDouble(row, "fiber_g")
                food.sugar = optionalDouble(row, "sugar_g")
                food.sodium = optionalDouble(row, "sodium_mg")
                food.barcode = optionalString(row, "barcode")
                food.cholesterol = optionalDouble(row, "cholesterol_mg")
                food.vitaminC = optionalDouble(row, "vitamin_c_mg")
                food.vitaminD = optionalDouble(row, "vitamin_d_mcg")
                food.vitaminB12 = optionalDouble(row, "vitamin_b12_mcg")
                food.calcium = optionalDouble(row, "calcium_mg")
                food.iron = optionalDouble(row, "iron_mg")
                food.magnesium = optionalDouble(row, "magnesium_mg")
                food.potassium = optionalDouble(row, "potassium_mg")
                food.zinc = optionalDouble(row, "zinc_mg")
                food.nutritionEdited = row["nutrition_edited"] == "1"
            }
            if let inserted = insertedByKey[key] {
                apply(inserted)
                outcome.counts.updated += 1
            } else if let match = existing.first(where: {
                $0.name == name && ($0.brand ?? "") == key.brand
                    && (key.barcode.isEmpty || ($0.barcode ?? "") == key.barcode)
            }) {
                outcome.toUpdate.append((existing: match, apply: apply))
                outcome.counts.updated += 1
            } else {
                let food = CustomFood(name: name, brand: brand, servingAmount: servingAmount,
                                      servingUnit: servingUnit,
                                      servingWeightGrams: optionalDouble(row, "serving_weight_grams"),
                                      calories: calories, protein: protein, carbs: carbs, fat: fat,
                                      fiber: optionalDouble(row, "fiber_g"), sugar: optionalDouble(row, "sugar_g"),
                                      sodium: optionalDouble(row, "sodium_mg"),
                                      barcode: optionalString(row, "barcode"),
                                      cholesterol: optionalDouble(row, "cholesterol_mg"),
                                      vitaminC: optionalDouble(row, "vitamin_c_mg"),
                                      vitaminD: optionalDouble(row, "vitamin_d_mcg"),
                                      vitaminB12: optionalDouble(row, "vitamin_b12_mcg"),
                                      calcium: optionalDouble(row, "calcium_mg"), iron: optionalDouble(row, "iron_mg"),
                                      magnesium: optionalDouble(row, "magnesium_mg"),
                                      potassium: optionalDouble(row, "potassium_mg"),
                                      zinc: optionalDouble(row, "zinc_mg"),
                                      nutritionEdited: row["nutrition_edited"] == "1")
                insertedByKey[key] = food
                outcome.toInsert.append(food)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    /// Patch 295: merge a grouped snapshot import into the
    /// stored items — file items substitute same-name
    /// occurrences in place, stored items the file never
    /// mentions are kept, new file items append. A partial
    /// file can no longer shrink a complete record.
    private static func mergedSnapshotItems(
        file: [SavedMealItem], stored: [SavedMealItem]
    ) -> [SavedMealItem] {
        var fileByName: [String: [SavedMealItem]] = [:]
        for item in file { fileByName[item.name, default: []].append(item) }
        var usedByName: [String: Int] = [:]
        var merged = stored.map { storedItem in
            let occurrence = usedByName[storedItem.name, default: 0]
            usedByName[storedItem.name] = occurrence + 1
            guard let candidates = fileByName[storedItem.name],
                  occurrence < candidates.count else { return storedItem }
            return candidates[occurrence]
        }
        var appendedByName: [String: Int] = [:]
        for item in file {
            let occurrence = appendedByName[item.name, default: 0]
            appendedByName[item.name] = occurrence + 1
            if occurrence >= stored.filter({ $0.name == item.name }).count {
                merged.append(item)
            }
        }
        return merged
    }

    // MARK: Saved meals (upsert by name + created_at; snapshot merged, Patch 295)

    private struct PendingMealGroup {
        let name: String
        let createdAt: Date
        var items: [SavedMealItem]
        var instructions: [String]
        var instructionsSet: Bool
    }

    /// Patch 265 (P1-14): one saved-meal/recipe snapshot
    /// item from a row, including the append-only micro and
    /// serving-weight columns. Nil when a required cell is
    /// missing or out of range (the caller counts the row
    /// skipped). `unit_weights_grams` is a JSON object;
    /// an unparseable or invalid map drops just that field,
    /// never the item. Absent append columns (older export)
    /// leave those fields nil, as before.
    ///
    /// Patch 347: `weight_per_serving_unit` also accepts the
    /// JSON unit map (`{"g": 1, "tsp": 4.6}`) a hand-authored
    /// file may put there instead of in `unit_weights_grams`.
    /// Before, every non-g/ml recipe ingredient written that
    /// way failed the numeric range check and was skipped
    /// (40 of 90 rows in the Dec 20 recipes file). The map
    /// merges into `unitWeightsGrams`, the serving unit's
    /// entry becomes the per-unit bridge, and a
    /// `serving_weight_grams` that merely repeats the
    /// per-unit weight is read as the listed serving's total
    /// (amount x per-unit) instead of one unit's weight.
    private static func snapshotItem(
        _ row: [String: String], name: String
    ) -> SavedMealItem? {
        guard let calories = parseDouble(row["calories"]),
              let protein = parseDouble(row["protein_g"]),
              let carbs = parseDouble(row["carbs_g"]),
              let fat = parseDouble(row["fat_g"]),
              let servingAmount = parseDouble(row["serving_amount"]),
              let servingUnit = nonEmptyString(row, "serving_unit"),
              // Patch 206 (W6-14): range validation, extended
              // by Patch 265 to the append columns. The weight
              // bridge is validated below (Patch 347), since
              // it may be a JSON map rather than a number.
              isSane(calories, 0...100_000),
              isSane(protein, 0...10_000), isSane(carbs, 0...10_000),
              isSane(fat, 0...10_000),
              isSane(servingAmount, 0.000_001...100_000),
              optionalCellsSane(row, nutrientCells.filter {
                  $0.key != "weight_per_serving_unit"
              }) else {
            return nil
        }
        var unitWeights: [String: Double]?
        if let raw = optionalString(row, "unit_weights_grams"),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            let valid = decoded.filter {
                !$0.key.isEmpty && isSane($0.value, 0.000_001...100_000)
            }
            unitWeights = valid.isEmpty ? nil : valid
        }
        var weightPerServingUnit: Double?
        var servingWeightGrams = optionalDouble(row, "serving_weight_grams")
        let bridgeText = rawText(row, "weight_per_serving_unit")
        if !bridgeText.isEmpty {
            if let numeric = parseDouble(bridgeText) {
                guard isSane(numeric, 0.000_001...100_000) else { return nil }
                weightPerServingUnit = numeric
            } else if let data = bridgeText.data(using: .utf8),
                      let decoded = try? JSONDecoder().decode(
                          [String: Double].self, from: data) {
                let valid = decoded.filter {
                    !$0.key.isEmpty && isSane($0.value, 0.000_001...100_000)
                }
                guard !valid.isEmpty else { return nil }
                // The dedicated column wins per unit; the map
                // fills in the rest.
                var merged = valid
                for (unit, grams) in unitWeights ?? [:] {
                    merged[unit] = grams
                }
                unitWeights = merged
                weightPerServingUnit = valid[servingUnit]
                    ?? valid.first(where: {
                        $0.key.lowercased() == servingUnit.lowercased()
                    })?.value
                if let perUnit = weightPerServingUnit,
                   let listed = servingWeightGrams,
                   abs(listed - perUnit) <= max(0.001, perUnit * 0.001) {
                    servingWeightGrams = servingAmount * perUnit
                }
            } else {
                return nil
            }
        }
        var item = SavedMealItem(
            name: name, calories: calories, protein: protein, carbs: carbs, fat: fat,
            servingAmount: servingAmount, servingUnit: servingUnit,
            fiber: optionalDouble(row, "fiber_g"), sugar: optionalDouble(row, "sugar_g"),
            sodium: optionalDouble(row, "sodium_mg"),
            brand: optionalString(row, "brand"), foodKey: optionalString(row, "food_key"),
            servingWeightGrams: servingWeightGrams,
            weightPerServingUnit: weightPerServingUnit,
            unitWeightsGrams: unitWeights,
            cholesterol: optionalDouble(row, "cholesterol_mg"),
            vitaminC: optionalDouble(row, "vitamin_c_mg"),
            vitaminD: optionalDouble(row, "vitamin_d_mcg"),
            vitaminB12: optionalDouble(row, "vitamin_b12_mcg"),
            calcium: optionalDouble(row, "calcium_mg"),
            iron: optionalDouble(row, "iron_mg"),
            magnesium: optionalDouble(row, "magnesium_mg"),
            potassium: optionalDouble(row, "potassium_mg"),
            zinc: optionalDouble(row, "zinc_mg"))
        // Patch 350: a zinc cell equal to the ingredient's
        // gram weight is the Dec 20 shifted-column file,
        // not a nutrient — store it as not listed so the
        // bad value never lands (or re-lands on re-import).
        item.zinc = item.listedZinc
        return item
    }

    static func importSavedMeals(_ rows: [[String: String]], existing: [SavedMeal]) -> ImportOutcome<SavedMeal> {
        var outcome = ImportOutcome<SavedMeal>()
        var groups: [PendingMealGroup] = []
        // Patch 206 (W6-12): two saved meals both called
        // "Lunch" but created at different times are two
        // meals; grouping by name alone kept only the last.
        var groupIndexes: [String: Int] = [:]
        for row in rows {
            guard let name = nonEmptyString(row, "meal_name"),
                  let createdAt = parseDate(row["created_at"]) else {
                outcome.counts.skipped += 1
                continue
            }
            let groupKey = "\(name)\u{1F}\(createdAt.timeIntervalSince1970)"
            let groupIndex: Int
            if let found = groupIndexes[groupKey] {
                groupIndex = found
            } else {
                groupIndex = groups.count
                groupIndexes[groupKey] = groupIndex
                groups.append(PendingMealGroup(name: name, createdAt: createdAt, items: [],
                                               instructions: [], instructionsSet: false))
            }
            if !groups[groupIndex].instructionsSet {
                groups[groupIndex].instructions = splitInstructions(row["instructions"])
                groups[groupIndex].instructionsSet = true
            }
            guard let itemName = nonEmptyString(row, "item_name") else {
                // Placeholder row for a meal with no items.
                continue
            }
            guard let item = snapshotItem(row, name: itemName) else {
                outcome.counts.skipped += 1
                continue
            }
            groups[groupIndex].items.append(item)
        }
        // Patch 351: missing micros are retrieved from the
        // bundled database at import, so they persist and
        // round-trip on export instead of staying blank.
        for index in groups.indices {
            groups[index].items =
                groups[index].items.fillingMissingNutrientsFromDatabase()
        }
        for group in groups {
            if let match = existing.first(where: {
                $0.name == group.name
                    && keyDate($0.createdAt) == keyDate(group.createdAt)
            }) {
                // Patch 295: partial group merges — stored
                // items the file never mentions are kept.
                let items = mergedSnapshotItems(file: group.items,
                                                stored: match.snapshotEntries)
                let createdAt = group.createdAt
                outcome.toUpdate.append((existing: match, apply: { meal in
                    meal.snapshotEntries = items
                    meal.createdAt = createdAt
                }))
                outcome.counts.updated += 1
            } else {
                let meal = SavedMeal(name: group.name, snapshotEntries: group.items, createdAt: group.createdAt)
                outcome.toInsert.append(meal)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    /// Patch 295: program-exercise merge, same rule as
    /// `mergedSnapshotItems`, keyed by exercise id.
    private static func mergedProgramExercises(
        file: [ProgramExercise], stored: [ProgramExercise]
    ) -> [ProgramExercise] {
        var fileById: [String: [ProgramExercise]] = [:]
        for exercise in file { fileById[exercise.exerciseId, default: []].append(exercise) }
        var usedById: [String: Int] = [:]
        var merged = stored.map { storedExercise in
            let occurrence = usedById[storedExercise.exerciseId, default: 0]
            usedById[storedExercise.exerciseId] = occurrence + 1
            guard let candidates = fileById[storedExercise.exerciseId],
                  occurrence < candidates.count else { return storedExercise }
            return candidates[occurrence]
        }
        var appendedById: [String: Int] = [:]
        for exercise in file {
            let occurrence = appendedById[exercise.exerciseId, default: 0]
            appendedById[exercise.exerciseId] = occurrence + 1
            if occurrence >= stored.filter({ $0.exerciseId == exercise.exerciseId }).count {
                merged.append(exercise)
            }
        }
        return merged
    }

    // MARK: Training programs (upsert by name + created_at; days/routines merged, Patch 295)

    private struct PendingProgramDay {
        let weekday: Int
        var workoutName: String
        var isRest: Bool
        var exercises: [ProgramExercise]
    }

    private struct PendingRoutine {
        let name: String
        var exercises: [ProgramExercise]
    }

    private struct PendingProgram {
        let name: String
        var isCustom: Bool
        var isActive: Bool
        let createdAt: Date
        var days: [PendingProgramDay]
        var routines: [PendingRoutine]
    }

    static func importTrainingPrograms(_ rows: [[String: String]], existing: [TrainingProgram]) -> ImportOutcome<TrainingProgram> {
        var outcome = ImportOutcome<TrainingProgram>()
        var programs: [PendingProgram] = []
        // Patch 206 (W6-12): same-named programs created at
        // different times are different programs.
        var programIndexes: [String: Int] = [:]
        for row in rows {
            guard let name = nonEmptyString(row, "program_name"),
                  let createdAt = parseDate(row["created_at"]),
                  let isCustom = requiredBool(row, "is_custom"),
                  let isActive = requiredBool(row, "is_active") else {
                outcome.counts.skipped += 1
                continue
            }
            let programKey = "\(name)\u{1F}\(createdAt.timeIntervalSince1970)"
            let programIndex: Int
            if let found = programIndexes[programKey] {
                programIndex = found
            } else {
                programIndex = programs.count
                programIndexes[programKey] = programIndex
                programs.append(PendingProgram(name: name, isCustom: isCustom, isActive: isActive,
                                               createdAt: createdAt, days: [], routines: []))
            }
            guard let exerciseId = nonEmptyString(row, "exercise_id") else {
                // Placeholder row for an exercise-less day,
                // routine, or program: the day/routine shell is
                // still recorded below when a weekday or routine
                // name is present.
                if let routineName = nonEmptyString(row, "accessory_routine_name") {
                    if !programs[programIndex].routines.contains(where: { $0.name == routineName }) {
                        programs[programIndex].routines.append(PendingRoutine(name: routineName, exercises: []))
                    }
                } else if let weekday = parseInt(row["day_weekday"]), (1...7).contains(weekday) {
                    if !programs[programIndex].days.contains(where: { $0.weekday == weekday }) {
                        programs[programIndex].days.append(PendingProgramDay(
                            weekday: weekday, workoutName: row["day_workout_name"] ?? "",
                            isRest: requiredBool(row, "is_rest") ?? false, exercises: []))
                    }
                }
                continue
            }
            guard let sets = parseInt(row["exercise_sets"]),
                  let repLower = parseInt(row["rep_range_lower"]),
                  let repUpper = parseInt(row["rep_range_upper"]),
                  // Patch 206 (W6-14): sane program values; a
                  // weekday outside Calendar's 1...7 (when the
                  // row carries one) skips the row below via
                  // the same check at placement time.
                  (0...100).contains(sets),
                  (0...1_000).contains(repLower),
                  (0...1_000).contains(repUpper),
                  repLower <= repUpper else {
                outcome.counts.skipped += 1
                continue
            }
            // Patch 265 (P1-14): superset/day-only flags
            // round-trip; an absent column or unparseable
            // value reads as off (the workout flag rule).
            let exercise = ProgramExercise(
                exerciseId: exerciseId, sets: sets,
                repRangeLower: repLower, repRangeUpper: repUpper,
                note: optionalString(row, "exercise_note"),
                isSupersetWithNext: parseBool(row["is_superset_with_next"]) ?? false,
                isDayOnly: parseBool(row["is_day_only"]) ?? false)
            if let routineName = nonEmptyString(row, "accessory_routine_name") {
                if let found = programs[programIndex].routines.firstIndex(where: { $0.name == routineName }) {
                    programs[programIndex].routines[found].exercises.append(exercise)
                } else {
                    programs[programIndex].routines.append(PendingRoutine(name: routineName, exercises: [exercise]))
                }
            } else if let weekday = parseInt(row["day_weekday"]), (1...7).contains(weekday) {
                if let found = programs[programIndex].days.firstIndex(where: { $0.weekday == weekday }) {
                    programs[programIndex].days[found].exercises.append(exercise)
                } else {
                    programs[programIndex].days.append(PendingProgramDay(
                        weekday: weekday, workoutName: row["day_workout_name"] ?? "",
                        isRest: requiredBool(row, "is_rest") ?? false, exercises: [exercise]))
                }
            } else {
                // An exercise row with neither a weekday nor a
                // routine name has nowhere to live: skip it.
                outcome.counts.skipped += 1
            }
        }
        for pending in programs {
            let fileDays = pending.days.map {
                ProgramDay(weekday: $0.weekday, workoutName: $0.workoutName, isRest: $0.isRest, exercises: $0.exercises)
            }
            let fileRoutines = pending.routines.map {
                AccessoryRoutine(name: $0.name, exercises: $0.exercises)
            }
            // Patch 295: partial group merges into a matched
            // program — stored days/routines (and exercises
            // within them) the file never mentions are kept.
            // A fresh insert takes the file as-is.
            let match = existing.first(where: {
                $0.name == pending.name
                    && keyDate($0.createdAt) == keyDate(pending.createdAt)
            })
            let days: [ProgramDay]
            let routines: [AccessoryRoutine]
            if let match {
                days = match.days.map { storedDay in
                    guard let fileDay = fileDays.first(where: {
                        $0.weekday == storedDay.weekday
                    }) else { return storedDay }
                    var merged = fileDay
                    merged.exercises = mergedProgramExercises(
                        file: fileDay.exercises, stored: storedDay.exercises)
                    return merged
                } + fileDays.filter { fileDay in
                    !match.days.contains { $0.weekday == fileDay.weekday }
                }
                routines = match.accessoryRoutines.map { storedRoutine in
                    guard let fileRoutine = fileRoutines.first(where: {
                        $0.name == storedRoutine.name
                    }) else { return storedRoutine }
                    var merged = fileRoutine
                    merged.exercises = mergedProgramExercises(
                        file: fileRoutine.exercises, stored: storedRoutine.exercises)
                    return merged
                } + fileRoutines.filter { fileRoutine in
                    !match.accessoryRoutines.contains { $0.name == fileRoutine.name }
                }
            } else {
                days = fileDays
                routines = fileRoutines
            }
            let isCustom = pending.isCustom
            let isActive = pending.isActive
            let createdAt = pending.createdAt
            let apply: (TrainingProgram) -> Void = { program in
                program.isCustom = isCustom
                program.isActive = isActive
                program.createdAt = createdAt
                program.days = days
                program.accessoryRoutines = routines
            }
            var target: TrainingProgram?
            if let match {
                outcome.toUpdate.append((existing: match, apply: apply))
                outcome.counts.updated += 1
                target = match
            } else {
                let program = TrainingProgram(name: pending.name, isCustom: isCustom, isActive: isActive,
                                              createdAt: createdAt, days: days, accessoryRoutines: routines)
                outcome.toInsert.append(program)
                outcome.counts.inserted += 1
                target = program
            }
            // An imported active program deactivates the others
            // (FLAGGED default). Deactivations are side effects,
            // not counted in inserted/updated/skipped.
            if isActive, let target {
                for other in outcome.toInsert where other !== target && other.isActive {
                    other.isActive = false
                }
                for other in existing where other !== target && other.isActive {
                    outcome.toUpdate.append((existing: other, apply: { $0.isActive = false }))
                }
            }
        }
        return outcome
    }

    // MARK: Favorite foods (insert missing keys)

    static func importFavoriteFoods(_ rows: [[String: String]], existing: [FavoriteFood]) -> ImportOutcome<FavoriteFood> {
        var outcome = ImportOutcome<FavoriteFood>()
        var seenKeys: Set<String> = Set(existing.map(\.foodKey))
        for row in rows {
            guard let key = nonEmptyString(row, "food_key") else {
                outcome.counts.skipped += 1
                continue
            }
            guard !seenKeys.contains(key) else {
                outcome.counts.skipped += 1
                continue
            }
            seenKeys.insert(key)
            outcome.toInsert.append(FavoriteFood(foodKey: key))
            outcome.counts.inserted += 1
        }
        return outcome
    }

    // MARK: Custom drinks (upsert by name + brand)

    static func importCustomDrinks(_ rows: [[String: String]], existing: [CustomDrink]) -> ImportOutcome<CustomDrink> {
        var outcome = ImportOutcome<CustomDrink>()
        // Patch 206 (W6-12): brand joins the key — two drinks
        // with the same name and different brands are two
        // drinks.
        var insertedByKey: [String: CustomDrink] = [:]
        for row in rows {
            guard let name = nonEmptyString(row, "name"),
                  let amount = optionalDouble(row, "default_amount_oz"),
                  // Patch 206 (W6-14): positive, plausible ounces.
                  isSane(amount, 0.000_001...10_000) else {
                outcome.counts.skipped += 1
                continue
            }
            let brand = optionalString(row, "brand")
            let key = "\(name)\u{1F}\(brand ?? "")"
            if let inserted = insertedByKey[key] {
                inserted.defaultAmountOz = amount
                inserted.brand = brand
                outcome.counts.updated += 1
            } else if let match = existing.first(where: {
                $0.name == name && ($0.brand ?? "") == (brand ?? "")
            }) {
                outcome.toUpdate.append((existing: match, apply: { drink in
                    drink.defaultAmountOz = amount
                    drink.brand = brand
                }))
                outcome.counts.updated += 1
            } else {
                let drink = CustomDrink(name: name, defaultAmountOz: amount, brand: brand)
                insertedByKey[key] = drink
                outcome.toInsert.append(drink)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Recipes (upsert by name + servings + weight + instructions; replaced)

    private struct PendingRecipeGroup {
        let name: String
        var servings: Int
        var totalWeightGrams: Double?
        var items: [SavedMealItem]
        var instructions: [String]
        var instructionsSet: Bool
    }

    static func importRecipes(_ rows: [[String: String]], existing: [Recipe]) -> ImportOutcome<Recipe> {
        var outcome = ImportOutcome<Recipe>()
        var groups: [PendingRecipeGroup] = []
        // Patch 346: exports carry `recipe_index` (occurrence
        // among same-named recipes), so grouping is name +
        // index and same-named recipes never merge. Legacy /
        // hand-authored files without the column group by
        // name + servings + total weight + instructions —
        // everything the old export repeated on every row.
        var groupIndexes: [String: Int] = [:]
        for row in rows {
            guard let name = nonEmptyString(row, "recipe_name"),
                  let servings = parseInt(row["servings"]),
                  // Patch 206 (W6-14): sane servings/weight.
                  (1...1_000).contains(servings),
                  optionalCellsSane(row, [("total_weight_grams", 0.000_001...1_000_000)]) else {
                outcome.counts.skipped += 1
                continue
            }
            let recipeIndex = (row["recipe_index"] ?? "")
                .trimmingCharacters(in: .whitespaces)
            let groupKey = recipeIndex.isEmpty
                ? [name, String(servings), row["total_weight_grams"] ?? "",
                   row["instructions"] ?? ""].joined(separator: "\u{1F}")
                : [name, "index", recipeIndex].joined(separator: "\u{1F}")
            let groupIndex: Int
            if let found = groupIndexes[groupKey] {
                groupIndex = found
            } else {
                groupIndex = groups.count
                groupIndexes[groupKey] = groupIndex
                groups.append(PendingRecipeGroup(name: name, servings: servings,
                                                 totalWeightGrams: optionalDouble(row, "total_weight_grams"),
                                                 items: [], instructions: [], instructionsSet: false))
            }
            // Patch 346: first NON-EMPTY instructions / total
            // weight across the group wins — a hand-authored
            // file may carry them on any one row, not only
            // the first.
            if groups[groupIndex].totalWeightGrams == nil {
                groups[groupIndex].totalWeightGrams =
                    optionalDouble(row, "total_weight_grams")
            }
            if !groups[groupIndex].instructionsSet {
                let steps = splitInstructions(row["instructions"])
                if !steps.isEmpty {
                    groups[groupIndex].instructions = steps
                    groups[groupIndex].instructionsSet = true
                }
            }
            guard let itemName = nonEmptyString(row, "ingredient_name") else {
                // Placeholder row for a recipe with no ingredients.
                continue
            }
            guard let item = snapshotItem(row, name: itemName) else {
                outcome.counts.skipped += 1
                continue
            }
            groups[groupIndex].items.append(item)
        }
        // Patch 351: missing micros are retrieved from the
        // bundled database at import (the Dec 20 recipes file
        // carries them blank), so they persist and round-trip
        // on export instead of staying blank.
        for index in groups.indices {
            groups[index].items =
                groups[index].items.fillingMissingNutrientsFromDatabase()
        }
        // Patch 346: each stored recipe is matched at most
        // once per import, so two same-named groups update
        // two stored recipes instead of both landing on the
        // first. Among exact-metadata candidates, prefer the
        // one whose ingredient names match the file group.
        var matchedIDs: Set<ObjectIdentifier> = []
        for group in groups {
            let metaCandidates = existing.filter {
                !matchedIDs.contains(ObjectIdentifier($0))
                    && $0.name == group.name && $0.servings == group.servings
                    && $0.totalWeightGrams == group.totalWeightGrams
                    && $0.instructionSteps == group.instructions
            }
            let fileNames = group.items.map(\.name).sorted()
            var match = metaCandidates.first(where: {
                $0.ingredientItems.map(\.name).sorted() == fileNames
            }) ?? metaCandidates.first
            if match == nil {
                // Patch 346: an edited servings / weight /
                // instructions cell in a hand-authored file
                // updates the one stored recipe of that name
                // instead of inserting a same-named duplicate.
                // Only when the name is unambiguous on both
                // sides.
                let sameName = existing.filter {
                    !matchedIDs.contains(ObjectIdentifier($0)) && $0.name == group.name
                }
                if sameName.count == 1,
                   groups.filter({ $0.name == group.name }).count == 1 {
                    match = sameName.first
                }
            }
            if let match {
                matchedIDs.insert(ObjectIdentifier(match))
                let servings = group.servings
                let totalWeight = group.totalWeightGrams
                // Patch 295: partial group merges.
                let items = mergedSnapshotItems(file: group.items,
                                                stored: match.ingredientItems)
                let instructions = group.instructions
                outcome.toUpdate.append((existing: match, apply: { recipe in
                    recipe.servings = servings
                    recipe.totalWeightGrams = totalWeight
                    recipe.ingredientItems = items
                    recipe.instructionSteps = instructions
                }))
                outcome.counts.updated += 1
            } else {
                let recipe = Recipe(name: group.name, servings: group.servings,
                                    totalWeightGrams: group.totalWeightGrams,
                                    ingredientItems: group.items, instructionSteps: group.instructions)
                outcome.toInsert.append(recipe)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: DEXA results (same-day upsert; all fields replaced)

    /// Assigns every DEXA field from one row: date, weight, and
    /// all 52 optional markers in export-header order. Empty or
    /// unparseable optional cells become nil, never zero.
    private static func applyDEXAValues(_ result: DEXAResult, date: Date, weightLbs: Double, row: [String: String]) {
        result.date = date
        result.weightLbs = weightLbs
        result.bodyFatPct = optionalDouble(row, "body_fat_pct")
        result.fatMassLbs = optionalDouble(row, "fat_mass_lbs")
        result.leanMassLbs = optionalDouble(row, "lean_mass_lbs")
        result.visceralFatLbs = optionalDouble(row, "visceral_fat_lbs")
        result.armsFatPct = optionalDouble(row, "arms_fat_pct")
        result.armsFatLbs = optionalDouble(row, "arms_fat_lbs")
        result.armsFatLeftLbs = optionalDouble(row, "arms_fat_left_lbs")
        result.armsFatRightLbs = optionalDouble(row, "arms_fat_right_lbs")
        result.armsLeanPct = optionalDouble(row, "arms_lean_pct")
        result.armsLeanLbs = optionalDouble(row, "arms_lean_lbs")
        result.armsLeanLeftLbs = optionalDouble(row, "arms_lean_left_lbs")
        result.armsLeanRightLbs = optionalDouble(row, "arms_lean_right_lbs")
        result.trunkFatPct = optionalDouble(row, "trunk_fat_pct")
        result.trunkFatLbs = optionalDouble(row, "trunk_fat_lbs")
        result.trunkFatLeftLbs = optionalDouble(row, "trunk_fat_left_lbs")
        result.trunkFatRightLbs = optionalDouble(row, "trunk_fat_right_lbs")
        result.trunkLeanPct = optionalDouble(row, "trunk_lean_pct")
        result.trunkLeanLbs = optionalDouble(row, "trunk_lean_lbs")
        result.trunkLeanLeftLbs = optionalDouble(row, "trunk_lean_left_lbs")
        result.trunkLeanRightLbs = optionalDouble(row, "trunk_lean_right_lbs")
        result.legsFatPct = optionalDouble(row, "legs_fat_pct")
        result.legsFatLbs = optionalDouble(row, "legs_fat_lbs")
        result.legsFatLeftLbs = optionalDouble(row, "legs_fat_left_lbs")
        result.legsFatRightLbs = optionalDouble(row, "legs_fat_right_lbs")
        result.legsLeanPct = optionalDouble(row, "legs_lean_pct")
        result.legsLeanLbs = optionalDouble(row, "legs_lean_lbs")
        result.legsLeanLeftLbs = optionalDouble(row, "legs_lean_left_lbs")
        result.legsLeanRightLbs = optionalDouble(row, "legs_lean_right_lbs")
        result.almi = optionalDouble(row, "almi")
        result.ffmi = optionalDouble(row, "ffmi")
        result.agRatio = optionalDouble(row, "ag_ratio")
        result.androidFatPct = optionalDouble(row, "android_fat_pct")
        result.gynoidFatPct = optionalDouble(row, "gynoid_fat_pct")
        result.boneMineralLbs = optionalDouble(row, "bone_mineral_lbs")
        result.tScore = optionalDouble(row, "t_score")
        result.zScore = optionalDouble(row, "z_score")
        result.totalBMD = optionalDouble(row, "total_bmd")
        result.totalBMDPercentile = optionalDouble(row, "total_bmd_percentile")
        result.trunkBMD = optionalDouble(row, "trunk_bmd")
        result.trunkBMDPercentile = optionalDouble(row, "trunk_bmd_percentile")
        result.headBMD = optionalDouble(row, "head_bmd")
        result.headBMDPercentile = optionalDouble(row, "head_bmd_percentile")
        result.armsBMD = optionalDouble(row, "arms_bmd")
        result.armsBMDPercentile = optionalDouble(row, "arms_bmd_percentile")
        result.legsBMD = optionalDouble(row, "legs_bmd")
        result.legsBMDPercentile = optionalDouble(row, "legs_bmd_percentile")
        result.ribsBMD = optionalDouble(row, "ribs_bmd")
        result.ribsBMDPercentile = optionalDouble(row, "ribs_bmd_percentile")
        result.spineBMD = optionalDouble(row, "spine_bmd")
        result.spineBMDPercentile = optionalDouble(row, "spine_bmd_percentile")
        result.pelvisBMD = optionalDouble(row, "pelvis_bmd")
        result.pelvisBMDPercentile = optionalDouble(row, "pelvis_bmd_percentile")
        // Patch 327: the prep note round-trips as text. Only a
        // present column writes — an older export without the
        // notes column leaves a stored note untouched, and a
        // present-but-empty cell clears it.
        if let rawNotes = row["notes"] {
            let trimmed = rawNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            result.notes = trimmed.isEmpty ? nil : trimmed
        }
    }

    static func importDEXAResults(_ rows: [[String: String]], existing: [DEXAResult]) -> ImportOutcome<DEXAResult> {
        var outcome = ImportOutcome<DEXAResult>()
        var insertedByDay: [Date: DEXAResult] = [:]
        for row in rows {
            // Patch 295: a present-but-invalid optional cell
            // skips the whole row. Before, it parsed to nil
            // and the replace-all apply erased the stored
            // marker. Empty still means not entered.
            let hasInvalidCell = row.contains { key, value in
                key != "date" && key != "weight_lbs" && key != "notes"
                    && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && parseDouble(value) == nil
            }
            guard !hasInvalidCell,
                  let date = parseDate(row["date"]),
                  let weight = parseDouble(row["weight_lbs"]),
                  // Patch 206 (W6-14): same body-weight range
                  // as weigh-ins. Optional markers keep their
                  // replace-all semantics (empty = nil).
                  isSane(weight, 20...1_500) else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            if let inserted = insertedByDay[day] {
                applyDEXAValues(inserted, date: date, weightLbs: weight, row: row)
                outcome.counts.updated += 1
            } else if let match = existing.first(where: { startOfDay($0.date) == day }) {
                outcome.toUpdate.append((existing: match, apply: { result in
                    applyDEXAValues(result, date: date, weightLbs: weight, row: row)
                }))
                outcome.counts.updated += 1
            } else {
                // Constructed only via DEXAResult(date:weightLbs:)
                // plus property assignment, per the Patch 100
                // DEXA spec.
                let result = DEXAResult(date: date, weightLbs: weight)
                applyDEXAValues(result, date: date, weightLbs: weight, row: row)
                insertedByDay[day] = result
                outcome.toInsert.append(result)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Steps (same-day upsert)

    /// Steps: one entry per day, matching the step editor's
    /// upsert (Patch 101). A row whose date will not parse,
    /// whose step count is missing, or whose count falls
    /// outside the editor's 0–200,000 range is skipped.
    /// The stored date is always the day's start, matching
    /// the StepEntry invariant (the init normalises; the
    /// update paths below assign the start-of-day value
    /// directly, never the raw parsed date).
    static func importSteps(_ rows: [[String: String]], existing: [StepEntry]) -> ImportOutcome<StepEntry> {
        var outcome = ImportOutcome<StepEntry>()
        var insertedByDay: [Date: StepEntry] = [:]
        for row in rows {
            guard let date = parseDate(row["date"]),
                  let steps = parseInt(row["steps"]),
                  (0...200000).contains(steps) else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            if let inserted = insertedByDay[day] {
                inserted.date = day
                inserted.steps = steps
                outcome.counts.updated += 1
            } else if let match = existing.first(where: { startOfDay($0.date) == day }) {
                outcome.toUpdate.append((existing: match, apply: { existing in
                    existing.date = day
                    existing.steps = steps
                }))
                outcome.counts.updated += 1
            } else {
                let entry = StepEntry(date: date, steps: steps)
                insertedByDay[day] = entry
                outcome.toInsert.append(entry)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    // MARK: Day-plan additions/names (Patch 265, P1-14)

    /// Additions upsert by `row_id` when it parses (the
    /// stable identity the export writes), else by
    /// date+order_index+exercise_id. A matched addition is
    /// replaced with the file's values; nothing is deleted,
    /// so an addition missing from the file stays. Dates
    /// normalise to the day's start, matching the stores'
    /// keying. Counts are entities, like every section.
    static func importDayPlanAdditions(
        _ rows: [[String: String]], existing: [DayPlanAddition]
    ) -> ImportOutcome<DayPlanAddition> {
        var outcome = ImportOutcome<DayPlanAddition>()
        var inserted: [DayPlanAddition] = []
        for row in rows where rawText(row, "kind") == "addition" {
            guard let date = parseDate(row["date"]),
                  let exerciseId = nonEmptyString(row, "exercise_id"),
                  let sets = parseInt(row["sets"]),
                  let repLower = parseInt(row["rep_range_lower"]),
                  let repUpper = parseInt(row["rep_range_upper"]),
                  let orderIndex = parseInt(row["order_index"]),
                  // Patch 206 (W6-14) ranges, program shape.
                  (0...100).contains(sets),
                  (0...1_000).contains(repLower),
                  (0...1_000).contains(repUpper),
                  repLower <= repUpper,
                  (0...10_000).contains(orderIndex) else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            // Patch 269: optional append-only column; an
            // absent/empty/out-of-range value reads as nil
            // (append after the template), never a skip.
            let planIndex = parseInt(row["plan_index"]).flatMap {
                (0...10_000).contains($0) ? $0 : nil
            }
            let rowId = UUID(uuidString: rawText(row, "row_id"))
            let note = optionalString(row, "note")
            let isSuperset = parseBool(row["is_superset_with_next"]) ?? false
            func matches(_ record: DayPlanAddition) -> Bool {
                if let rowId { return record.rowId == rowId }
                return startOfDay(record.date) == day
                    && record.orderIndex == orderIndex
                    && record.exerciseId == exerciseId
            }
            if let pending = inserted.first(where: matches) {
                pending.date = day
                pending.exerciseId = exerciseId
                pending.sets = sets
                pending.repRangeLower = repLower
                pending.repRangeUpper = repUpper
                pending.note = note
                pending.isSupersetWithNext = isSuperset
                pending.orderIndex = orderIndex
                pending.planIndex = planIndex
                outcome.counts.updated += 1
            } else if let match = existing.first(where: matches) {
                outcome.toUpdate.append((existing: match, apply: { record in
                    record.date = day
                    record.exerciseId = exerciseId
                    record.sets = sets
                    record.repRangeLower = repLower
                    record.repRangeUpper = repUpper
                    record.note = note
                    record.isSupersetWithNext = isSuperset
                    record.orderIndex = orderIndex
                    record.planIndex = planIndex
                }))
                outcome.counts.updated += 1
            } else {
                let record = DayPlanAddition(
                    date: day, rowId: rowId ?? UUID(), exerciseId: exerciseId,
                    sets: sets, repRangeLower: repLower, repRangeUpper: repUpper,
                    note: note, isSupersetWithNext: isSuperset,
                    orderIndex: orderIndex, planIndex: planIndex)
                inserted.append(record)
                outcome.toInsert.append(record)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    /// Names upsert by day: a matched day's name is
    /// replaced, a new day inserts. An empty name is
    /// skipped, never stored as a blank day name — except
    /// a Patch 529 replaces-template rest override, whose
    /// empty name IS the assignment.
    static func importDayPlanNames(
        _ rows: [[String: String]], existing: [DayPlanName]
    ) -> ImportOutcome<DayPlanName> {
        var outcome = ImportOutcome<DayPlanName>()
        var inserted: [DayPlanName] = []
        for row in rows where rawText(row, "kind") == "name" {
            // Patch 529: append-only override flags; absent
            // or empty reads as nil (legacy day-only name).
            let isRestOverride = parseBool(row["is_rest_override"])
            let replacesTemplate = parseBool(row["replaces_template"])
            guard let date = parseDate(row["date"]) else {
                outcome.counts.skipped += 1
                continue
            }
            let name = nonEmptyString(row, "name")
            guard name != nil || replacesTemplate == true else {
                outcome.counts.skipped += 1
                continue
            }
            let day = startOfDay(date)
            if let pending = inserted.first(where: { startOfDay($0.date) == day }) {
                pending.date = day
                pending.name = name ?? ""
                pending.isRestOverride = isRestOverride
                pending.replacesTemplate = replacesTemplate
                outcome.counts.updated += 1
            } else if let match = existing.first(where: { startOfDay($0.date) == day }) {
                outcome.toUpdate.append((existing: match, apply: { record in
                    record.date = day
                    record.name = name ?? ""
                    record.isRestOverride = isRestOverride
                    record.replacesTemplate = replacesTemplate
                }))
                outcome.counts.updated += 1
            } else {
                let record = DayPlanName(
                    date: day, name: name ?? "",
                    isRestOverride: isRestOverride,
                    replacesTemplate: replacesTemplate)
                inserted.append(record)
                outcome.toInsert.append(record)
                outcome.counts.inserted += 1
            }
        }
        return outcome
    }

    /// Rows of neither kind, counted by the caller so an
    /// unknown `kind` is reported skipped, never guessed.
    static func dayPlanUnknownKindCount(_ rows: [[String: String]]) -> Int {
        rows.filter {
            let kind = rawText($0, "kind")
            return kind != "addition" && kind != "name"
        }.count
    }

    // MARK: UserDefaults data (Patch 206, F183/W6-11)

    /// A prepared UserDefaults import: counts plus the merge
    /// to apply. Preparation reads the CURRENT defaults and
    /// computes the merged values without writing anything,
    /// so the caller can apply only after the SwiftData save
    /// succeeds — a failed import save then leaves defaults
    /// untouched too, keeping "Nothing was saved" true for
    /// this section as well (F215 shape). `apply` writes the
    /// four keys in the exact stored shapes the owning code
    /// reads (see `CSVExportService.userDefaultsCSV`).
    struct UserDefaultsImport {
        var counts = ImportCounts()
        private let applyMerged: () -> Void

        init(counts: ImportCounts, applyMerged: @escaping () -> Void) {
            self.counts = counts
            self.applyMerged = applyMerged
        }

        func apply() { applyMerged() }
    }

    /// Unit names that may never be custom units (mirrors
    /// `isReservedUnitName` in AddFoodView.swift): importing
    /// one would shadow a conversion branch, so such rows
    /// are skipped, never stored.
    private static func isReservedUnitName(_ name: String) -> Bool {
        ["g", "oz", "lb", "kg", "ml", "l", "fl oz", "cup", "cups", "tbsp", "tsp", "serving"]
            .contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Merges `user-defaults.csv` rows into the stored values:
    /// custom units merge per foodKey+unit (imported wins on a
    /// case-insensitive unit match, other stored units kept),
    /// last-used servings overwrite per foodKey, favorite
    /// drink names union in stored-then-imported order, cached
    /// live foods merge per foodKey (imported wins, cap
    /// re-applied newest-first; Patch 208), quarantined blob
    /// copies restore to quarantine only (Patch 265: an
    /// existing copy is never replaced, and a restored copy
    /// never overwrites live data).
    /// Nothing is ever deleted: a section absent from an old
    /// export simply never reaches this function, and rows
    /// missing from a newer export do not clear stored data.
    /// Counts: inserted = new keys/names, updated = existing
    /// keys overwritten with a different value, skipped =
    /// invalid rows and exact duplicates.
    static func prepareUserDefaultsImport(
        _ rows: [[String: String]],
        defaults: UserDefaults = .standard
    ) -> UserDefaultsImport {
        var counts = ImportCounts()

        // Patch 295: a stored blob that will not decode is
        // CORRUPT, not empty. Remember which stores are
        // corrupt (and their bytes) so apply never writes
        // an empty merge over them; when imported rows do
        // change such a store, the original bytes are
        // quarantined first (see apply below).
        var corruptBlobs: [String: Data] = [:]
        func noteCorrupt(_ key: String) {
            if let data = defaults.data(forKey: key), !data.isEmpty {
                corruptBlobs[key] = data
            }
        }
        var customUnits: [String: [String: Double]] = [:]
        if let data = defaults.data(forKey: CSVExportService.customFoodUnitsDefaultsKey) {
            if let decoded = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
                customUnits = decoded
            } else { noteCorrupt(CSVExportService.customFoodUnitsDefaultsKey) }
        }
        var lastUsed: [String: CSVExportService.LastUsedServingRecord] = [:]
        if let data = defaults.data(forKey: CSVExportService.lastUsedAmountsDefaultsKey) {
            if let decoded = try? JSONDecoder().decode(
                [String: CSVExportService.LastUsedServingRecord].self, from: data) {
                lastUsed = decoded
            } else { noteCorrupt(CSVExportService.lastUsedAmountsDefaultsKey) }
        }
        var favoriteDrinks: [String] = []
        if let raw = defaults.string(forKey: CSVExportService.favoriteDrinkNamesDefaultsKey) {
            if let data = raw.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([String].self, from: data) {
                favoriteDrinks = decoded.filter { !$0.isEmpty }
            } else { noteCorrupt(CSVExportService.favoriteDrinkNamesDefaultsKey) }
        }
        // Patch 295: custom exercises merge by id.
        var customExercises: [ExerciseEntry] = []
        if let data = defaults.data(forKey: CSVExportService.customExercisesDefaultsKey) {
            if let decoded = try? JSONDecoder().decode([ExerciseEntry].self, from: data) {
                customExercises = decoded.filter { $0.isCustomExercise && !$0.name.isEmpty }
            } else { noteCorrupt(CSVExportService.customExercisesDefaultsKey) }
        }
        var changedStores: Set<String> = []
        // Patch 208: the current live-food cache, decoded with
        // the owning reader's validity rule.
        var liveCache = LiveFoodCache.decode(
            defaults.data(forKey: CSVExportService.liveFoodCacheDefaultsKey))
        if let data = defaults.data(forKey: CSVExportService.liveFoodCacheDefaultsKey),
           !data.isEmpty,
           (try? JSONDecoder().decode([String: LiveFoodCache.Entry].self, from: data)) == nil {
            noteCorrupt(CSVExportService.liveFoodCacheDefaultsKey)
        }
        // Patch 265 (P0-2): quarantine copies to restore on
        // apply, keyed so a repeated row counts once.
        var quarantineRestores: [String: Data] = [:]
        // Patch 275: settings/AppStorage rows to restore.
        var appStorageRestores: [(key: String, value: Any)] = []

        for row in rows {
            let kind = rawText(row, "kind")
            let key = row["key"] ?? ""
            let unit = (row["unit"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch kind {
            case "custom_food_unit":
                guard !key.isEmpty, !unit.isEmpty, !isReservedUnitName(unit),
                      let grams = parseDouble(row["value"]),
                      isSane(grams, 0.000_001...100_000) else {
                    counts.skipped += 1
                    continue
                }
                var units = customUnits[key] ?? [:]
                let existingName = units.keys.first {
                    $0.lowercased() == unit.lowercased()
                }
                if let existingName {
                    if units[existingName] == grams && existingName == unit {
                        counts.skipped += 1
                        continue
                    }
                    units.removeValue(forKey: existingName)
                    units[unit] = grams
                    counts.updated += 1
                } else {
                    units[unit] = grams
                    counts.inserted += 1
                }
                customUnits[key] = units
                changedStores.insert(CSVExportService.customFoodUnitsDefaultsKey)
            case "last_used_serving":
                guard !key.isEmpty, !unit.isEmpty,
                      let amount = parseDouble(row["value"]),
                      isSane(amount, 0.000_001...100_000) else {
                    counts.skipped += 1
                    continue
                }
                if let existing = lastUsed[key] {
                    if existing.amount == amount && existing.unit == unit {
                        counts.skipped += 1
                        continue
                    }
                    counts.updated += 1
                } else {
                    counts.inserted += 1
                }
                lastUsed[key] = CSVExportService.LastUsedServingRecord(amount: amount, unit: unit)
                changedStores.insert(CSVExportService.lastUsedAmountsDefaultsKey)
            case "favorite_drink":
                guard !key.isEmpty else {
                    counts.skipped += 1
                    continue
                }
                if favoriteDrinks.contains(key) {
                    counts.skipped += 1
                } else {
                    favoriteDrinks.append(key)
                    counts.inserted += 1
                    changedStores.insert(CSVExportService.favoriteDrinkNamesDefaultsKey)
                }
            case "live_food":
                // Patch 208: value is the cached entry as JSON.
                // The row key must be the entry item's canonical
                // foodKey, and the item must pass the owning
                // reader's validity rule (OFF source + barcode)
                // — anything else is skipped, never stored.
                guard !key.isEmpty,
                      let json = row["value"],
                      let data = json.data(using: .utf8),
                      let entry = try? JSONDecoder().decode(LiveFoodCache.Entry.self, from: data),
                      entry.item.source == "Open Food Facts",
                      let barcode = entry.item.barcode, !barcode.isEmpty,
                      canonicalFoodKey(barcode) == key else {
                    counts.skipped += 1
                    continue
                }
                if let existing = liveCache[key] {
                    if existing.item == entry.item {
                        counts.skipped += 1
                        continue
                    }
                    counts.updated += 1
                } else {
                    counts.inserted += 1
                }
                liveCache[key] = entry
                changedStores.insert(CSVExportService.liveFoodCacheDefaultsKey)
            case "blob_quarantine":
                // Patch 265 (P0-2): value is the preserved
                // blob, base64; key must be a quarantine key.
                guard key.hasPrefix(BlobQuarantine.keyPrefix),
                      let raw = row["value"], !raw.isEmpty,
                      let data = Data(base64Encoded: raw), !data.isEmpty else {
                    counts.skipped += 1
                    continue
                }
                if quarantineRestores[key] != nil
                    || defaults.data(forKey: key) != nil {
                    // Already held (or queued): never replace
                    // an existing quarantine copy.
                    counts.skipped += 1
                    continue
                }
                quarantineRestores[key] = data
                counts.inserted += 1
            case "app_storage":
                // Patch 275: allowlisted keys only, typed value.
                guard CSVExportService.appStorageBackupKeys.contains(key),
                      let raw = row["value"] else {
                    counts.skipped += 1
                    continue
                }
                let restored: Any?
                switch unit {
                case "string": restored = raw
                case "bool": restored = raw == "true" ? true : (raw == "false" ? false : nil)
                case "number": restored = Double(raw)
                case "data": restored = Data(base64Encoded: raw)
                case "string-dict":
                    // Patch 514: PR decisions. Merge per key
                    // over the stored dictionary (imported
                    // wins per key, stored-only keys kept) —
                    // import deletes nothing, here included.
                    // A value that will not decode as
                    // [String: String] is skipped, never
                    // stored over the live decisions.
                    if let data = raw.data(using: .utf8),
                       let imported = try? JSONDecoder().decode([String: String].self, from: data) {
                        var merged = defaults.dictionary(forKey: key)?
                            .compactMapValues { $0 as? String } ?? [:]
                        for (decisionKey, outcome) in imported {
                            merged[decisionKey] = outcome
                        }
                        restored = merged
                    } else {
                        restored = nil
                    }
                case "string-array":
                    // Patch 514: consumed review blocks.
                    // Union in stored-then-imported order,
                    // like favorite drinks — a block consumed
                    // on either side stays consumed.
                    if let data = raw.data(using: .utf8),
                       let imported = try? JSONDecoder().decode([String].self, from: data) {
                        var merged = defaults.stringArray(forKey: key) ?? []
                        for blockKey in imported where !blockKey.isEmpty && !merged.contains(blockKey) {
                            merged.append(blockKey)
                        }
                        restored = merged
                    } else {
                        restored = nil
                    }
                default: restored = nil
                }
                guard let restored else {
                    counts.skipped += 1
                    continue
                }
                if defaults.object(forKey: key) != nil {
                    counts.updated += 1
                } else {
                    counts.inserted += 1
                }
                appStorageRestores.append((key: key, value: restored))
            case "custom_exercise":
                // Patch 295: value is the entry as JSON; the
                // row key must be its id and it must be a
                // well-formed custom entry.
                guard !key.isEmpty,
                      let json = row["value"],
                      let data = json.data(using: .utf8),
                      let entry = try? JSONDecoder().decode(ExerciseEntry.self, from: data),
                      entry.isCustomExercise, !entry.name.isEmpty,
                      entry.id == key else {
                    counts.skipped += 1
                    continue
                }
                if let found = customExercises.firstIndex(where: { $0.id == entry.id }) {
                    if customExercises[found] == entry {
                        counts.skipped += 1
                        continue
                    }
                    customExercises[found] = entry
                    counts.updated += 1
                } else {
                    customExercises.append(entry)
                    counts.inserted += 1
                }
                changedStores.insert(CSVExportService.customExercisesDefaultsKey)
            default:
                counts.skipped += 1
            }
        }

        let mergedCustomUnits = customUnits
        let mergedLastUsed = lastUsed
        let mergedFavoriteDrinks = favoriteDrinks
        let mergedLiveCache = LiveFoodCache.capped(liveCache)
        let mergedCustomExercises = customExercises
        let mergedQuarantineRestores = quarantineRestores
        let mergedAppStorageRestores = appStorageRestores
        let mergedCorruptBlobs = corruptBlobs
        let mergedChangedStores = changedStores
        return UserDefaultsImport(counts: counts) {
            // Patch 295: write a store only when imported
            // rows changed it or it decoded cleanly. A
            // corrupt store the file never touched stays
            // byte-identical; one the file does change is
            // quarantined first, and skipped entirely if
            // the quarantine copy cannot be verified.
            func mayWrite(_ key: String) -> Bool {
                guard let corrupt = mergedCorruptBlobs[key] else { return true }
                guard mergedChangedStores.contains(key) else { return false }
                return BlobQuarantine.preserve(corrupt, field: key)
            }
            if mayWrite(CSVExportService.customFoodUnitsDefaultsKey),
               let data = try? JSONEncoder().encode(mergedCustomUnits) {
                defaults.set(data, forKey: CSVExportService.customFoodUnitsDefaultsKey)
            }
            if mayWrite(CSVExportService.lastUsedAmountsDefaultsKey),
               let data = try? JSONEncoder().encode(mergedLastUsed) {
                defaults.set(data, forKey: CSVExportService.lastUsedAmountsDefaultsKey)
            }
            if mayWrite(CSVExportService.favoriteDrinkNamesDefaultsKey),
               let data = try? JSONEncoder().encode(mergedFavoriteDrinks),
               let text = String(data: data, encoding: .utf8) {
                defaults.set(text, forKey: CSVExportService.favoriteDrinkNamesDefaultsKey)
            }
            if mayWrite(CSVExportService.liveFoodCacheDefaultsKey),
               let data = try? JSONEncoder().encode(mergedLiveCache) {
                defaults.set(data, forKey: CSVExportService.liveFoodCacheDefaultsKey)
            }
            if mergedChangedStores.contains(CSVExportService.customExercisesDefaultsKey),
               mayWrite(CSVExportService.customExercisesDefaultsKey),
               let data = try? JSONEncoder().encode(mergedCustomExercises) {
                defaults.set(data, forKey: CSVExportService.customExercisesDefaultsKey)
                // Patch 331: refresh the library cache, or the
                // imported customs stay invisible and a later
                // create overwrites them with the stale list.
                ExerciseLibrary.reloadCustomEntries()
            }
            for (key, data) in mergedQuarantineRestores {
                BlobQuarantine.restore(key: key, data: data, defaults: defaults)
            }
            for restore in mergedAppStorageRestores {
                defaults.set(restore.value, forKey: restore.key)
            }
        }
    }
}
