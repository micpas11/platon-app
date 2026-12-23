import SwiftUI
import SwiftData

/// Patch 341: the philosopher answers from the app's own data,
/// on-device. "How much did I eat yesterday?" reads yesterday's
/// logged food and answers with the real totals; the same engine
/// covers weight, hydration, workouts, cardio, steps, streak,
/// DEXA, check-ins, program, targets, saved meals, and exercise
/// form. Still honest by design: no AI service, no network —
/// every number comes from records already on the phone, and a
/// question with no matching record says so instead of guessing.
/// The fixed guidance answers remain for general topics, and a
/// pain word still routes to the clinician line first.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack.
struct PhilosopherStubView: View {
    @Query private var profiles: [Profile]
    @Query(sort: \FoodEntry.date, order: .reverse) private var foodEntries: [FoodEntry]
    @Query(sort: \WeighIn.date, order: .reverse) private var weighIns: [WeighIn]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query(sort: \HydrationEntry.date, order: .reverse) private var hydrationEntries: [HydrationEntry]
    @Query(sort: \StepEntry.date, order: .reverse) private var stepEntries: [StepEntry]
    @Query(sort: \DEXAResult.date, order: .reverse) private var dexaResults: [DEXAResult]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]
    @Query(sort: \TrainingProgram.createdAt) private var programs: [TrainingProgram]
    @Query(sort: \SavedMeal.name) private var savedMeals: [SavedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Query private var customFoods: [CustomFood]
    @Query private var customDrinks: [CustomDrink]
    @Query private var cycleStates: [CycleState]
    @AppStorage(dailyCheckInHistoryStorageKey) private var dailyCheckInHistoryRaw = ""

    @State private var question = ""
    @State private var answer: String?

    /// Example questions that show the data answers. Tapping one
    /// asks it immediately.
    private static let baseTopicChips: [(label: String, question: String)] = [
        ("Yesterday", "How much did I eat yesterday?"),
        ("Today", "How much have I eaten today?"),
        ("Weight", "What is my weight trend?"),
        ("Workout", "What was my last workout?"),
        ("Water", "How much water did I drink today?"),
        ("DEXA", "What was my last DEXA?"),
        ("Streak", "What is my streak?"),
        ("Targets", "What are my targets?"),
    ]

    /// Patch 376: the Cycle chip exists only while cycle
    /// tracking is actually running (female + opted in) — the
    /// philosopher follows the same hidden-menu gate as
    /// Settings, so it never advertises the feature to a
    /// profile it is hidden from.
    private var topicChips: [(label: String, question: String)] {
        var chips = Self.baseTopicChips
        if let profile = profiles.first,
           cycleTrackingActive(sex: profile.sex, enabled: profile.cycleTrackingEnabled) {
            chips.append(("Cycle", "What phase of my cycle am I in?"))
        }
        return chips
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Ask about anything in the app — food, weight, workouts, water, DEXA, streaks, targets. Answers are read from your logged data on this phone. There is no AI service and no network connection here.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PlatonLayout.gapRow) {
                        ForEach(topicChips, id: \.label) { chip in
                            Button { question = chip.question; answerQuestion() } label: {
                                PlatonChip(text: chip.label)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                PlatonTextInput(placeholder: "Ask a question", text: $question)

                Button("Ask") { answerQuestion() }
                    .platonPrimary()

                if let answer {
                    PlatonCard {
                        Text(answer)
                            .font(.system(size: PlatonType.body, weight: .medium))
                            .foregroundStyle(PlatonColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    PlatonEmptyState(
                        icon: "philosopher",
                        title: "No question yet",
                        message: "Try “How much did I eat yesterday?”"
                    )
                }
            }
            .padding(PlatonLayout.margin)
            .padding(.bottom, PlatonLayout.margin)
        }
        .platonSheetTopChrome(title: "Ask the philosopher")
    }

    private func answerQuestion() {
        var data = PhilosopherData()
        data.profiles = profiles
        data.food = foodEntries
        data.weighIns = weighIns
        data.sessions = sessions
        data.activities = activities
        data.hydration = hydrationEntries
        data.steps = stepEntries
        data.dexa = dexaResults
        data.checkIns = checkIns
        data.programs = programs
        data.savedMeals = savedMeals
        data.recipes = recipes
        data.customFoods = customFoods
        data.customDrinks = customDrinks
        data.cycleStates = cycleStates
        data.dailyCheckIns = dailyCheckInHistory(from: dailyCheckInHistoryRaw)
        data.exercises = ExerciseLibrary.loadAll()
        answer = PhilosopherEngine.answer(question: question, data: data, now: Date())
    }
}

/// Everything the philosopher may read. Plain arrays so the engine
/// is testable without a SwiftData container.
struct PhilosopherData {
    var profiles: [Profile] = []
    var food: [FoodEntry] = []
    var weighIns: [WeighIn] = []
    var sessions: [WorkoutSession] = []
    var activities: [ActivityLog] = []
    var hydration: [HydrationEntry] = []
    var steps: [StepEntry] = []
    var dexa: [DEXAResult] = []
    var checkIns: [CheckInRecord] = []
    var programs: [TrainingProgram] = []
    var savedMeals: [SavedMeal] = []
    var recipes: [Recipe] = []
    var customFoods: [CustomFood] = []
    var customDrinks: [CustomDrink] = []
    var cycleStates: [CycleState] = []
    var dailyCheckIns: [DailyCheckInEntry] = []
    var exercises: [ExerciseEntry] = []
}

/// Patch 341: on-device question answering over PhilosopherData.
/// Deterministic parsing only: a date scope (today, yesterday,
/// a weekday, last week, this week, last 7/30 days, this month)
/// plus a topic (food, a macro, weight, water, workout, cardio,
/// steps, streak, DEXA, check-in, program, targets, profile,
/// saved meals, an exercise name). Numbers are summed from the
/// records themselves, rounded once for display (Patch 263 rule).
/// Nothing is invented: no record in scope means the answer says
/// nothing is logged there.
enum PhilosopherEngine {
    // MARK: Entry

    static func answer(question: String, data: PhilosopherData, now: Date) -> String {
        let words = tokenize(question)
        guard !words.isEmpty else {
            return "Ask a question above, or tap an example — for instance “How much did I eat yesterday?”, “What is my weight trend?”, or “What was my last workout?”"
        }
        let ctx = Context(words: words, raw: question.lowercased(), data: data, now: now)

        // Pain first, exactly as before: a pain word gets the
        // clinician line even inside a data question.
        if ctx.has(["pain", "hurt", "hurts", "injury", "injured"]) {
            return "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle."
        }

        if let reply = dataAnswer(ctx) { return reply }
        if let reply = guidanceAnswer(ctx) { return reply }
        return "I could not match that to anything in the app. I can answer from your data — try “How much did I eat yesterday?”, “How much protein this week?”, “What is my weight trend?”, “What was my last workout?”, “How much water today?”, “What was my last DEXA?”, or “What are my targets?”"
    }

    static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    struct Context {
        let words: [String]
        let raw: String
        let data: PhilosopherData
        let now: Date
        let calendar = Calendar.current

        func has(_ candidates: [String]) -> Bool {
            candidates.contains { words.contains($0) }
        }
        func hasPrefix(_ stem: String) -> Bool {
            words.contains { $0.hasPrefix(stem) }
        }
        var profile: Profile? { data.profiles.first }
        var today: Date { calendar.startOfDay(for: now) }
    }

    // MARK: Date scope

    struct Scope {
        let start: Date
        let end: Date // exclusive
        let label: String
        let dayCount: Int
        func contains(_ date: Date) -> Bool { date >= start && date < end }
    }

    static func scope(_ ctx: Context) -> Scope {
        let cal = ctx.calendar
        let today = ctx.today
        func day(_ offset: Int, _ label: String) -> Scope {
            let start = cal.date(byAdding: .day, value: offset, to: today) ?? today
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
            return Scope(start: start, end: end, label: label, dayCount: 1)
        }
        func span(_ days: Int, endingYesterday: Bool, _ label: String) -> Scope {
            let endOffset = endingYesterday ? 0 : 1
            let end = cal.date(byAdding: .day, value: endOffset, to: today) ?? today
            let start = cal.date(byAdding: .day, value: -days, to: end) ?? end
            return Scope(start: start, end: end, label: label, dayCount: days)
        }

        if ctx.has(["yesterday"]) { return day(-1, "yesterday") }
        if ctx.has(["today", "tonight"]) { return day(0, "today") }
        if ctx.has(["tomorrow"]) { return day(1, "tomorrow") }

        // "last 7 days" / "past 30 days" / "last two weeks"
        if let days = trailingDays(ctx) {
            return span(days, endingYesterday: false, "the last \(days) days")
        }
        if ctx.has(["month"]) {
            if ctx.has(["last", "past"]) {
                let thisStart = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
                let start = cal.date(byAdding: .month, value: -1, to: thisStart) ?? thisStart
                let count = cal.dateComponents([.day], from: start, to: thisStart).day ?? 30
                return Scope(start: start, end: thisStart, label: "last month", dayCount: max(1, count))
            }
            let start = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
            let count = (cal.dateComponents([.day], from: start, to: today).day ?? 0) + 1
            let end = cal.date(byAdding: .day, value: 1, to: today) ?? today
            return Scope(start: start, end: end, label: "this month", dayCount: count)
        }
        if ctx.has(["week"]) {
            // Calendar week honoring the profile week start when set.
            var cal2 = cal
            if let profile = ctx.profile {
                cal2.firstWeekday = profile.weekStart == .sunday ? 1 : 2
            }
            let thisStart = cal2.dateInterval(of: .weekOfYear, for: today)?.start ?? today
            if ctx.has(["last", "past"]) {
                let start = cal.date(byAdding: .day, value: -7, to: thisStart) ?? thisStart
                return Scope(start: start, end: thisStart, label: "last week", dayCount: 7)
            }
            let end = cal.date(byAdding: .day, value: 1, to: today) ?? today
            let count = (cal.dateComponents([.day], from: thisStart, to: today).day ?? 0) + 1
            return Scope(start: thisStart, end: end, label: "this week", dayCount: count)
        }
        // A named weekday means its most recent occurrence
        // (today counts when it matches).
        let weekdays: [String: Int] = [
            "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
            "thursday": 5, "friday": 6, "saturday": 7,
        ]
        for word in ctx.words {
            if let target = weekdays[word] {
                let current = cal.component(.weekday, from: today)
                var back = (current - target + 7) % 7
                if back == 0, ctx.has(["last"]) { back = 7 }
                let label = back == 0 ? "today (\(word.capitalized))"
                    : back == 1 ? "yesterday (\(word.capitalized))"
                    : "on \(word.capitalized)"
                return day(-back, label)
            }
        }
        return day(0, "today")
    }

    private static func trailingDays(_ ctx: Context) -> Int? {
        let numberWords: [String: Int] = [
            "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
            "seven": 7, "fourteen": 14, "thirty": 30,
        ]
        for (index, word) in ctx.words.enumerated() {
            guard word == "last" || word == "past" else { continue }
            let rest = Array(ctx.words.dropFirst(index + 1).prefix(3))
            for (offset, token) in rest.enumerated() {
                let value = Int(token) ?? numberWords[token]
                guard let value, value > 0, value <= 366 else { continue }
                let unit = offset + 1 < rest.count ? rest[offset + 1] : ""
                if unit.hasPrefix("day") { return value }
                if unit.hasPrefix("week") { return value * 7 }
                if unit.hasPrefix("month") { return value * 30 }
            }
        }
        return nil
    }

    // MARK: Formatting

    static func whole(_ value: Double) -> String {
        String(cappedInt(value.rounded()))
    }
    static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
    /// Patch 377: shared formatter (was one per answer line).
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter
    }()

    static func dateLabel(_ date: Date) -> String {
        dateFormatter.string(from: date)
    }
    static func weightLabel(_ lbs: Double, _ ctx: Context) -> String {
        if ctx.profile?.unitsWeight == .kilograms {
            return "\(oneDecimal(lbs * 0.45359237)) kg"
        }
        return "\(oneDecimal(lbs)) lbs"
    }
    static func countLabel(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}

extension PhilosopherEngine {
    // MARK: Topic routing

    static func dataAnswer(_ ctx: Context) -> String? {
        // Order matters: specific topics before broad ones, so
        // "protein yesterday" is food, "water" is hydration even
        // with "drink", and a named exercise beats "workout".
        if ctx.has(["dexa", "scan", "bodyfat"]) || (ctx.has(["body"]) && ctx.has(["fat"])) {
            return dexaAnswer(ctx)
        }
        if ctx.has(["streak"]) { return streakAnswer(ctx) }
        if ctx.has(["target", "targets", "goal", "goals", "tdee", "maintenance"])
            || (ctx.has(["how", "many", "much"]) && ctx.has(["should"]) && ctx.has(["eat", "calories", "protein"])) {
            return targetsAnswer(ctx)
        }
        if ctx.has(["checkin"]) || (ctx.has(["check"]) && ctx.has(["in"]))
            || ctx.has(["soreness", "sore", "readiness", "sleep", "slept"]) {
            return checkInAnswer(ctx)
        }
        // Patch 376: menstrual cycle before mesocycle, so
        // "what phase of my cycle" never reads as training.
        // Bare "cycle" routes here only while tracking is
        // running; otherwise it stays a mesocycle word.
        if ctx.has(["period", "menstrual", "ovulation", "ovulating", "luteal", "follicular"])
            || (ctx.has(["cycle"])
                && cycleTrackingActive(sex: ctx.profile?.sex,
                                       enabled: ctx.profile?.cycleTrackingEnabled ?? false)) {
            return cycleAnswer(ctx)
        }
        if ctx.has(["mesocycle", "deload"]) || (ctx.has(["program"]) && !ctx.has(["saved"])) {
            return programAnswer(ctx)
        }
        if ctx.has(["saved"]) && ctx.has(["meal", "meals"]) { return savedMealsAnswer(ctx) }
        if ctx.has(["recipe", "recipes"]) { return recipesAnswer(ctx) }
        if ctx.has(["custom"]) && ctx.has(["food", "foods", "drink", "drinks"]) {
            return customAnswer(ctx)
        }
        if ctx.has(["water", "hydration", "hydrated", "oz", "ounce", "ounces"])
            || (ctx.has(["drink", "drank", "drunk"]) && !ctx.has(["eat", "ate", "food", "meal", "meals"])) {
            return hydrationAnswer(ctx)
        }
        if ctx.has(["step", "steps", "walked", "walking"]) { return stepsAnswer(ctx) }
        if ctx.has(["cardio", "bike", "cycling", "treadmill", "soccer", "ride", "rides", "peloton", "run", "running"]) {
            return cardioAnswer(ctx)
        }
        if let exercise = matchedExercise(ctx) {
            return exerciseAnswer(ctx, exercise: exercise)
        }
        if ctx.has(["workout", "workouts", "train", "trained", "training", "lift", "lifted", "lifting", "session", "sessions", "exercise", "exercises", "gym", "volume", "pr", "prs", "record", "records"]) {
            return workoutAnswer(ctx)
        }
        if ctx.has(["weigh", "weight", "lbs", "pounds", "kilos", "trend", "scale"])
            || (ctx.has(["how", "much"]) && ctx.has(["weigh"])) {
            return weightAnswer(ctx)
        }
        if ctx.has(["eat", "ate", "eaten", "eating", "food", "foods", "meal", "meals", "calorie", "calories", "cal", "protein", "carbs", "carb", "fat", "fiber", "sugar", "sodium", "macro", "macros", "breakfast", "lunch", "dinner", "snack", "snacks", "remaining", "left", "over"]) {
            return foodAnswer(ctx)
        }
        if ctx.has(["profile", "age", "height", "tall", "name"]) {
            return profileAnswer(ctx)
        }
        if ctx.has(["today", "yesterday", "summary", "overview", "doing", "progress"]) {
            return summaryAnswer(ctx)
        }
        return nil
    }

    // MARK: Food

    static func foodAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        var entries = ctx.data.food.filter { window.contains($0.date) }
        var mealFilter: Meal?
        if ctx.has(["breakfast"]) { mealFilter = .breakfast }
        if ctx.has(["lunch"]) { mealFilter = .lunch }
        if ctx.has(["dinner"]) { mealFilter = .dinner }
        if ctx.has(["snack", "snacks"]) { mealFilter = .snacks }
        if let mealFilter {
            entries = entries.filter { $0.meal == mealFilter }
        }
        let whereLabel = mealFilter.map { "\($0.label) \(window.label)" } ?? window.label
        guard !entries.isEmpty else {
            // Patch 374: "how much do I have left?" on an empty
            // day answers the remaining target, not a dead end.
            if mealFilter == nil, window.dayCount == 1, window.label == "today",
               ctx.has(["remaining", "left", "over", "protein", "carbs", "carb", "fat", "calorie", "calories"]),
               let remaining = remainingLine(ctx, calories: 0, protein: 0, carbs: 0, fat: 0) {
                return "Nothing is logged yet today. \(remaining)"
            }
            return "Nothing is logged for \(whereLabel), so there is nothing to add up. Log food on the Nutrition tab and I can read it back."
        }
        let calories = entries.reduce(0) { $0 + $1.calories }
        let protein = entries.reduce(0) { $0 + $1.protein }
        let carbs = entries.reduce(0) { $0 + $1.carbs }
        let fat = entries.reduce(0) { $0 + $1.fat }

        // One named nutrient gets that number first.
        let nutrient: (name: String, value: Double, unit: String)? =
            ctx.has(["protein"]) ? ("protein", protein, "g")
            : ctx.has(["carbs", "carb"]) ? ("carbs", carbs, "g")
            : ctx.has(["fat"]) && !ctx.has(["body"]) ? ("fat", fat, "g")
            : ctx.has(["fiber"]) ? ("fiber", entries.reduce(0) { $0 + ($1.fiber ?? 0) }, "g")
            : ctx.has(["sugar"]) ? ("sugar", entries.reduce(0) { $0 + ($1.sugar ?? 0) }, "g")
            : ctx.has(["sodium"]) ? ("sodium", entries.reduce(0) { $0 + ($1.sodium ?? 0) }, "mg")
            : nil

        var lines: [String] = []
        if let nutrient {
            lines.append("\(whereLabel.philosopherCapitalizedFirst): \(whole(nutrient.value))\(nutrient.unit) of \(nutrient.name), across \(countLabel(entries.count, "logged food", "logged foods")).")
        } else {
            lines.append("\(whereLabel.philosopherCapitalizedFirst) you logged \(whole(calories)) Cal — \(whole(protein))g protein, \(whole(carbs))g carbs, \(whole(fat))g fat, across \(countLabel(entries.count, "food", "foods")).")
        }
        if window.dayCount > 1 {
            let loggedDays = Set(entries.map { ctx.calendar.startOfDay(for: $0.date) }).count
            lines.append("That is \(whole(calories / Double(max(1, loggedDays)))) Cal per logged day (\(countLabel(loggedDays, "day", "days")) with food logged).")
        }
        if mealFilter == nil, window.dayCount == 1 {
            let byMeal = Meal.allCases.compactMap { meal -> String? in
                let mealEntries = entries.filter { $0.meal == meal }
                guard !mealEntries.isEmpty else { return nil }
                let mealCal = mealEntries.reduce(0) { $0 + $1.calories }
                return "\(meal.label) \(whole(mealCal)) Cal"
            }
            if byMeal.count > 1 {
                lines.append("By meal: \(byMeal.joined(separator: ", ")).")
            }
        }
        if ctx.has(["what"]) || ctx.has(["which"]) || entries.count <= 6 {
            let names = entries.sorted { $0.date < $1.date }.prefix(8).map { entry in
                "\(entry.foodName) (\(whole(entry.calories)) Cal)"
            }
            lines.append("Logged: \(names.joined(separator: ", "))\(entries.count > 8 ? ", and \(entries.count - 8) more" : "").")
        }
        if window.dayCount == 1, window.label == "today",
           let remaining = remainingLine(ctx, calories: calories, protein: protein, carbs: carbs, fat: fat) {
            lines.append(remaining)
        }
        return lines.joined(separator: " ")
    }

    static func remainingLine(_ ctx: Context, calories: Double, protein: Double, carbs: Double, fat: Double) -> String? {
        guard let profile = ctx.profile,
              let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: latestWeightLbs(ctx))
        else { return nil }
        let low = center - 50
        let high = center + 50
        var line: String
        if calories < low {
            line = "Your target range is \(whole(low))–\(whole(high)) Cal, so \(whole(low - calories)) Cal to reach the range and \(whole(high - calories)) Cal to the top of it."
        } else if calories > high {
            line = "Your target range is \(whole(low))–\(whole(high)) Cal, so today is \(whole(calories - high)) Cal over the top of the range."
        } else {
            line = "Your target range is \(whole(low))–\(whole(high)) Cal, and today is inside it."
        }
        // Patch 374: macro remaining answers the macro asked
        // about, against the coherent point targets.
        if let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: latestWeightLbs(ctx)) {
            if ctx.has(["protein"]) {
                line += " Protein: \(whole(max(0, macros.protein - protein)))g left of \(whole(macros.protein))g."
            } else if ctx.has(["carbs", "carb"]) {
                line += " Carbs: \(whole(max(0, macros.carbs - carbs)))g left of \(whole(macros.carbs))g."
            } else if ctx.has(["fat"]) && !ctx.has(["body"]) {
                line += " Fat: \(whole(max(0, macros.fat - fat)))g left of \(whole(macros.fat))g."
            }
        }
        return line
    }

    static func latestWeightLbs(_ ctx: Context) -> Double? {
        // Patch 343: same trend weight the tabs use (7-day
        // median, 3+ days), never a single/future reading or
        // the stored setup weight.
        Platon.tdeeWeight(
            weighIns: ctx.data.weighIns.map { (date: $0.date, weightLbs: $0.weightLbs) },
            endDate: Date()
        )
    }

    // MARK: Weight

    static func weightAnswer(_ ctx: Context) -> String {
        let sorted = ctx.data.weighIns.sorted { $0.date < $1.date }
        guard let latest = sorted.last else {
            if let profileWeight = ctx.profile?.weightLbs {
                return "No weigh-ins are logged yet. Your profile weight is \(weightLabel(profileWeight, ctx)). Log a weigh-in on the Dashboard and I can track the trend."
            }
            return "No weigh-ins are logged yet, so there is no weight to report. Log one on the Dashboard first."
        }
        var lines = ["Latest weigh-in: \(weightLabel(latest.weightLbs, ctx)) on \(dateLabel(latest.date))."]
        // Trend = median of the last 7 days of weigh-ins vs the
        // 7 days before that, matching the app's median rule.
        let cal = ctx.calendar
        let recentStart = cal.date(byAdding: .day, value: -7, to: ctx.today) ?? ctx.today
        let priorStart = cal.date(byAdding: .day, value: -14, to: ctx.today) ?? ctx.today
        let recent = sorted.filter { $0.date >= recentStart }.map(\.weightLbs)
        let prior = sorted.filter { $0.date >= priorStart && $0.date < recentStart }.map(\.weightLbs)
        if let recentMedian = median(recent) {
            lines.append("Trend (median of the last 7 days): \(weightLabel(recentMedian, ctx)).")
            if let priorMedian = median(prior) {
                let change = recentMedian - priorMedian
                let direction = abs(change) < 0.05 ? "flat versus"
                    : change > 0 ? "up \(oneDecimal(abs(change))) lbs versus"
                    : "down \(oneDecimal(abs(change))) lbs versus"
                lines.append("That is \(direction) the prior 7 days (\(weightLabel(priorMedian, ctx))).")
            }
        }
        if let first = sorted.first, sorted.count > 1, first.date < latest.date {
            let change = latest.weightLbs - first.weightLbs
            let sign = change > 0 ? "+" : ""
            lines.append("Since your first weigh-in (\(weightLabel(first.weightLbs, ctx)) on \(dateLabel(first.date))): \(sign)\(oneDecimal(change)) lbs across \(countLabel(sorted.count, "weigh-in", "weigh-ins")).")
        }
        return lines.joined(separator: " ")
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[mid] }
        return (sorted[mid - 1] + sorted[mid]) / 2
    }

    // MARK: Hydration

    static func hydrationAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        let entries = ctx.data.hydration.filter { window.contains($0.date) }
        guard !entries.isEmpty else {
            return "No drinks are logged for \(window.label). Log one on the Hydration tab and I can read it back."
        }
        let total = entries.reduce(0) { $0 + $1.amountOz }
        var lines = ["\(window.label.philosopherCapitalizedFirst): \(whole(total)) oz across \(countLabel(entries.count, "drink", "drinks"))."]
        if window.dayCount > 1 {
            let loggedDays = Set(entries.map { ctx.calendar.startOfDay(for: $0.date) }).count
            lines.append("That averages \(whole(total / Double(max(1, loggedDays)))) oz per logged day.")
        }
        if window.dayCount == 1, let goal = ctx.profile?.hydrationGoalOz, goal > 0 {
            if total >= goal {
                lines.append("Goal is \(whole(goal)) oz — met, \(whole(total - goal)) oz over.")
            } else {
                lines.append("Goal is \(whole(goal)) oz, so \(whole(goal - total)) oz to go.")
            }
        }
        let names = entries.sorted { $0.date < $1.date }.prefix(6).map {
            "\($0.drinkName) \(whole($0.amountOz)) oz"
        }
        lines.append("Logged: \(names.joined(separator: ", "))\(entries.count > 6 ? ", and \(entries.count - 6) more" : "").")
        return lines.joined(separator: " ")
    }
}

