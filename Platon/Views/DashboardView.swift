import SwiftUI
import SwiftData
import UIKit

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [Profile]
    @Query(sort: \WeighIn.date, order: .reverse) private var weighIns: [WeighIn]
    @Query(sort: \FoodEntry.date, order: .reverse) private var foodEntries: [FoodEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \ActivityLog.date, order: .reverse) private var activities: [ActivityLog]
    @Query private var cycleStates: [CycleState]
    @Query(sort: \CheckInRecord.weekStartDate, order: .reverse) private var checkIns: [CheckInRecord]

    /// Tab selection, owned by MainTabView: the Workout / Nutrition /
    /// check-in checklist rows switch to their tabs instead of
    /// being dead chevrons. Defaults to Dashboard when constructed
    /// standalone (previews).
    var tabSelection: Binding<Int> = .constant(2)

    @State private var selectedDay: Date = Date()
    @State private var showSettings = false
    @State private var showPhilosopher = false
    @State private var showCycle = false
    @State private var showProfileSetup = false
    @State private var setupOffered = false
    @State private var showWeighIn = false
    @State private var weighInText = ""

    private var profile: Profile? { profiles.first }
    private var cycleState: CycleState? { cycleStates.first }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfWeek(for: Date(), weekStart: profile?.weekStart ?? .monday)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var greeting: String {
        let period = Date().greetingPeriod
        if let name = profile?.firstName, !name.isEmpty {
            return "Good \(period), \(name)"
        }
        return "Good \(period)"
    }

    private var streak: Int {
        let loggedDays = Set(weighIns.map(\.date.dayStart) + foodEntries.map(\.date.dayStart) + sessions.map(\.date.dayStart))
        return currentStreak(loggedDays: loggedDays, today: Date())
    }

    private var weighedInToday: Bool {
        weighIns.contains { $0.date.isSameDay(as: selectedDay) }
    }

    private var workoutDoneSelectedDay: Bool {
        sessions.contains { $0.date.isSameDay(as: selectedDay) }
            || activities.contains { $0.date.isSameDay(as: selectedDay) && ($0.kind == .fullWorkout || $0.kind == .accessory) }
    }

    private var todaysCalories: Double {
        foodEntries.filter { $0.date.isSameDay(as: selectedDay) }.reduce(0) { $0 + $1.calories }
    }

    private var calorieTarget: Double? {
        guard let profile else { return nil }
        return PlatonTargets.calorieCenter(profile: profile)
    }

    private var checkInDue: Bool {
        guard let profile else { return false }
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard weekday == profile.checkInWeekday else { return false }
        let weekStart = Calendar.current.startOfWeek(for: Date(), weekStart: profile.weekStart)
        return !checkIns.contains { $0.weekStartDate.isSameDay(as: weekStart) }
    }

    private var enteredWeightLbs: Double? {
        guard let entered = Double(weighInText) else { return nil }
        let weightLbs = profile?.unitsWeight == .kilograms ? kgToLbs(entered) : entered
        guard (50...600).contains(weightLbs) else { return nil }
        return weightLbs
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                    HStack {
                        Text(greeting)
                            .font(.system(size: PlatonType.title, weight: .bold))
                        Spacer()
                        Button { showPhilosopher = true } label: {
                            // The philosopher's FACE, cropped to the face
                            // like the test build (zoomed, focus near
                            // the top of the portrait) — not a scroll.
                            Group {
                                if let uiImage = UIImage(named: "philosopher") ?? UIImage(named: "PlatonAvatar") {
                                    Image(uiImage: uiImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 40, height: 40)
                                        .scaleEffect(2.2, anchor: UnitPoint(x: 0.5, y: 0.25))
                                        .clipShape(Circle())
                                } else {
                                    Image(systemName: "scroll.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(PlatonColor.accent)
                                }
                            }
                            .frame(width: 40, height: 40)
                        }
                        .accessibilityLabel("Ask the philosopher")
                        Button { showSettings = true } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 20))
                        }
                        .accessibilityLabel("Settings")
                    }

                    // Streak + DEXA countdown, side by side.
                    HStack(spacing: PlatonLayout.gap) {
                        PlatonCard {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(streak)")
                                    .font(.system(size: PlatonType.hero, weight: .bold))
                                Text("day streak")
                                    .font(.system(size: PlatonType.sub))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if profile?.dexaEnabled == true, let dexaDate = profile?.dexaDate {
                            PlatonCard {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(daysUntil(from: Date(), to: dexaDate))")
                                        .font(.system(size: PlatonType.hero, weight: .bold))
                                    Text("days to next Dexa")
                                        .font(.system(size: PlatonType.sub))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    // Cycle phase pill: gated, see CyclePhasePill.
                    if let profile, let cycleState {
                        CyclePhasePill(profile: profile, cycleState: cycleState)
                            .onTapGesture { showCycle = true }
                    }

                    // Week view: 7 day circles, no text under them.
                    PlatonCard {
                        VStack(spacing: 8) {
                            HStack(spacing: 6) {
                                ForEach(weekDays, id: \.self) { day in
                                    DayCircle(
                                        day: day,
                                        isSelected: day.isSameDay(as: selectedDay),
                                        isToday: day.isSameDay(as: Date())
                                    )
                                    .onTapGesture { selectedDay = day }
                                }
                            }
                            if !selectedDay.isSameDay(as: Date()) {
                                Button("Back to today") { selectedDay = Date() }
                                    .font(.system(size: PlatonType.sub))
                            }
                        }
                    }

                    // Checklist: exactly Weight, Workout, Nutrition
                    // (+ Weekly check-in when due). No Cardio row.
                    PlatonCard {
                        VStack(spacing: PlatonLayout.gap) {
                            ChecklistRow(
                                title: "Weight",
                                subline: weighedInToday
                                    ? "Logged for \(selectedDay.formatted(date: .abbreviated, time: .omitted))"
                                    : "Not logged yet",
                                isDone: weighedInToday
                            ) {
                                showWeighIn = true
                            }
                            Divider()
                            ChecklistRow(
                                title: "Workout",
                                subline: workoutDoneSelectedDay
                                    ? "Completed"
                                    : "See the Workout tab",
                                isDone: workoutDoneSelectedDay
                            ) { tabSelection.wrappedValue = 3 }
                            Divider()
                            ChecklistRow(
                                title: "Nutrition",
                                subline: calorieTarget.map {
                                    "\(todaysCalories.cleanNumber) / \($0.cleanNumber) cal"
                                } ?? "\(todaysCalories.cleanNumber) cal logged",
                                isDone: calorieTarget.map { todaysCalories >= $0 } ?? false
                            ) { tabSelection.wrappedValue = 1 }
                            if checkInDue {
                                Divider()
                                ChecklistRow(
                                    title: "Weekly check-in",
                                    subline: "Due today",
                                    isDone: false
                                ) { tabSelection.wrappedValue = 4 }
                            }
                        }
                    }

                    if weighIns.isEmpty && foodEntries.isEmpty && sessions.isEmpty {
                        PlatonEmptyState(message: "No activity logged yet. Start with a weigh-in, a meal, or a workout.", systemImage: "sparkles")
                    }
                }
                .padding(PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.bottomClearance)
            }
            .background(PlatonField())
            .navigationTitle("Dashboard")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showPhilosopher) { PhilosopherStubView() }
            .sheet(isPresented: $showCycle) { CycleViews() }
            .sheet(isPresented: $showProfileSetup) {
                if let profile { ProfileSetupView(profile: profile, isFirstRun: true) }
            }
            .alert("Log weight", isPresented: $showWeighIn) {
                // The label follows the units preference, and the
                // value is converted to pounds (the stored unit)
                // before saving. Save stays disabled outside the
                // 50–600 lb range, as in the prototype popup.
                TextField("Weight (\(profile?.unitsWeight == .kilograms ? "kg" : "lb"))", text: $weighInText)
                    .keyboardType(.decimalPad)
                Button("Save") {
                    if let weightLbs = enteredWeightLbs {
                        modelContext.insert(WeighIn(date: selectedDay, weightLbs: weightLbs))
                        try? modelContext.save()
                        weighInText = ""
                    }
                }
                .disabled(enteredWeightLbs == nil)
                Button("Cancel", role: .cancel) { weighInText = "" }
            }
            .onAppear {
                // First run with no profile data: offer setup once.
                if !setupOffered,
                   let profile, profile.sex == nil, profile.firstName.isEmpty {
                    setupOffered = true
                    showProfileSetup = true
                }
            }
        }
    }
}

private struct DayCircle: View {
    var day: Date
    var isSelected: Bool
    var isToday: Bool

    var body: some View {
        VStack {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .font(.system(size: PlatonType.caption))
                .foregroundStyle(.secondary)
            ZStack {
                Circle()
                    .fill(isSelected ? PlatonColor.accent : Color.primary.opacity(0.08))
                    .frame(width: 38, height: 38)
                Text(day, format: .dateTime.day())
                    .font(.system(size: PlatonType.body, weight: isToday ? .bold : .regular))
                    // Dark ink on the gold selected circle, matching
                    // the shared primary-button text color.
                    .foregroundStyle(isSelected ? Color(red: 0.20, green: 0.15, blue: 0.07) : .primary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ChecklistRow: View {
    var title: String
    var subline: String
    var isDone: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDone ? PlatonColor.accent : .secondary)
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: PlatonType.body, weight: .semibold))
                    Text(subline).font(.system(size: PlatonType.sub)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