private extension String {
    var philosopherCapitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

extension PhilosopherEngine {
    // MARK: Workouts

    static func workoutAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        // Patch 480: empty sessions (no recorded exercises)
        // are not workouts — they carried an old schedule
        // name and inflated the count.
        let scoped = ctx.data.sessions.filter { window.contains($0.date) && !$0.exercises.isEmpty }
        // "Last workout" and a bare workout question read the most
        // recent session even when it is not today.
        if ctx.has(["last", "latest", "recent"]) || scoped.isEmpty {
            guard let last = ctx.data.sessions.filter({ !$0.exercises.isEmpty }).max(by: { $0.date < $1.date }) else {
                return "No workouts are logged yet. Finish one on the Workout tab and I can read it back."
            }
            return sessionSummary(ctx, session: last, prefix: "Last workout")
        }
        let volume = scoped.reduce(0) { $0 + $1.workingVolume }
        let names = scoped.sorted { $0.date < $1.date }.map {
            "\($0.workoutName) (\(dateLabel($0.date)))"
        }
        var lines = ["\(window.label.philosopherCapitalizedFirst): \(countLabel(scoped.count, "workout", "workouts")) — \(names.joined(separator: ", "))."]
        if volume > 0 {
            lines.append("Working volume: \(whole(volume)) lbs total.")
        }
        if let last = scoped.max(by: { $0.date < $1.date }) {
            lines.append(sessionSummary(ctx, session: last, prefix: "Most recent"))
        }
        return lines.joined(separator: " ")
    }

    static func sessionSummary(_ ctx: Context, session: WorkoutSession, prefix: String) -> String {
        var parts = ["\(prefix): \(session.workoutName) on \(dateLabel(session.date))"]
        if let minutes = session.durationMinutes, minutes > 0 {
            parts.append("\(minutes) min")
        }
        let exercises = session.exercises.filter { !$0.sets.isEmpty }
        if !exercises.isEmpty {
            let detail = exercises.prefix(8).map { exercise -> String in
                let done = exercise.sets.filter(\.isComplete)
                let sets = done.isEmpty ? exercise.sets : done
                let best = sets.max { $0.weight * Double(max(1, $0.reps)) < $1.weight * Double(max(1, $1.reps)) }
                if let best, best.weight > 0 {
                    return "\(exercise.exerciseName) \(countLabel(sets.count, "set", "sets")), top \(weightLabel(best.weight, ctx)) × \(best.reps)"
                }
                if let best, let seconds = best.seconds, seconds > 0 {
                    return "\(exercise.exerciseName) \(countLabel(sets.count, "set", "sets")), best hold \(whole(seconds))s"
                }
                return "\(exercise.exerciseName) \(countLabel(sets.count, "set", "sets"))"
            }
            parts.append(detail.joined(separator: "; ") + (exercises.count > 8 ? "; and \(exercises.count - 8) more" : ""))
        }
        if session.workingVolume > 0 {
            parts.append("working volume \(whole(session.workingVolume)) lbs")
        }
        return parts.joined(separator: " — ") + "."
    }

    // MARK: Named exercise

    static func matchedExercise(_ ctx: Context) -> ExerciseEntry? {
        guard !ctx.data.exercises.isEmpty else { return nil }
        // Longest library name whose words all appear in the
        // question wins, so "incline dumbbell press" beats "press".
        var best: ExerciseEntry?
        var bestLength = 0
        for entry in ctx.data.exercises {
            let nameWords = tokenize(entry.name)
            guard nameWords.count >= 2, nameWords.count > bestLength else { continue }
            if nameWords.allSatisfy({ ctx.words.contains($0) }) {
                best = entry
                bestLength = nameWords.count
            }
        }
        if let best { return best }
        // Single distinctive word (e.g. "deadlift", "squat") only
        // when the question is clearly about that lift.
        if ctx.has(["form", "pr", "best", "last", "how", "much", "heavy"]) {
            for entry in ctx.data.exercises {
                let nameWords = tokenize(entry.name)
                if nameWords.count == 1, ctx.words.contains(nameWords[0]) {
                    return entry
                }
            }
        }
        return nil
    }

    static func exerciseAnswer(_ ctx: Context, exercise: ExerciseEntry) -> String {
        var lines: [String] = []
        let history: [(date: Date, logged: LoggedExercise)] = ctx.data.sessions.flatMap { session in
            session.exercises
                .filter { $0.exerciseId == exercise.id || $0.exerciseName.lowercased() == exercise.name.lowercased() }
                .map { (date: session.date, logged: $0) }
        }.sorted { $0.date < $1.date }

        if let last = history.last {
            let done = last.logged.sets.filter(\.isComplete)
            let sets = done.isEmpty ? last.logged.sets : done
            let detail = sets.map { set -> String in
                if let seconds = set.seconds, seconds > 0, set.weight <= 0 {
                    return "\(whole(seconds))s"
                }
                return "\(weightLabel(set.weight, ctx)) × \(set.reps)"
            }
            lines.append("Last \(exercise.name): \(dateLabel(last.date)) — \(detail.joined(separator: ", ")).")
            // Best set by weight, then reps.
            var best: LoggedSet?
            for entry in history {
                for set in entry.logged.sets where set.isComplete {
                    if best == nil || set.weight > best!.weight
                        || (set.weight == best!.weight && set.reps > best!.reps) {
                        best = set
                    }
                }
            }
            if let best, best.weight > 0 {
                lines.append("Best logged set: \(weightLabel(best.weight, ctx)) × \(best.reps), across \(countLabel(history.count, "session", "sessions")).")
            }
        } else {
            lines.append("No \(exercise.name) sets are logged yet.")
        }
        if ctx.has(["form", "how"]) || history.isEmpty {
            // Patch 410: the recovery sentinel is internal data,
            // never spoken. Recovery entries say so plainly.
            let primaries = exercise.primaryMuscles.filter {
                !$0.contains("recovery/mobility")
            }
            var form = primaries.isEmpty
                ? "\(exercise.name) is a recovery/mobility exercise"
                : "\(exercise.name) targets \(primaries.joined(separator: ", "))"
            let secondaries = exercise.secondaryMuscles.filter {
                !$0.contains("recovery/mobility")
            }
            if !secondaries.isEmpty {
                form += ", with \(secondaries.joined(separator: ", ")) assisting"
            }
            form += ". Equipment: \(exercise.equipment)."
            lines.append(form)
            if let firstStep = exercise.instructions.first {
                lines.append("Form Guide starts: \(firstStep)")
            }
        }
        return lines.joined(separator: " ")
    }

    // MARK: Cardio and steps

    static func cardioAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        var entries = ctx.data.activities.filter { window.contains($0.date) }
        if ctx.has(["bike", "cycling", "peloton", "ride", "rides"]) {
            entries = entries.filter { $0.kind == .bike }
        } else if ctx.has(["treadmill", "run", "running"]) {
            entries = entries.filter { $0.kind == .treadmill }
        } else if ctx.has(["soccer"]) {
            entries = entries.filter { $0.kind == .soccer }
        }
        if entries.isEmpty, ctx.has(["last", "latest", "recent"]) || window.dayCount == 1 {
            if let last = ctx.data.activities.max(by: { $0.date < $1.date }) {
                return "Last cardio: \(activitySummary(last)) on \(dateLabel(last.date)). Nothing is logged for \(window.label)."
            }
            return "No cardio is logged yet. Log a ride or run on the Workout tab and I can read it back."
        }
        let minutes = entries.reduce(0) { $0 + ($1.durationMinutes ?? 0) }
        let calories = entries.reduce(0) { $0 + ($1.calories ?? 0) }
        var lines = ["\(window.label.philosopherCapitalizedFirst): \(countLabel(entries.count, "cardio session", "cardio sessions"))"]
        if minutes > 0 { lines[0] += ", \(whole(minutes)) min total" }
        if calories > 0 { lines[0] += ", \(whole(calories)) Cal burned" }
        lines[0] += "."
        let detail = entries.sorted { $0.date < $1.date }.prefix(6).map {
            "\(activitySummary($0)) (\(dateLabel($0.date)))"
        }
        lines.append(detail.joined(separator: "; ") + (entries.count > 6 ? "; and \(entries.count - 6) more." : "."))
        return lines.joined(separator: " ")
    }

    static func activitySummary(_ activity: ActivityLog) -> String {
        var parts = [activity.displayLabel]
        if let minutes = activity.durationMinutes, minutes > 0 {
            parts.append("\(whole(minutes)) min")
        }
        if let distance = activity.distance, distance > 0 {
            parts.append("\(oneDecimal(distance)) \(activity.distanceUnit)")
        }
        if let calories = activity.calories, calories > 0 {
            parts.append("\(whole(calories)) Cal")
        }
        return parts.joined(separator: ", ")
    }

    static func stepsAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        // Whole-day totals: duplicates for one day take the max,
        // never the sum (same rule as TDEE).
        var byDay: [Date: Int] = [:]
        for entry in ctx.data.steps where window.contains(entry.date) {
            let day = ctx.calendar.startOfDay(for: entry.date)
            byDay[day] = max(byDay[day] ?? 0, entry.steps)
        }
        guard !byDay.isEmpty else {
            return "No steps are logged for \(window.label)."
        }
        let total = byDay.values.reduce(0, +)
        var lines: [String]
        if window.dayCount == 1 {
            lines = ["\(window.label.philosopherCapitalizedFirst): \(total) steps."]
            if let goal = ctx.profile?.dailyStepGoal, goal > 0 {
                lines.append(total >= goal
                    ? "Step goal is \(goal) — met."
                    : "Step goal is \(goal), so \(goal - total) to go.")
            }
        } else {
            lines = ["\(window.label.philosopherCapitalizedFirst): \(total) steps across \(countLabel(byDay.count, "logged day", "logged days")), averaging \(total / max(1, byDay.count)) per logged day."]
        }
        return lines.joined(separator: " ")
    }
}

extension PhilosopherEngine {
    // MARK: DEXA

    static func dexaAnswer(_ ctx: Context) -> String {
        let sorted = ctx.data.dexa.sorted { $0.date < $1.date }
        guard let latest = sorted.last else {
            return "No DEXA results are saved yet. Add one from the Progress tab and I can read it back."
        }
        var parts = ["\(weightLabel(latest.weightLbs, ctx))"]
        if let bf = latest.bodyFatPct { parts.append("BF \(oneDecimal(bf))%") }
        if let lean = latest.leanMassLbs { parts.append("lean mass \(weightLabel(lean, ctx))") }
        if let fat = latest.fatMassLbs { parts.append("fat mass \(weightLabel(fat, ctx))") }
        if let visceral = latest.visceralFatLbs { parts.append("visceral fat \(oneDecimal(visceral)) lbs") }
        var lines = ["Last DEXA (\(dateLabel(latest.date))): \(parts.joined(separator: ", "))."]
        if sorted.count > 1, let first = sorted.first {
            var changes: [String] = []
            if let a = first.leanMassLbs, let b = latest.leanMassLbs {
                changes.append("lean mass \(b - a >= 0 ? "+" : "")\(oneDecimal(b - a)) lbs")
            }
            if let a = first.fatMassLbs, let b = latest.fatMassLbs {
                changes.append("fat mass \(b - a >= 0 ? "+" : "")\(oneDecimal(b - a)) lbs")
            }
            if let a = first.bodyFatPct, let b = latest.bodyFatPct {
                changes.append("body fat \(b - a >= 0 ? "+" : "")\(oneDecimal(b - a)) points")
            }
            if !changes.isEmpty {
                lines.append("Since \(dateLabel(first.date)): \(changes.joined(separator: ", ")), across \(countLabel(sorted.count, "scan", "scans")).")
            }
        }
        if let profile = ctx.profile, profile.dexaEnabled, let next = profile.dexaDate {
            let days = ctx.calendar.dateComponents([.day], from: ctx.today, to: ctx.calendar.startOfDay(for: next)).day ?? 0
            if days > 0 {
                lines.append("Next DEXA: \(dateLabel(next)), in \(countLabel(days, "day", "days")).")
            } else if days == 0 {
                lines.append("Next DEXA is today.")
            }
        }
        return lines.joined(separator: " ")
    }

    // MARK: Streak

    static func streakAnswer(_ ctx: Context) -> String {
        let days = taskCompletedDayStarts(
            weighInDates: ctx.data.weighIns.map(\.date),
            sessionDates: ctx.data.sessions.map(\.date),
            fullWorkoutActivityDates: ctx.data.activities.filter { $0.kind == .fullWorkout }.map(\.date),
            foodEntries: ctx.data.food.map { (date: $0.date, calories: $0.calories) },
            activityDates: ctx.data.activities.map(\.date),
            mesocycleCheckInDates: ctx.data.dailyCheckIns.compactMap(\.date)
        )
        let current = currentStreak(loggedDays: days, today: ctx.now)
        let best = bestStreak(loggedDays: days)
        if current == 0 {
            return "No active streak right now — log a weigh-in, food, or a workout today to start one. Best streak so far: \(countLabel(best, "day", "days"))."
        }
        return "Current streak: \(countLabel(current, "day", "days")). Best streak: \(countLabel(best, "day", "days")). A day counts with a weigh-in, logged food, a workout, cardio, or a daily check-in."
    }

    // MARK: Check-ins

    static func checkInAnswer(_ ctx: Context) -> String {
        var lines: [String] = []
        if ctx.has(["weekly"]) || ctx.has(["verdict"]) || !ctx.has(["soreness", "sore", "readiness", "sleep", "slept"]) {
            if let latest = ctx.data.checkIns.max(by: { $0.weekStartDate < $1.weekStartDate }) {
                var line = "Latest weekly check-in (\(dateLabel(latest.weekStartDate))): \(latest.verdict)"
                if let change = latest.appliedCalorieChange, change != 0 {
                    line += " Applied change: \(change > 0 ? "+" : "")\(change) Cal."
                }
                lines.append(line)
            }
        }
        let daily = ctx.data.dailyCheckIns.sorted { $0.dayKey < $1.dayKey }
        if let latest = daily.last {
            var parts: [String] = []
            if latest.soreness > 0 { parts.append("soreness \(latest.soreness)/5") }
            if !latest.sleepQuality.isEmpty { parts.append("sleep \(latest.sleepQuality.lowercased())") }
            if let hours = latest.sleepHours, hours > 0 { parts.append("\(oneDecimal(hours)) hours") }
            // Patch 358: a rest-day check-in records effort
            // "rest" — say that plainly, not "effort rest".
            if latest.effort == "rest" {
                parts.append("rest day yesterday")
            } else if !latest.effort.isEmpty {
                parts.append("effort \(latest.effort.lowercased())")
            }
            if !parts.isEmpty {
                let when = latest.date.map(dateLabel) ?? latest.dayKey
                lines.append("Latest daily check-in (\(when)): \(parts.joined(separator: ", ")).")
            }
            let recent = daily.suffix(7)
            let sleeps = recent.compactMap(\.sleepHours).filter { $0 > 0 }
            if sleeps.count >= 2 {
                lines.append("Average sleep over the last \(countLabel(sleeps.count, "check-in", "check-ins")): \(oneDecimal(sleeps.reduce(0, +) / Double(sleeps.count))) hours.")
            }
        }
        if lines.isEmpty {
            return "No check-ins are recorded yet. The weekly check-in lives on the Dashboard, and the daily soreness and sleep check-in runs while a mesocycle is on."
        }
        return lines.joined(separator: " ")
    }

    // MARK: Cycle (Patch 376)

    /// Reads the logged period starts only. Female-only gate
    /// first: a non-female profile gets the plain availability
    /// line, never phase data. Discreet mode hides the
    /// Dashboard pill, not an answer the user just asked for.
    static func cycleAnswer(_ ctx: Context) -> String {
        guard let profile = ctx.profile,
              cycleTrackingAvailable(sex: profile.sex) else {
            return "Cycle tracking only appears when the profile sex is female, so there is nothing to read here."
        }
        guard profile.cycleTrackingEnabled else {
            return "Cycle tracking is off. Turn it on in Settings \u{2192} Cycle tracking and log a period start, and I can read your phase and next predicted period from it."
        }
        let starts = ctx.data.cycleStates.first?.periodStarts ?? []
        guard let last = starts.max(),
              let result = phaseForCycle(
                lastPeriodStart: last,
                averageCycleLengthDays: starts.count >= 2
                    ? ctx.data.cycleStates.first?.averageCycleLengthDays : nil,
                today: ctx.now)
        else {
            return "Cycle tracking is on, but no period start is logged yet. Log one from the daily weigh-in or Settings \u{2192} Cycle tracking."
        }
        var lines = ["Day \(result.cycleDay) of your cycle \u{2014} \(cyclePhaseName(result.phase).lowercased()). Last period started \(dateLabel(last))."]
        if let average = averageCycleLengthDays(starts: starts) {
            lines.append("Your logged cycles average \(average) days.")
        }
        if let next = predictedNextStart(starts: starts, today: ctx.now) {
            lines.append("Next period predicted around \(dateLabel(next)) \u{2014} a prediction from your logged cycles, never certain.")
        }
        if let note = cycleScaleContextNote(result.phase) {
            lines.append(note)
        }
        lines.append("Your calorie and macro targets do not change by phase.")
        return lines.joined(separator: " ")
    }

    // MARK: Program and mesocycle

    static func programAnswer(_ ctx: Context) -> String {
        var lines: [String] = []
        if let profile = ctx.profile, profile.mesocycleEnabled, let start = profile.mesocycleStartDate {
            // Patch 357: cycles repeat after the deload, so
            // name the current cycle and when IT began.
            let position = mesocycleCyclePosition(
                startDate: start, today: ctx.now, hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            let cycleStart = mesocycleCurrentCycleStartDate(
                startDate: start, today: ctx.now, hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) ?? start
            let cycleLabel = "cycle \(position?.cycleNumber ?? 1), started \(dateLabel(cycleStart))"
            switch phase(startDate: start, today: ctx.now, hardWeeks: profile.mesocycleHardWeeks,
                         deloadWeeks: profile.mesocycleDeloadWeeks,
                         extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) {
            case .build(let week):
                lines.append("Mesocycle: build week \(week) of \(profile.mesocycleHardWeeks) hard weeks, \(cycleLabel).")
            case .peak:
                lines.append("Mesocycle: peak week (week \(profile.mesocycleHardWeeks) of \(profile.mesocycleHardWeeks)), \(cycleLabel). Deload follows.")
            case .deload:
                lines.append("Mesocycle: deload week, \(cycleLabel). \(deloadWeekSummary(weightPct: profile.mesocycleDeloadWeightPct, setsPct: profile.mesocycleDeloadSetsPct, repsPct: profile.mesocycleDeloadRepsPct)) Deload is fatigue management, not extra growth. The next cycle starts when the deload ends.")
            case .off:
                lines.append("Mesocycle is on but has not started yet (starts \(dateLabel(start))).")
            }
        }
        if let program = ctx.data.programs.first(where: { $0.isActive }) ?? ctx.data.programs.first {
            let weekdayNames = ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            let todayWeekday = ctx.calendar.component(.weekday, from: ctx.today)
            let days = program.days.sorted { $0.weekday < $1.weekday }
            let week = days.map { day -> String in
                let name = (1...7).contains(day.weekday) ? weekdayNames[day.weekday] : "Day \(day.weekday)"
                return day.isRest ? "\(name) rest" : "\(name) \(day.workoutName)"
            }
            lines.append("Active program: \(program.name). \(week.joined(separator: ", ")).")
            if let today = days.first(where: { $0.weekday == todayWeekday }) {
                if today.isRest {
                    lines.append("Today is a rest day.")
                } else {
                    let names = today.exercises.map { entry -> String in
                        let name = ctx.data.exercises.first { $0.id == entry.exerciseId }?.name ?? entry.exerciseId
                        return "\(name) \(entry.sets)×\(entry.repRangeLower)–\(entry.repRangeUpper)"
                    }
                    lines.append("Today: \(today.workoutName)\(names.isEmpty ? "" : " — " + names.joined(separator: ", ")).")
                }
            }
        }
        if lines.isEmpty {
            return "No active program or mesocycle is set up yet. Both live on the Workout tab and in Settings."
        }
        return lines.joined(separator: " ")
    }

    // MARK: Targets and profile

    static func targetsAnswer(_ ctx: Context) -> String {
        guard let profile = ctx.profile else {
            return "No profile is set up yet, so there are no targets to report."
        }
        let weight = latestWeightLbs(ctx)
        guard let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: weight) else {
            // Patch 374: name the actual missing input.
            if profile.sex != nil, profile.effectiveAgeYears != nil, profile.heightInches != nil {
                return "Your profile is complete, but targets are calculated from your 7-day weight trend — log weigh-ins on at least 3 days and they will appear."
            }
            return "Targets need your profile details (sex, age, height) before they can be calculated. They are in Settings."
        }
        var lines: [String] = []
        // Patch 374: TDEE and target are different numbers —
        // a custom override must never be reported as TDEE.
        if let tdee = PlatonTargets.tdee(profile: profile, weightLbs: weight) {
            if PlatonTargets.loggedTDEE(profile: profile) != nil {
                lines.append("You burn an estimated \(whole(tdee)) Cal a day, based on what you ate over the last 28 days and how your weight trend moved.")
            } else {
                lines.append("You burn an estimated \(whole(tdee)) Cal a day. That's a starting estimate and can be off by about 10%. Once you have enough food logs and weigh-ins, your logs set this number instead.")
            }
        }
        if let custom = profile.customCalorieCenter, custom.isFinite,
           (800...8000).contains(custom),
           let recommendation = PlatonTargets.recommendationCalorieCenter(profile: profile, weightLbs: weight) {
            lines.append("Calorie target: \(whole(center - 50))–\(whole(center + 50)) Cal a day (center \(whole(center))) — a custom target; the recommendation from your goal is \(whole(recommendation)) Cal.")
        } else {
            lines.append("Calorie target: \(whole(center - 50))–\(whole(center + 50)) Cal a day (center \(whole(center))).")
        }
        if let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: weight) {
            lines.append("Macro targets: \(whole(macros.protein))g protein, \(whole(macros.carbs))g carbs, \(whole(macros.fat))g fat.")
        }
        if profile.goal == .maintain {
            lines.append("Goal: maintain, activity \(profile.activityLevel.label.lowercased()).")
        } else {
            let pace = min(max(profile.paceLbsPerWeek, 0), paceCeilingLbsPerWeek(for: profile.goal))
            let paceText = profile.unitsWeight == .kilograms
                ? "\(oneDecimal(pace * 0.45359237)) kg per week"
                : "\(oneDecimal(pace)) lbs per week"
            lines.append("Goal: \(profile.goal.label.lowercased()) at \(paceText), activity \(profile.activityLevel.label.lowercased()).")
        }
        if profile.hydrationGoalOz > 0 {
            lines.append("Hydration goal: \(whole(profile.hydrationGoalOz)) oz. Step goal: \(profile.dailyStepGoal).")
        }
        return lines.joined(separator: " ")
    }

    static func profileAnswer(_ ctx: Context) -> String {
        guard let profile = ctx.profile else {
            return "No profile is set up yet."
        }
        var parts: [String] = []
        if !profile.firstName.isEmpty { parts.append(profile.firstName) }
        if let age = profile.effectiveAgeYears { parts.append("\(age) years old") }
        if let height = profile.heightInches, height > 0 {
            let feet = cappedInt(height / 12)
            let inches = height - Double(feet * 12)
            parts.append("\(feet) ft \(oneDecimal(inches)) in")
        }
        if let weight = latestWeightLbs(ctx) { parts.append(weightLabel(weight, ctx)) }
        parts.append("goal \(profile.goal.label.lowercased())")
        return "Profile: \(parts.joined(separator: ", "))."
    }

    // MARK: Saved meals, recipes, custom items

    static func savedMealsAnswer(_ ctx: Context) -> String {
        guard !ctx.data.savedMeals.isEmpty else {
            return "No saved meals yet. Save one from the Nutrition tab and I can list it here."
        }
        let detail = ctx.data.savedMeals.prefix(10).map { meal -> String in
            let calories = meal.snapshotEntries.reduce(0) { $0 + $1.calories }
            return "\(meal.name) (\(countLabel(meal.snapshotEntries.count, "item", "items")), \(whole(calories)) Cal)"
        }
        return "\(countLabel(ctx.data.savedMeals.count, "saved meal", "saved meals")): \(detail.joined(separator: ", "))\(ctx.data.savedMeals.count > 10 ? ", and \(ctx.data.savedMeals.count - 10) more" : "")."
    }

    static func recipesAnswer(_ ctx: Context) -> String {
        guard !ctx.data.recipes.isEmpty else {
            return "No recipes yet. Create one from the Nutrition tab and I can list it here."
        }
        let detail = ctx.data.recipes.prefix(10).map { recipe -> String in
            let calories = recipe.ingredientItems.reduce(0) { $0 + $1.calories }
            let perServing = recipe.servings > 0 ? calories / Double(recipe.servings) : calories
            return "\(recipe.name) (\(countLabel(recipe.servings, "serving", "servings")), \(whole(perServing)) Cal per serving)"
        }
        return "\(countLabel(ctx.data.recipes.count, "recipe", "recipes")): \(detail.joined(separator: ", "))\(ctx.data.recipes.count > 10 ? ", and \(ctx.data.recipes.count - 10) more" : "")."
    }

    static func customAnswer(_ ctx: Context) -> String {
        var lines: [String] = []
        if !ctx.data.customFoods.isEmpty {
            lines.append("\(countLabel(ctx.data.customFoods.count, "custom food", "custom foods")): \(ctx.data.customFoods.prefix(10).map(\.name).joined(separator: ", ")).")
        }
        if !ctx.data.customDrinks.isEmpty {
            lines.append("\(countLabel(ctx.data.customDrinks.count, "custom drink", "custom drinks")): \(ctx.data.customDrinks.prefix(10).map(\.name).joined(separator: ", ")).")
        }
        return lines.isEmpty
            ? "No custom foods or drinks are saved yet."
            : lines.joined(separator: " ")
    }

    // MARK: Day summary

    static func summaryAnswer(_ ctx: Context) -> String {
        let window = scope(ctx)
        var lines: [String] = []
        let food = ctx.data.food.filter { window.contains($0.date) }
        if !food.isEmpty {
            let calories = food.reduce(0) { $0 + $1.calories }
            let protein = food.reduce(0) { $0 + $1.protein }
            lines.append("Food: \(whole(calories)) Cal, \(whole(protein))g protein.")
        }
        let drinks = ctx.data.hydration.filter { window.contains($0.date) }
        if !drinks.isEmpty {
            lines.append("Water: \(whole(drinks.reduce(0) { $0 + $1.amountOz })) oz.")
        }
        let workouts = ctx.data.sessions.filter { window.contains($0.date) && !$0.exercises.isEmpty }
        if !workouts.isEmpty {
            lines.append("Workout: \(workouts.map(\.workoutName).joined(separator: ", ")).")
        }
        let cardio = ctx.data.activities.filter { window.contains($0.date) }
        if !cardio.isEmpty {
            lines.append("Cardio: \(cardio.map { activitySummary($0) }.joined(separator: "; ")).")
        }
        let weighIns = ctx.data.weighIns.filter { window.contains($0.date) }
        if let weighIn = weighIns.max(by: { $0.date < $1.date }) {
            lines.append("Weigh-in: \(weightLabel(weighIn.weightLbs, ctx)).")
        }
        guard !lines.isEmpty else {
            return "Nothing is logged for \(window.label) yet — no food, drinks, workouts, cardio, or weigh-in."
        }
        return "\(window.label.philosopherCapitalizedFirst) so far: " + lines.joined(separator: " ")
    }

    // MARK: Fixed guidance (general topics, no data)

    static func guidanceAnswer(_ ctx: Context) -> String? {
        let answers: [(keywords: [String], answer: String)] = [
            (["sore"], "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle."),
            (["creatine"], "Creatine is one of the most studied supplements. Any decision about supplements is yours, and worth discussing with a clinician."),
            (["plateau", "stuck"], "A plateau is a signal to check the trend, not one day. Ask me “What is my weight trend?” and check the weekly check-in before changing anything."),
            (["motivation", "motivated", "motivate"], "Motivation follows action more often than it precedes it. A short session kept is worth more than a perfect session skipped."),
            (["form", "technique"], "For exercise form, open the exercise in the Workout tab or the exercise library and read its Form Guide, which lists the steps and coaching cues. You can also ask me about a named exercise, for example “How do I do a Romanian deadlift?”"),
        ]
        for entry in answers where ctx.has(entry.keywords) {
            return entry.answer
        }
        return nil
    }
}
