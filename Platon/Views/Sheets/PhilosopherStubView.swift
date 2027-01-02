import SwiftUI
import SwiftData
import UIKit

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
    /// Patch 515: optional live-workout context. The live
    /// workout header can pass the exercise and target on
    /// screen so "Why is my target 11 reps?" explains that
    /// exact lift; both default nil, so existing callers are
    /// unchanged until that one line is wired.
    var contextExerciseName: String? = nil
    var contextTargetReps: Int? = nil
    /// Patch 628.1: the Dashboard push sits under the
    /// floating tab pill, so the chat footer clears it
    /// (118pt floor, below). The live-workout push is
    /// inside a full-screen cover with no tab pill, so
    /// that caller passes false and the composer rests
    /// at the screen bottom instead of floating 118pt
    /// above it over a blank strip.
    var footerClearsTabBar: Bool = true

    /// Patch 628.1: the pushed-page bottom reserve
    /// (Patch 600 environment; 118pt under the tab
    /// pill, 175.5 with the return-to-workout pill up,
    /// 0 while the keyboard is up). Read here so the
    /// return-pill extra still lifts the composer.
    @Environment(\.platonPushedBottomReserve) private var pushedReserve
    /// Patch 628.1: keyboard state from the same
    /// notifications MainTabView reads, so the 118pt
    /// floor stands down exactly when the reserve
    /// does and the composer rides the keyboard top
    /// with no blank strip stacked above the keys.
    @State private var keyboardVisible = false

    /// Patch 628.1: bottom clearance under the chips +
    /// composer stack. Patch 628 pinned the composer
    /// in a bottom safe-area inset but never read the
    /// pushed-page reserve, so on the phone (Dec 29
    /// screenshot) the chips were sliced by the tab
    /// pill and the composer sat underneath it. The
    /// floor is 118pt by construction (Patch 613.1:
    /// pill top 108.5pt above the screen bottom +
    /// one gap), `max` keeps the larger return-pill
    /// reserve when the environment delivers it, and
    /// the whole clearance stands down while the
    /// keyboard is up so the footer rides the keys.
    private var composerBottomClearance: CGFloat {
        guard footerClearsTabBar, !keyboardVisible else { return 0 }
        return max(pushedReserve, 118)
    }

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

    /// Patch 628 (user, Dec 29, 2026, mockup A): the page is
    /// a chat now — iMessage bubbles, his questions right in
    /// blue, the philosopher's answers left with the avatar.
    /// History lives in memory for this visit only; nothing
    /// is stored, and every answer still comes from the same
    /// on-device engine over his logged data. No AI service,
    /// no network — the chat look changes, the honesty does
    /// not.
    @State private var question = ""
    @State private var messages: [PhilosopherChatMessage] = []
    @FocusState private var composerFocused: Bool
    /// Patch 515: one-question memory, so "And yesterday?"
    /// after a protein answer reuses the protein topic. Only
    /// the previous question text is kept, in memory only.
    @State private var previousQuestion: String?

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
        // Patch 630: the status report Michael asked for
        // by name (Dec 29) — discoverable, not hidden.
        ("Status", "Give me a status report for the last 7 days"),
        // Patch 629: general-knowledge chips, so the built-in
        // science answers are discoverable, not hidden.
        ("Protein", "How much protein per pound?"),
        ("Overload", "What is progressive overload?"),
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
        // Patch 628.1: scroll + pinned footer in one
        // VStack (the WorkoutPreview footer pattern),
        // NOT a bottom safe-area inset — the inset sat
        // at the screen bottom under the floating tab
        // pill (Dec 29 phone screenshot: chips sliced
        // by the pill, composer underneath it). As the
        // last child of the root VStack the footer pads
        // itself clear of the pill by construction, and
        // the keyboard safe area still shrinks the
        // stack so it rides the keys, Messages style.
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Answers come from your logged data and built-in general guidance on this phone. There is no AI service and no network connection here.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)

                        if messages.isEmpty {
                            PlatonEmptyState(
                                icon: "philosopher",
                                title: "No question yet",
                                message: "Try “How much did I eat yesterday?”"
                            )
                            .frame(maxWidth: .infinity)
                        }

                        ForEach(messages) { message in
                            chatBubble(message)
                                .id(message.id)
                        }
                    }
                    .padding(PlatonLayout.margin)
                    .padding(.bottom, PlatonLayout.margin)
                }
                // Patch 733: pinned composer below
                // owns the bottom; no shell margin
                // inside the chat scroll content.
                // (733.1 integration fix: applied to
                // the true 732 file — the 714 base in
                // the original zip was stale and did
                // not compile.)
                .platonFooterOwnedBottomClearance()
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    guard let last = messages.last else { return }
                    withAnimation(PlatonMotion.spring) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            composerStack
        }
        // Patch 628.1: keyboard state for the clearance
        // stand-down above, same notifications (and
        // 0.25s ease) MainTabView uses for the reserve,
        // so the floor drops as the keys rise and
        // returns as they fall — never a 118pt blank
        // strip stacked above the keyboard.
        .animation(.easeInOut(duration: 0.25), value: keyboardVisible)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .platonSheetTopChrome(title: "Ask the philosopher")
    }

    /// Patch 628: chips + composer, pinned as the root
    /// VStack's footer. Patch 628.1: the stack pads
    /// itself by `composerBottomClearance` before its
    /// background, so the sheet background paints the
    /// reserved strip and the whole stack — chips and
    /// composer both — rests fully above the floating
    /// tab pill; keyboard up, the clearance stands
    /// down and the stack rides the keys. The topic
    /// chips sit right above the composer as
    /// follow-ups once the chat has started.
    private var composerStack: some View {
        VStack(spacing: PlatonLayout.gapRow) {
                PlatonHorizontalRail {
                    ForEach(topicChips, id: \.label) { chip in
                        Button { send(chip.question) } label: {
                            PlatonChip(text: chip.label)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                    }
                }

                HStack(alignment: .bottom, spacing: PlatonLayout.gapRow) {
                    TextField("", text: $question,
                              prompt: Text("Ask a question")
                                  .foregroundStyle(PlatonColor.muted))
                        .accessibilityLabel("Ask a question")
                        .platonFont(PlatonType.body, weight: .medium)
                        .foregroundStyle(PlatonColor.text)
                        .submitLabel(.send)
                        .focused($composerFocused)
                        .onSubmit { send(question) }
                        .padding(.vertical, PlatonLayout.space11)
                        .padding(.horizontal, PlatonLayout.pillPadH)
                        .background(PlatonColor.surface3, in: Capsule())

                    Button { send(question) } label: {
                        Image(systemName: "arrow.up")
                            .platonFont(PlatonLayout.glyphIconButton, weight: .bold)
                            .foregroundStyle(
                                question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? PlatonColor.muted
                                    : PlatonColor.buttonInk)
                            .frame(width: PlatonLayout.hitTarget,
                                   height: PlatonLayout.hitTarget)
                            .background(
                                question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? PlatonColor.surface2
                                    : PlatonColor.accent,
                                in: Circle())
                    }
                    .buttonStyle(PlatonPressOpacityStyle())
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send")
                }
                .padding(.horizontal, PlatonLayout.margin)
                .padding(.bottom, PlatonLayout.gap)
            }
            // Patch 628.1: clearance before the
            // background, so sheetBg paints the strip
            // the tab pill floats over (Patch 600/613
            // footer pattern).
            .padding(.bottom, composerBottomClearance)
            .background(PlatonColor.sheetBg)
    }

    /// Patch 628: one iMessage-style bubble. His side is the
    /// primary blue with button ink; the philosopher's side
    /// is the opaque surface-3 fill (Patch 364: no
    /// translucent fills scrolling) with the avatar at the
    /// bubble's foot, the way Messages seats a contact photo.
    @ViewBuilder
    private func chatBubble(_ message: PhilosopherChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: PlatonLayout.gapRow) {
            if message.isUser {
                Spacer(minLength: 48)
            } else {
                philosopherAvatar
            }

            Group {
                if message.isUser {
                    Text(message.text)
                } else {
                    // Patch 631: ChatGPT-style presentation —
                    // bold headings, blank lines, short
                    // bullets, clean tables. No walls.
                    PhilosopherFormattedText(text: message.text)
                }
            }
                .platonFont(PlatonType.body, weight: .medium)
                .foregroundStyle(message.isUser ? PlatonColor.buttonInk : PlatonColor.text)
                .padding(.vertical, PlatonLayout.space11)
                .padding(.horizontal, PlatonLayout.pillPadH)
                .background(
                    message.isUser
                        ? AnyShapeStyle(PlatonGradient.primaryButton)
                        : AnyShapeStyle(PlatonColor.surface3),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: message.isUser ? 300 : 332, alignment: message.isUser ? .trailing : .leading)

            if !message.isUser {
                Spacer(minLength: 20)
            }
        }
        .frame(maxWidth: .infinity,
               alignment: message.isUser ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message.isUser ? "You: \(message.text)" : "Philosopher: \(message.text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "|", with: " "))")
    }

    private var philosopherAvatar: some View {
        Group {
            if let uiImage = UIImage(named: "philosopher") {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(PlatonColor.accent)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func send(_ rawQuestion: String) {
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
        data.contextExerciseName = contextExerciseName
        data.contextTargetReps = contextTargetReps
        let asked = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return }
        let reply = PhilosopherEngine.answer(
            question: asked, data: data, now: Date(),
            previousQuestion: previousQuestion)
        withAnimation(PlatonMotion.spring) {
            messages.append(PhilosopherChatMessage(isUser: true, text: asked))
            messages.append(PhilosopherChatMessage(isUser: false, text: reply))
        }
        question = ""
        // Keep the keyboard up only if it already was — a
        // chip tap with the keyboard down must not pop it.
        if composerFocused { composerFocused = true }
        // A follow-up keeps the original topic question, so a
        // chain ("And yesterday?" then "And Monday?") still
        // resolves against the same topic.
        let lowered = asked.lowercased()
        // Patch 630: "Be detailed" / "more detail" are
        // follow-ups too — they must not replace the topic
        // they expand, or a second "more detail" loses it.
        let detailFollowUp = ["be detailed", "more detail", "more details",
                              "explain more", "break it down", "go deeper",
                              "elaborate", "expand on that"]
            .contains { lowered.hasPrefix($0) }
        if !lowered.hasPrefix("and "), !lowered.hasPrefix("what about"),
           !lowered.hasPrefix("how about"), !detailFollowUp {
            previousQuestion = asked
        }
    }
}

/// Patch 628: one chat bubble's worth of history. Session
/// only — held in the view's @State, never stored.
private struct PhilosopherChatMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
}

/// Patch 631 (user, Dec 29, 2026: "I like how chat gpt
/// does their responses" / "Presentation matters"): renders
/// the philosopher's markdown subset — **bold** headings,
/// blank-line section breaks, • bullets, and | tables | —
/// inside the bubble. Plain answers render unchanged.
private struct PhilosopherFormattedText: View {
    let text: String

    private var lines: [String] {
        text.components(separatedBy: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
    }

    @ViewBuilder
    private func row(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Spacer().frame(height: 7)
        } else if trimmed.hasPrefix("|") {
            tableRow(trimmed)
        } else if trimmed.hasPrefix("• ") || trimmed.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(PlatonColor.muted)
                inline(String(trimmed.dropFirst(2)))
            }
        } else {
            inline(trimmed)
        }
    }

    private func tableRow(_ line: String) -> some View {
        let cells = line.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty || line.contains("||") }
        let isSeparator = cells.allSatisfy { $0.allSatisfy { $0 == "-" || $0 == ":" } }
        return Group {
            if isSeparator {
                Divider().padding(.vertical, 2)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                        inline(cell)
                            .frame(maxWidth: .infinity,
                                   alignment: index == 0 ? .leading : .trailing)
                    }
                }
            }
        }
    }

    /// Patch 632: explicit **bold** parsing. Patch 641:
    /// .bold() is only a trait — the bubble's outer
    /// platonFont (an explicit-weight .font, .medium)
    /// flattened it, so headings like Weight/Check-ins/
    /// DEXA still rendered medium on the phone. Each run
    /// now carries its own explicit segment font, which
    /// wins over the ancestor environment font: bold for
    /// **marked** runs, medium otherwise, both at the
    /// locked body size. The outer font stays — it still
    /// styles the user bubble and the • markers.
    private func inline(_ text: String) -> Text {
        let parts = text.components(separatedBy: "**")
        guard parts.count > 1 else {
            return Text(text)
                .font(.system(size: PlatonType.body, weight: .medium))
        }
        var result = Text("")
        for (index, part) in parts.enumerated() where !part.isEmpty {
            result = result + Text(part)
                .font(.system(size: PlatonType.body,
                              weight: index % 2 == 1 ? .bold : .medium))
        }
        return result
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
    /// Patch 515: live-workout context, when the caller
    /// passes it (see PhilosopherStubView).
    var contextExerciseName: String?
    var contextTargetReps: Int?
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

    static func answer(
        question: String, data: PhilosopherData, now: Date,
        previousQuestion: String? = nil
    ) -> String {
        let words = normalizedWords(tokenize(question))
        guard !words.isEmpty else {
            return "Ask a question above, or tap an example — for instance “How much did I eat yesterday?”, “What is my weight trend?”, or “What was my last workout?”"
        }
        // Patch 515: a follow-up ("And yesterday?", "What
        // about water?") borrows the previous question's topic
        // instead of starting from zero. Anything that carries
        // its own topic is answered as written.
        let effective = followUpWords(current: words, previous: previousQuestion) ?? words
        let ctx = Context(
            words: effective,
            raw: effective == words ? question.lowercased() : effective.joined(separator: " "),
            data: data, now: now)

        // Patch 515: medical gate first, widened past the old
        // five words. Red-flag symptoms get seek-care wording;
        // ordinary pain words get the clinician line. Neither
        // diagnoses anything. "No pain" no longer triggers it.
        if let reply = medicalAnswer(ctx) { return reply }

        // Patch 630: "Be detailed" / "more detail" expands
        // the previous topic. It used to fall through every
        // route to the could-not-match wall (Dec 29 phone
        // screenshot) — the exact opposite of detailed.
        if isDetailRequest(words) {
            return detailedAnswer(words: words, data: data, now: now,
                                  previousQuestion: previousQuestion)
        }
        // Patch 630: greetings and "what can you do" are
        // basic questions too; they get a short hello and
        // examples, never the wall.
        // Patch 632: meta questions about the philosopher
        // himself ("Why didn't you give me the response
        // exactly how I asked it?") get an honest answer
        // about the on-device router, not the fallback.
        if let reply = metaAnswer(ctx) { return reply }
        if let reply = greetingAnswer(words) { return reply }
        // Patch 630: status-report intent before broad
        // keywords — "status report of the last 8 days"
        // carries no topic word the old router knew, so it
        // fell to the wall too.
        if isStatusRequest(ctx) { return statusReportAnswer(ctx) }

        // Patch 515: a date he cannot pin down ("a few days
        // ago", "last weekend") gets an honest clarification,
        // never a confident answer for today.
        if let reply = vagueDateAnswer(ctx) { return reply }

        // Patch 629: a clearly general question ("What is
        // progressive overload?", "How much protein per
        // pound?") gets the built-in science answer before a
        // broad data keyword (workout, protein, water) can
        // claim it and read back a log. Anything carrying a
        // personal marker (my, today, logged, trend…) skips
        // this gate, so personal-data answers keep priority.
        if isGeneralKnowledgeQuestion(ctx),
           let reply = guidanceAnswer(ctx) { return reply }
        if let reply = dataAnswer(ctx) { return presented(reply) }
        if let reply = guidanceAnswer(ctx) { return reply }
        // Patch 630: short fallback. The old wall listed
        // ten example questions; three is enough to retry.
        return "I didn’t catch that one. Try “Status report for the last 7 days”, “How much protein yesterday?”, or “What is progressive overload?”"
    }

    /// Patch 631: presentation pass for long plain answers —
    /// first sentence as the lead, the rest as short
    /// bullets. Short or already-structured answers pass
    /// through untouched; numbers never change.
    static func presented(_ answer: String) -> String {
        guard answer.count > 240, !answer.contains("\n") else { return answer }
        let sentences = answer
            .replacingOccurrences(of: ". ", with: ".\u{1}")
            .components(separatedBy: "\u{1}")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard sentences.count >= 3 else { return answer }
        return ([sentences[0], ""] + sentences.dropFirst().map { "• \($0)" })
            .joined(separator: "\n")
    }

    static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// Patch 515: widen his ears a little — common synonyms
    /// and the typos people actually type, mapped to the
    /// keyword the router already knows. Question words only;
    /// exercise names are never rewritten.
    static func normalizedWords(_ words: [String]) -> [String] {
        let synonyms: [String: String] = [
            "protien": "protein", "protiens": "protein", "proteins": "protein",
            "caloires": "calories", "calorie": "calories", "cals": "calories",
            "consume": "eat", "consumed": "eat", "consuming": "eat",
            "intake": "eat", "burnt": "burned",
            "hydrating": "hydration", "weighin": "weigh", "weighins": "weigh",
            "checkins": "checkin", "workouts": "workout",
            "hitting": "hit", "drinking": "drink",
            "weighing": "weigh", "details": "detail",
            "reps": "reps", "rep": "reps",
        ]
        return words.map { synonyms[$0] ?? $0 }
    }

    /// Patch 515: one-question follow-up memory. Returns the
    /// merged word list when the current question is clearly a
    /// follow-up — it starts with "and"/"what about", or it
    /// carries a date but no topic of its own ("Yesterday?").
    /// A question with its own topic returns nil and is
    /// answered exactly as written.
    static func followUpWords(current: [String], previous: String?) -> [String]? {
        guard let previous else { return nil }
        let prev = normalizedWords(tokenize(previous))
        guard !prev.isEmpty else { return nil }
        let dateWords: Set<String> = [
            "today", "yesterday", "tomorrow", "tonight", "week", "month",
            "last", "past", "this", "ago", "night", "monday", "tuesday",
            "wednesday", "thursday", "friday", "saturday", "sunday",
        ]
        let topicWords: Set<String> = [
            "protein", "calories", "carbs", "fat", "fiber", "sugar",
            "sodium", "water", "hydration", "weight", "weigh", "trend",
            "workout", "dexa", "streak", "target", "targets", "goal",
            "steps", "cardio", "food", "eat", "ate", "sleep", "sore",
        ]
        let startsFollowUp = current.first == "and"
            || Array(current.prefix(2)) == ["what", "about"]
            || Array(current.prefix(2)) == ["how", "about"]
        let dateOnly = current.contains { dateWords.contains($0) }
            && !current.contains { topicWords.contains($0) }
        // "What about water?" merges; a longer question with
        // its own topic ("How about my weight trend?") does not.
        let shortTopicSwap = startsFollowUp && current.count <= 4
        guard dateOnly || shortTopicSwap else { return nil }
        let strippedPrev = prev.filter { !dateWords.contains($0) && Int($0) == nil }
        let strippedCurrent = current.filter { $0 != "and" }
        guard !strippedPrev.isEmpty else { return nil }
        return strippedPrev + strippedCurrent
    }

    /// Patch 515: the medical gate. Red-flag phrases (chest
    /// pain/tightness, breathlessness, fainting, numbness,
    /// slurred speech, and friends) get urgent seek-care
    /// wording; wider pain/injury words get the clinician
    /// line. No diagnosis, no reassurance that it is nothing.
    /// Negated mentions ("no pain", "pain free") are stripped
    /// first so a healthy report still gets its data answer.
    static func medicalAnswer(_ ctx: Context) -> String? {
        var raw = " " + ctx.raw + " "
        for negated in ["no chest pain", "no pain", "pain free", "pain-free",
                        "without pain", "no injury", "not hurt", "no numbness",
                        "not dizzy", "no dizziness"] {
            raw = raw.replacingOccurrences(of: negated, with: " ")
        }
        let redFlags = [
            "chest pain", "chest tightness", "tight chest", "chest pressure",
            "shortness of breath", "short of breath", "difficulty breathing",
            "trouble breathing", "can't breathe", "can t breathe",
            "cannot breathe", "breathless", "passed out", "fainted",
            "fainting", "slurred speech", "face drooping", "blurred vision",
            "vision changes", "severe headache", "worst headache",
            "vomiting blood", "coughing blood", "blood in urine",
            "blood in stool", "racing heart", "heart palpitations",
            "palpitations", "seizure", "unconscious",
        ]
        if redFlags.contains(where: { raw.contains($0) }) {
            return "That can be a sign of something that needs urgent medical care, and I cannot diagnose it. Stop training and get medical help now — call emergency services (911 in the US) or go to an emergency department. Do not try to train through it."
        }
        let triggers: Set<String> = [
            "pain", "painful", "hurt", "hurts", "hurting", "injury",
            "injured", "injuries", "ache", "aches", "aching", "sprain",
            "sprained", "strain", "strained", "swollen", "swelling",
            "bleeding", "fever", "vomiting", "dizzy", "dizziness",
            "lightheaded", "numb", "numbness", "tingling", "faint",
        ]
        if tokenize(raw).contains(where: { triggers.contains($0) }) {
            return "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle. I am not a medical professional, and this is not medical advice."
        }
        return nil
    }

    /// Patch 515: date phrases he cannot resolve to a real
    /// day. Answering today instead would be a correct number
    /// for the wrong day, so he asks for the exact day.
    static func vagueDateAnswer(_ ctx: Context) -> String? {
        let raw = ctx.raw
        let vague = [
            "a few days ago", "couple of days ago", "couple days ago",
            "the other day", "last weekend", "this weekend",
            "a while ago", "some time ago",
        ]
        let dateSensitive = ctx.has([
            "eat", "ate", "food", "protein", "calories", "carbs", "fat",
            "fiber", "sugar", "sodium", "water", "hydration", "drink",
            "drank", "steps", "cardio",
        ])
        if vague.contains(where: { raw.contains($0) }), dateSensitive {
            return "I cannot pin that date down exactly, and I will not guess — answering today instead would give you a real number for the wrong day. Ask with an exact day, like “two days ago”, “last Monday”, or “on Dec 20”."
        }
        if (raw.contains("recently") || raw.contains("lately")), dateSensitive,
           !ctx.has(["today", "yesterday", "week", "month", "ago"]) {
            return "“Recently” is too vague for me to add up honestly. Ask with an exact scope, like “yesterday”, “two days ago”, “this week”, or “the last 7 days”, and I will read that exact period."
        }
        // "on the 20th" with no month named.
        let monthNames: Set<String> = [
            "january", "february", "march", "april", "may", "june", "july",
            "august", "september", "october", "november", "december",
            "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
            "sept", "oct", "nov", "dec",
        ]
        if !ctx.words.contains(where: { monthNames.contains($0) }) {
            for (index, word) in ctx.words.enumerated() where index >= 1 {
                let suffixes = ["st", "nd", "rd", "th"]
                let isOrdinal = suffixes.contains { word.hasSuffix($0) }
                    && Int(word.dropLast(2)) != nil
                if isOrdinal, ctx.words[index - 1] == "on"
                    || (index >= 2 && ctx.words[index - 1] == "the"
                        && ctx.words[index - 2] == "on") {
                    return "Which month do you mean? Ask with the full date, like “on Dec 20”, and I will read that exact day instead of guessing."
                }
            }
        }
        return nil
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

        // Patch 515: relative days he used to miss entirely —
        // each silently answered today before. The label
        // names the exact date he picked, so a wrong pick is
        // visible in the answer instead of silent.
        if ctx.has(["before"]) && ctx.has(["yesterday"]) {
            let start = cal.date(byAdding: .day, value: -2, to: today) ?? today
            return day(-2, "the day before yesterday (\(dateLabel(start)))")
        }
        if ctx.has(["last"]) && ctx.has(["night"]) {
            return day(-1, "last night")
        }
        if let ago = daysAgoScope(ctx, today: today) { return ago }
        if let explicit = explicitDateScope(ctx, today: today) { return explicit }
        if ctx.has(["yesterday"]) { return day(-1, "yesterday") }
        if ctx.has(["today", "tonight", "morning"]) { return day(0, "today") }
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
            "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
            "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "fourteen": 14, "thirty": 30,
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

    /// Patch 515: "two days ago" / "3 days ago" / "a week
    /// ago" / "2 months ago" — a single exact day, labelled
    /// with its date. Nil when no number sits before "ago"
    /// (the vague forms are refused in `vagueDateAnswer`).
    private static func daysAgoScope(_ ctx: Context, today: Date) -> Scope? {
        let numberWords: [String: Int] = [
            "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4,
            "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
            "ten": 10, "eleven": 11, "twelve": 12, "fourteen": 14,
            "fifteen": 15, "twenty": 20, "thirty": 30,
        ]
        let cal = ctx.calendar
        for (index, word) in ctx.words.enumerated() where word == "ago" && index >= 2 {
            let unit = ctx.words[index - 1]
            guard let value = Int(ctx.words[index - 2]) ?? numberWords[ctx.words[index - 2]],
                  value > 0, value <= 366 else { continue }
            let start: Date?
            let label: String
            if unit.hasPrefix("day") {
                start = cal.date(byAdding: .day, value: -value, to: today)
                label = value == 1 ? "yesterday" : "\(value) days ago"
            } else if unit.hasPrefix("week") {
                start = cal.date(byAdding: .day, value: -7 * value, to: today)
                label = value == 1 ? "a week ago" : "\(value) weeks ago"
            } else if unit.hasPrefix("month") {
                start = cal.date(byAdding: .month, value: -value, to: today)
                label = value == 1 ? "a month ago" : "\(value) months ago"
            } else {
                continue
            }
            guard let start else { continue }
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
            return Scope(
                start: start, end: end,
                label: "\(label) (\(dateLabel(start)))", dayCount: 1)
        }
        return nil
    }

    /// Patch 515: an explicit calendar date — "on Dec 20",
    /// "December 20", "20 December", with an optional year.
    /// Without a year it means the most recent occurrence, so
    /// asking in January about "Dec 20" reads last December.
    /// An impossible date (Feb 30) returns nil rather than
    /// rolling into March.
    private static func explicitDateScope(_ ctx: Context, today: Date) -> Scope? {
        let months: [String: Int] = [
            "january": 1, "jan": 1, "february": 2, "feb": 2,
            "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5,
            "june": 6, "jun": 6, "july": 7, "jul": 7,
            "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9,
            "october": 10, "oct": 10, "november": 11, "nov": 11,
            "december": 12, "dec": 12,
        ]
        let cal = ctx.calendar
        for (index, word) in ctx.words.enumerated() {
            guard let month = months[word] else { continue }
            // Day number sits right after ("Dec 20") or right
            // before ("20 Dec") the month name.
            var dayNumber: Int?
            var year: Int?
            if index + 1 < ctx.words.count, let value = Int(ctx.words[index + 1]),
               (1...31).contains(value) {
                dayNumber = value
                if index + 2 < ctx.words.count, let y = Int(ctx.words[index + 2]),
                   (2000...2100).contains(y) { year = y }
            } else if index >= 1, let value = Int(ctx.words[index - 1]),
                      (1...31).contains(value) {
                dayNumber = value
                if index + 1 < ctx.words.count, let y = Int(ctx.words[index + 1]),
                   (2000...2100).contains(y) { year = y }
            }
            guard let dayNumber else { continue }
            var components = DateComponents()
            components.year = year ?? cal.component(.year, from: today)
            components.month = month
            components.day = dayNumber
            guard var date = cal.date(from: components) else { continue }
            // Reject rollovers like Feb 30 becoming Mar 2.
            let roundTrip = cal.dateComponents([.month, .day], from: date)
            guard roundTrip.month == month, roundTrip.day == dayNumber else { continue }
            if year == nil, date > today {
                date = cal.date(byAdding: .year, value: -1, to: date) ?? date
            }
            let start = cal.startOfDay(for: date)
            let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
            return Scope(
                start: start, end: end,
                label: "on \(dateLabel(start))", dayCount: 1)
        }
        return nil
    }

    // MARK: Formatting

    static func whole(_ value: Double) -> String {
        // Patch 737: grouped like everywhere else
        // ("1,930–2,030 Cal", not "1930–2030").
        cappedInt(value.rounded()).formatted()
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
        //
        // Patch 515: the routing traps go first. Each of these
        // used to be claimed by a broad keyword ("target",
        // "goal", "scan", "trend") and answered confidently
        // about the wrong thing.
        // "Why is my target 11 reps?" is a ramp question, not
        // a calorie question.
        if isWhyTargetQuestion(ctx) { return whyTargetAnswer(ctx) }
        // "How do I scan a barcode?" is scanner help; "scan"
        // only means DEXA when no scanner word is present.
        if isScannerQuestion(ctx) { return scannerHelpAnswer(ctx) }
        // "Calories in a banana?" asks about a food, not about
        // today's log — answer honestly instead of reading
        // back what was logged today.
        if isFoodLookupQuestion(ctx) { return foodLookupAnswer(ctx) }
        // A plateau question wants the guidance, not a
        // read-back of the trend numbers.
        if ctx.has(["plateau", "stuck"]) { return guidanceAnswer(ctx) }
        // Patch 630: "What should I train today?" is the
        // program, not the last workout. The old router
        // claimed "train" for workoutAnswer, which read
        // back yesterday's session as today's plan.
        if ctx.has(["should", "supposed", "planned", "scheduled"]),
           ctx.has(["train", "training", "workout", "lift", "exercise"]) {
            return programAnswer(ctx)
        }
        if ctx.has(["what", "whats"]), ctx.has(["today"]),
           ctx.has(["train", "training", "workout"]) {
            return programAnswer(ctx)
        }
        // Patch 630: "How much water should I drink?" is
        // general guidance, not today's logged total.
        if ctx.has(["water", "hydration"]), ctx.has(["should", "need", "enough"]),
           !ctx.has(["today", "yesterday", "logged", "goal", "my"]),
           !ctx.raw.contains("am i") {
            return guidanceAnswer(ctx)
        }
        let nutrientWords = ["protein", "calories", "carbs", "carb", "fat",
                             "fiber", "sugar", "sodium", "macro", "macros"]
        // "Did I hit my protein goal yesterday?" and "protein
        // trend this month?" are food questions; "goal" and
        // "trend" must not claim them for targets/weight.
        if ctx.has(nutrientWords),
           ctx.has(["goal", "hit", "reached", "met", "trend", "yesterday",
                    "today", "week", "month", "ago", "eat", "ate", "eaten",
                    "logged", "left", "remaining", "over"]) {
            return foodAnswer(ctx)
        }
        // "Water goal" and "step goal" belong to their own
        // answers, which already report the goal.
        if ctx.has(["water", "hydration", "hydrated"]),
           ctx.has(["goal", "hit", "reached", "met"]) {
            return hydrationAnswer(ctx)
        }
        if ctx.has(["step", "steps"]), ctx.has(["goal", "hit", "reached", "met"]) {
            return stepsAnswer(ctx)
        }
        // "Calories burned" is cardio, not food eaten.
        if ctx.has(["burned", "burning"]) { return cardioAnswer(ctx) }
        if ctx.has(["dexa", "scan", "bodyfat"]) || (ctx.has(["body"]) && ctx.has(["fat"])) {
            return dexaAnswer(ctx)
        }
        if ctx.has(["streak"]) { return streakAnswer(ctx) }
        if ctx.has(["target", "targets", "goal", "goals", "tdee", "maintenance"])
            || (ctx.has(["how", "many", "much"]) && ctx.has(["should"]) && ctx.has(["eat", "calories", "protein"])) {
            return targetsAnswer(ctx)
        }
        // Sleep guidance ("how much sleep should I get?")
        // before the check-in route claims the word "sleep";
        // soreness guidance when he asks why/what to do,
        // while a plain "am I sore" still reads the check-in.
        if ctx.has(["sleep"]), ctx.has(["should", "need", "recommend", "enough"]) {
            return guidanceAnswer(ctx)
        }
        if ctx.has(["sore", "soreness"]), ctx.has(["why", "should", "help", "normal"]) {
            return guidanceAnswer(ctx)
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
        // Patch 515: a partial name that fits several lifts
        // with no logged history to break the tie ("bench
        // press PR?" before any benching is logged) asks which
        // one, instead of a generic last-workout summary.
        if let ambiguous = ambiguousExerciseAnswer(ctx) {
            return ambiguous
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

    /// Patch 515: a rep-target question — why/ramp/deload/
    /// Previous tied to reps or a target. "What are my
    /// targets?" carries no rep word and stays a calorie
    /// question, as before.
    static func isWhyTargetQuestion(_ ctx: Context) -> Bool {
        let repWords = ["reps", "ramp", "deload", "previous", "overload"]
        if ctx.has(["why"]), ctx.has(repWords + ["target", "targets"]) {
            return true
        }
        if ctx.has(["target", "targets"]), ctx.has(repWords) {
            return true
        }
        if ctx.has(["ramp", "deload", "previous"]),
           ctx.has(["target", "targets", "reps", "why"]) {
            return true
        }
        return false
    }

    /// Patch 515: scanner help. Barcode/label words always
    /// mean the food scanner; a bare "scan" means DEXA only
    /// when he is not asking how to scan something.
    static func isScannerQuestion(_ ctx: Context) -> Bool {
        if ctx.has(["barcode", "barcodes"]) { return true }
        if ctx.has(["scan", "scanner", "scanning"]),
           ctx.has(["how", "label", "meal", "food", "photo", "picture"]) {
            return true
        }
        return false
    }

    static func scannerHelpAnswer(_ ctx: Context) -> String {
        if ctx.has(["label"]) {
            return "To scan a nutrition label: open the Nutrition tab, add food, tap the Scan tile, and choose the label mode. Point the camera at the label, then check every value it read before saving — anything it could not read stays blank for you to fill in."
        }
        if ctx.has(["meal", "photo", "picture"]) {
            return "To scan a meal photo: open the Nutrition tab, add food, tap the Scan tile, and choose the meal mode. It suggests foods from the photo for you to review — treat it as a rough first draft, check each item and portion, and remove anything wrong before logging."
        }
        return "To scan a barcode: open the Nutrition tab, add food, tap the Scan tile, and point the camera at the barcode. A found food opens ready for you to confirm the portion — nothing logs until you save it. If it is not found, the app says so plainly and you can search by name or create the food instead."
    }

    /// Patch 515: "calories in a banana?" — a lookup about a
    /// food itself, not about the log. Guarded so logged-food
    /// questions ("what is in my breakfast today?") never
    /// land here.
    static func isFoodLookupQuestion(_ ctx: Context) -> Bool {
        guard !ctx.has(["logged", "today", "yesterday", "week", "month",
                        "left", "remaining", "ate", "eaten", "my"]) else {
            return false
        }
        let nutrient = ctx.has(["calories", "protein", "carbs", "carb",
                                "fat", "fiber", "sugar", "sodium",
                                "nutrition", "nutrients", "macros"])
        return nutrient && ctx.has(["in", "does", "contain", "contains"])
    }

    static func foodLookupAnswer(_ ctx: Context) -> String {
        // A custom food he saved himself can be answered from
        // his own record; the full food database is not wired
        // into this surface, and inventing a banana's numbers
        // from memory would break the never-guess rule.
        if let inIndex = ctx.words.firstIndex(of: "in") {
            let foodWords = Array(ctx.words.dropFirst(inIndex + 1)).filter {
                !["a", "an", "the", "one", "of"].contains($0)
            }
            if !foodWords.isEmpty,
               let custom = ctx.data.customFoods.first(where: { food in
                   let nameWords = tokenize(food.name)
                   return foodWords.allSatisfy { nameWords.contains($0) }
               }) {
                return "Your saved \(custom.name): \(whole(custom.calories)) Cal, \(whole(custom.protein))g protein, \(whole(custom.carbs))g carbs, \(whole(custom.fat))g fat per \(oneDecimal(custom.servingAmount)) \(custom.servingUnit)."
            }
        }
        return "I cannot look up a single food's nutrition from here yet, and I will not guess it or read back today's log instead. Search the food on the Nutrition tab (or Describe the meal there) and the database row will show its calories and macros before you log anything."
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
        // Patch 515: fiber/sugar/sodium are optional on the
        // record — nil means "not listed", never zero. The
        // answer says how many foods actually list the
        // nutrient instead of reporting a confident 0g.
        func optionalNutrient(
            _ keyPath: KeyPath<FoodEntry, Double?>
        ) -> (value: Double, known: Int) {
            var value = 0.0
            var known = 0
            for entry in entries {
                if let listed = entry[keyPath: keyPath] {
                    value += listed
                    known += 1
                }
            }
            return (value, known)
        }
        let fiberTotal = optionalNutrient(\.fiber)
        let sugarTotal = optionalNutrient(\.sugar)
        let sodiumTotal = optionalNutrient(\.sodium)
        let nutrient: (name: String, value: Double, unit: String, known: Int)? =
            ctx.has(["protein"]) ? ("protein", protein, "g", entries.count)
            : ctx.has(["carbs", "carb"]) ? ("carbs", carbs, "g", entries.count)
            : ctx.has(["fat"]) && !ctx.has(["body"]) ? ("fat", fat, "g", entries.count)
            : ctx.has(["fiber"]) ? ("fiber", fiberTotal.value, "g", fiberTotal.known)
            : ctx.has(["sugar"]) ? ("sugar", sugarTotal.value, "g", sugarTotal.known)
            : ctx.has(["sodium"]) ? ("sodium", sodiumTotal.value, "mg", sodiumTotal.known)
            : nil

        var lines: [String] = []
        if let nutrient, nutrient.known == 0 {
            lines.append("\(whereLabel.philosopherCapitalizedFirst): \(nutrient.name) is not listed for any of the \(countLabel(entries.count, "logged food", "logged foods")), so the total is unknown — not \(whole(0))\(nutrient.unit).")
        } else if let nutrient, nutrient.known < entries.count {
            lines.append("\(whereLabel.philosopherCapitalizedFirst): at least \(whole(nutrient.value))\(nutrient.unit) of \(nutrient.name), from the \(nutrient.known) of \(countLabel(entries.count, "logged food", "logged foods")) that list it. The rest do not list \(nutrient.name), so the true total is unknown and higher than that.")
        } else if let nutrient {
            lines.append("\(whereLabel.philosopherCapitalizedFirst): \(whole(nutrient.value))\(nutrient.unit) of \(nutrient.name), across \(countLabel(entries.count, "logged food", "logged foods")).")
        } else {
            lines.append("\(whereLabel.philosopherCapitalizedFirst) you logged \(whole(calories)) Cal — \(whole(protein))g protein, \(whole(carbs))g carbs, \(whole(fat))g fat, across \(countLabel(entries.count, "food", "foods")).")
        }
        if window.dayCount > 1 {
            let loggedDays = Set(entries.map { ctx.calendar.startOfDay(for: $0.date) }).count
            // Patch 647: an explicit trailing question keeps
            // its calendar window (today included), but prints
            // its dates and says so — it must never be mistaken
            // for the Average-calories metric, which counts
            // complete logged days only (Patch 609).
            let windowEndDay = ctx.calendar.date(
                byAdding: .day, value: -1, to: window.end) ?? window.start
            let includesToday = windowEndDay >= ctx.today
            lines.append("That is \(whole(calories / Double(max(1, loggedDays)))) Cal per logged day (\(countLabel(loggedDays, "day", "days")) with food logged, \(dateLabel(window.start)) – \(dateLabel(windowEndDay))\(includesToday ? ", including today so far" : "")).")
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
        // Patch 515: "Did I hit my protein goal yesterday?"
        // gets a met/not-met verdict against the target, not
        // just the total. Today already gets the remaining
        // line below, so the verdict covers past days.
        if window.dayCount == 1, window.label != "today",
           ctx.has(["goal", "hit", "reached", "met"]),
           let verdict = goalVerdictLine(
               ctx, calories: calories, protein: protein,
               carbs: carbs, fat: fat) {
            lines.append(verdict)
        }
        if window.dayCount == 1, window.label == "today",
           let remaining = remainingLine(ctx, calories: calories, protein: protein, carbs: carbs, fat: fat) {
            lines.append(remaining)
        }
        // Patch 630: "Am I hitting my protein?" over a
        // span gets an average-versus-target verdict, not
        // just a total to divide in his head.
        if window.dayCount > 1, ctx.has(["protein"]),
           ctx.has(["goal", "hit", "reached", "met", "enough", "average", "avg"]),
           let profile = ctx.profile,
           let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: latestWeightLbs(ctx)) {
            let loggedDays = max(1, Set(entries.map { ctx.calendar.startOfDay(for: $0.date) }).count)
            let average = protein / Double(loggedDays)
            if average >= macros.protein {
                lines.append("Average \(whole(average))g protein per logged day — at or above your \(whole(macros.protein))g target.")
            } else {
                lines.append("Average \(whole(average))g protein per logged day — \(whole(macros.protein - average))g under your \(whole(macros.protein))g target.")
            }
        }
        return lines.joined(separator: " ")
    }

    /// Patch 515: met/not-met against the same point targets
    /// the remaining line uses. Nil when targets cannot be
    /// calculated yet — the total above still stands.
    static func goalVerdictLine(
        _ ctx: Context, calories: Double, protein: Double,
        carbs: Double, fat: Double
    ) -> String? {
        guard let profile = ctx.profile else { return nil }
        let weight = latestWeightLbs(ctx)
        if let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: weight) {
            let asked: (name: String, value: Double, target: Double)? =
                ctx.has(["protein"]) ? ("protein", protein, macros.protein)
                : ctx.has(["carbs", "carb"]) ? ("carbs", carbs, macros.carbs)
                : ctx.has(["fat"]) && !ctx.has(["body"]) ? ("fat", fat, macros.fat)
                : nil
            if let asked {
                if asked.value >= asked.target {
                    return "That meets the \(whole(asked.target))g \(asked.name) target, by \(whole(asked.value - asked.target))g."
                }
                return "That is \(whole(asked.target - asked.value))g short of the \(whole(asked.target))g \(asked.name) target."
            }
        }
        if let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: weight) {
            let low = center - 50
            let high = center + 50
            if calories < low {
                return "That is \(whole(low - calories)) Cal below the \(whole(low))–\(whole(high)) Cal target range."
            }
            if calories > high {
                return "That is \(whole(calories - high)) Cal over the \(whole(low))–\(whole(high)) Cal target range."
            }
            return "That is inside the \(whole(low))–\(whole(high)) Cal target range."
        }
        return nil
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
            endDate: ctx.now
        )
    }

    // MARK: Weight

    static func weightAnswer(_ ctx: Context) -> String {
        // Patch 515: future-dated weigh-ins never speak. The
        // target math already ignored them; the spoken answer
        // took the latest row even when it was dated ahead.
        let tomorrow = ctx.calendar.date(byAdding: .day, value: 1, to: ctx.today) ?? ctx.today
        let sorted = ctx.data.weighIns
            .filter { $0.date < tomorrow }
            .sorted { $0.date < $1.date }
        guard let latest = sorted.last else {
            if let profileWeight = ctx.profile?.weightLbs {
                return "No weigh-ins are logged yet. Your profile weight is \(weightLabel(profileWeight, ctx)). Log a weigh-in on the Dashboard and I can track the trend."
            }
            return "No weigh-ins are logged yet, so there is no weight to report. Log one on the Dashboard first."
        }
        var lines = ["Latest weigh-in: \(weightLabel(latest.weightLbs, ctx)) on \(dateLabel(latest.date))."]
        // Patch 515: the app's trend rule exactly — median of
        // the last 7 days (today plus the 6 before it), and
        // only once weigh-ins cover at least 3 distinct days,
        // the same gate `tdeeWeight` uses. One weigh-in is a
        // reading, not a trend, and now says so.
        let cal = ctx.calendar
        let recentStart = cal.date(byAdding: .day, value: -6, to: ctx.today) ?? ctx.today
        let priorStart = cal.date(byAdding: .day, value: -13, to: ctx.today) ?? ctx.today
        let recentEntries = sorted.filter { $0.date >= recentStart }
        let recentDays = Set(recentEntries.map { cal.startOfDay(for: $0.date) }).count
        let prior = sorted.filter { $0.date >= priorStart && $0.date < recentStart }.map(\.weightLbs)
        if recentDays >= 3, let recentMedian = median(recentEntries.map(\.weightLbs)) {
            lines.append("Trend (median of the last 7 days): \(weightLabel(recentMedian, ctx)).")
            if let priorMedian = median(prior) {
                let change = recentMedian - priorMedian
                let direction = abs(change) < 0.05 ? "flat versus"
                    : change > 0 ? "up \(weightLabel(abs(change), ctx)) versus"
                    : "down \(weightLabel(abs(change), ctx)) versus"
                lines.append("That is \(direction) the prior 7 days (\(weightLabel(priorMedian, ctx))).")
            }
        } else if recentDays > 0 {
            let dayPhrase = recentDays == 1 ? "is 1 day" : "are \(recentDays) days"
            lines.append("No trend yet: the trend needs weigh-ins on at least 3 days in the last 7, and there \(dayPhrase) so far.")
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
        // Patch 630: an explicit period with no sessions
        // says so for that period. "How many workouts this
        // week?" used to read back the last workout from
        // whenever, as if it were this week's answer.
        let explicitPeriod = window.dayCount > 1
            || ctx.has(["week", "month", "today", "yesterday"])
        if scoped.isEmpty, explicitPeriod,
           !ctx.has(["latest", "recent"]) {
            var line = "No workouts logged \(window.label)."
            if let last = ctx.data.sessions.filter({
                !$0.exercises.isEmpty && $0.date.dayStart <= ctx.today
            }).max(by: { $0.date < $1.date }) {
                line += " " + sessionSummary(ctx, session: last, prefix: "Last workout")
            }
            return line
        }
        // "Last workout" and a bare workout question read the most
        // recent session even when it is not today. Patch
        // 630: but a multi-day window with sessions lists
        // them — "workouts last 7 days" is not "last
        // workout", even though both carry "last".
        if (ctx.has(["last", "latest", "recent"]) && window.dayCount == 1)
            || scoped.isEmpty {
            guard let last = ctx.data.sessions.filter({
                !$0.exercises.isEmpty && $0.date.dayStart <= ctx.today
            }).max(by: { $0.date < $1.date }) else {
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

    /// Patch 515: the question words that could name a lift,
    /// with shorthand expanded ("rdl" is a Romanian deadlift,
    /// "db" is dumbbell) and question filler removed.
    static func distinctiveExerciseWords(_ ctx: Context) -> [String] {
        let stopwords: Set<String> = [
            "what", "was", "is", "my", "the", "a", "an", "last", "latest",
            "recent", "best", "pr", "prs", "record", "records", "form",
            "how", "do", "i", "did", "for", "of", "on", "in", "heavy",
            "much", "many", "weight", "previous", "target", "targets",
            "why", "reps", "sets", "set", "overload", "ramp", "deload",
            "exercise", "exercises", "workout", "train", "training",
            "lift", "lifted", "session", "sessions", "gym", "show",
            "tell", "me", "about", "and", "or", "with", "at", "to",
            "from", "when", "can", "you", "give", "get", "got", "hit",
            "ever", "all", "time", "personal", "should", "be",
        ]
        let shorthand: [String: [String]] = [
            "rdl": ["romanian", "deadlift"],
            "ohp": ["overhead", "press"],
            "db": ["dumbbell"], "bb": ["barbell"], "kb": ["kettlebell"],
        ]
        var words: [String] = []
        for word in ctx.words where !stopwords.contains(word) && Int(word) == nil {
            words.append(contentsOf: shorthand[word] ?? [word])
        }
        return words
    }

    /// Patch 515: one-typo tolerance for longer words, so
    /// "benhc" still finds the bench. Short words must match
    /// exactly — "row" must never fuzzy-match "low".
    static func exerciseWordMatches(_ asked: String, _ nameWord: String) -> Bool {
        if asked == nameWord { return true }
        guard min(asked.count, nameWord.count) >= 5,
              abs(asked.count - nameWord.count) <= 1 else { return false }
        let a = Array(asked)
        let b = Array(nameWord)
        var edits = 0
        var i = 0
        var j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] {
                i += 1
                j += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                if a.count > b.count {
                    i += 1
                } else if b.count > a.count {
                    j += 1
                } else {
                    i += 1
                    j += 1
                }
            }
        }
        if i < a.count || j < b.count { edits += 1 }
        return edits <= 1
    }

    /// Patch 515: logged-history counts per exercise, merged
    /// duplicate ids folded into their canonical exercise, so
    /// "bench press" can pick the bench variant he actually
    /// trains instead of demanding the full formal name.
    static func exerciseHistoryCounts(_ ctx: Context) -> [String: Int] {
        // Patch 678: the one history engine's identity and
        // cutoff — canonical id only (a same-named different
        // lift is a different lift, as the PR engine reads
        // it), sessions through today, one count per
        // session however many duplicate cards it carries.
        var counts: [String: Int] = [:]
        for session in ctx.data.sessions
        where session.date.dayStart <= ctx.today {
            var seen: Set<String> = []
            for logged in session.exercises {
                let canonical = ExerciseLibrary.canonicalExerciseId(
                    logged.exerciseId)
                if seen.insert(canonical).inserted {
                    counts[canonical, default: 0] += 1
                }
            }
        }
        return counts
    }

    static func exerciseHistoryCount(
        _ exercise: ExerciseEntry, counts: [String: Int]
    ) -> Int {
        counts[ExerciseLibrary.canonicalExerciseId(exercise.id)] ?? 0
    }

    /// Patch 515: every library entry whose name or alias
    /// contains all the distinctive words asked about ("pec
    /// deck", "bench press"), best first: most logged, then
    /// fewest extra name words, then alphabetical.
    static func exerciseCandidates(_ ctx: Context) -> [ExerciseEntry] {
        let asked = distinctiveExerciseWords(ctx)
        guard !asked.isEmpty else { return [] }
        if asked.count == 1,
           !ctx.has(["pr", "prs", "form", "last", "best", "heavy",
                     "record", "records", "previous", "target", "why"]) {
            return []
        }
        let counts = exerciseHistoryCounts(ctx)
        var scored: [(entry: ExerciseEntry, history: Int, extra: Int)] = []
        for entry in ctx.data.exercises {
            let nameWords = tokenize(entry.name)
            let aliasWords = (entry.aliases ?? []).flatMap { tokenize($0) }
            let pool = nameWords + aliasWords
            guard asked.allSatisfy({ word in
                pool.contains { exerciseWordMatches(word, $0) }
            }) else { continue }
            scored.append((
                entry: entry,
                history: exerciseHistoryCount(entry, counts: counts),
                extra: max(0, nameWords.count - asked.count)))
        }
        return scored.sorted {
            if $0.history != $1.history { return $0.history > $1.history }
            if $0.extra != $1.extra { return $0.extra < $1.extra }
            return $0.entry.name < $1.entry.name
        }.map { $0.entry }
    }

    static func matchedExercise(_ ctx: Context) -> ExerciseEntry? {
        guard !ctx.data.exercises.isEmpty else { return nil }
        // Longest library name (or alias) whose words all
        // appear in the question wins, so "incline dumbbell
        // press" beats "press". Patch 515: aliases count too.
        let askedWords = Set(ctx.words + distinctiveExerciseWords(ctx))
        var best: ExerciseEntry?
        var bestLength = 0
        for entry in ctx.data.exercises {
            for candidate in [entry.name] + (entry.aliases ?? []) {
                let nameWords = tokenize(candidate)
                guard nameWords.count >= 2, nameWords.count > bestLength else { continue }
                if nameWords.allSatisfy({ askedWords.contains($0) }) {
                    best = entry
                    bestLength = nameWords.count
                }
            }
        }
        if let best { return best }
        // Patch 515: partial names ("pec deck", "bench
        // press", "RDL"). One candidate, or a clear most-
        // logged winner, answers directly; a tie with no
        // history asks which lift instead of guessing.
        let candidates = exerciseCandidates(ctx)
        guard let top = candidates.first else { return nil }
        if candidates.count == 1 { return top }
        let counts = exerciseHistoryCounts(ctx)
        let topHistory = exerciseHistoryCount(top, counts: counts)
        let secondHistory = exerciseHistoryCount(candidates[1], counts: counts)
        if topHistory > secondHistory { return top }
        // "Pec deck" fits Pec Deck Fly (one extra word) and
        // Reverse Pec Deck Fly (two) — the closer name wins
        // a history tie. Equal closeness still asks.
        if topHistory == secondHistory,
           tokenize(top.name).count < tokenize(candidates[1].name).count {
            return top
        }
        return nil
    }

    /// Patch 515: the honest tie-breaker question when a
    /// partial name fits several lifts and history cannot
    /// pick one.
    static func ambiguousExerciseAnswer(_ ctx: Context) -> String? {
        let candidates = exerciseCandidates(ctx)
        guard candidates.count > 1 else { return nil }
        let names = candidates.prefix(5).map(\.name)
        return "That could be a few lifts: \(names.joined(separator: ", "))\(candidates.count > 5 ? ", and more" : ""). Ask with the full name and I will read that exact exercise back."
    }

    /// Patch 515: one history reader for the exercise and
    /// why-target answers. Patch 678: it is the one
    /// history engine every surface shares — canonical id
    /// only (name/alias matches pulled a different lift's
    /// sessions into this lift's answer, which the PR
    /// engine and Previous never did), duplicate cards in
    /// a session merged, future sessions excluded, order
    /// deterministic.
    static func exerciseHistory(
        _ ctx: Context, exercise: ExerciseEntry
    ) -> [ExerciseHistoryEntry] {
        exerciseHistoryEntries(
            sessions: ctx.data.sessions, exerciseId: exercise.id,
            throughDay: exerciseHistoryCutoffDay(
                contextDay: ctx.now, today: ctx.now))
    }

    static func exerciseAnswer(_ ctx: Context, exercise: ExerciseEntry) -> String {
        var lines: [String] = []
        let history = exerciseHistory(ctx, exercise: exercise)

        // Patch 678: "last" is Previous (most recent entry
        // with a completed set, through today) and "best"
        // is the PR engine's counting sets — warmup/deload
        // sets, future sessions, and 0-load sets on a loaded
        // exercise no longer headline, and bodyweight bests
        // (more reps at zero added weight) are spoken
        // instead of silently omitted.
        if let last = exercisePreviousEntry(history) {
            let done = last.logged.sets.filter(\.isComplete)
            let detail = done.map { set -> String in
                if let seconds = set.seconds, seconds > 0, set.weight <= 0 {
                    return "\(whole(seconds))s"
                }
                // Patch 678: zero added weight reads as
                // bodyweight, not "0 lbs".
                return set.weight > 0
                    ? "\(weightLabel(set.weight, ctx)) × \(set.reps)"
                    : "bodyweight × \(set.reps)"
            }
            // Best counting set by weight, then reps — the
            // heaviest bar of the both-count PR rule.
            let requiresLoad = exerciseRequiresLoad(exercise)
            var best: LoggedSet?
            if !isTimedHold(entry: exercise) {
                for entry in history {
                    for set in entry.logged.sets
                    where prCountingSet(set, requiresLoad: requiresLoad) {
                        if best == nil || set.weight > best!.weight
                            || (set.weight == best!.weight && set.reps > best!.reps) {
                            best = set
                        }
                    }
                }
            }
            func bestLabel(_ set: LoggedSet) -> String {
                set.weight > 0
                    ? "\(weightLabel(set.weight, ctx)) × \(set.reps)"
                    : "bodyweight × \(set.reps)"
            }
            // Patch 515: a PR question leads with the best set
            // and names the definition, instead of burying it
            // under the last session.
            let askedPR = ctx.has(["pr", "prs", "record", "records", "best", "personal"])
            if askedPR, let best {
                lines.append("Best logged \(exercise.name) set: \(bestLabel(best)), across \(countLabel(history.count, "session", "sessions")). A PR beats the best reps at that weight or the heaviest weight from earlier days; the first time you do a lift sets the bar instead.")
            }
            lines.append("Last \(exercise.name): \(dateLabel(last.date)) — \(detail.joined(separator: ", ")).")
            if !askedPR, let best {
                lines.append("Best logged set: \(bestLabel(best)), across \(countLabel(history.count, "session", "sessions")).")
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
                : "\(exercise.name) targets \(primaries.map { muscleDisplayName($0).lowercased() }.joined(separator: ", "))"
            let secondaries = exercise.secondaryMuscles.filter {
                !$0.contains("recovery/mobility")
            }
            if !secondaries.isEmpty {
                form += ", with \(secondaries.map { muscleDisplayName($0).lowercased() }.joined(separator: ", ")) assisting"
            }
            form += ". Equipment: \(exercise.equipment)."
            lines.append(form)
            if !exercise.instructions.isEmpty {
                // Patch 515: the first few steps, not only the
                // first — the full list stays in the Form Guide.
                let steps = exercise.instructions.prefix(3).joined(separator: " ")
                lines.append("Form Guide starts: \(steps)")
            }
        }
        return lines.joined(separator: " ")
    }

    // MARK: Why is my target N reps? (Patch 515)

    /// The ramp percentage for a phase, mirroring the live
    /// workout's rule from the profile settings alone: build
    /// weeks climb from the ramp-start % to the ramp-end % in
    /// the peak week; deload and off weeks have no ramp.
    static func rampPct(
        profile: Profile, mesoPhase: CyclePhase, on date: Date = Date()
    ) -> Double? {
        // Patch 677: percentages effective on `date`.
        let percentages = profile.mesocyclePercentages(on: date)
        guard percentages.rampEnabled else { return nil }
        let week: Int
        switch mesoPhase {
        case .build(let buildWeek): week = buildWeek
        case .peak: week = profile.mesocycleHardWeeks
        case .deload, .off: return nil
        }
        return mesocycleRampRepsPct(
            week: week, hardWeeks: profile.mesocycleHardWeeks,
            startPct: percentages.rampStartRepsPct,
            endPct: percentages.rampEndRepsPct)
    }

    static func pctLabel(_ pct: Double) -> String {
        "\(whole(pct * 100))%"
    }

    /// Patch 515: "Why is my target 11 reps?" used to answer
    /// with calories, because "target" belonged to nutrition
    /// and no ramp intent existed. This explains the target
    /// from the same inputs the live workout uses — mesocycle
    /// phase, the profile percentages, the demonstrated
    /// baseline — and says plainly what it cannot see (the
    /// in-progress workout on screen) instead of guessing.
    static func whyTargetAnswer(_ ctx: Context) -> String {
        let askedReps = ctx.words.compactMap { Int($0) }
            .first { (1...100).contains($0) }
            ?? ctx.data.contextTargetReps
        let exercise = matchedExercise(ctx)
            ?? ctx.data.contextExerciseName.flatMap { name in
                ctx.data.exercises.first {
                    $0.name.lowercased() == name.lowercased()
                }
            }
        var lines: [String] = []

        guard let profile = ctx.profile else {
            return "Rep targets come from your program and mesocycle settings, and no profile is set up yet, so there is no target to explain."
        }
        let mesoOn = profile.mesocycleEnabled && profile.mesocycleStartDate != nil
        let mesoPhase: CyclePhase = mesoOn
            ? phase(
                startDate: profile.mesocycleStartDate!, today: ctx.now,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            : .off

        // The shape of the cycle, in his own settings.
        if mesoOn {
            switch mesoPhase {
            case .build(let week):
                let pct = rampPct(profile: profile, mesoPhase: mesoPhase, on: ctx.now)
                // Patch 677: ramp-off build weeks ask the usual.
                let rampNote = pct.map { ", ramping at \(pctLabel($0)) of your usual reps this week" }
                    ?? ", targets at your usual reps"
                lines.append("You are in build week \(week) of \(profile.mesocycleHardWeeks) hard weeks\(rampNote).")
            case .peak:
                lines.append("You are in peak week, the last of \(profile.mesocycleHardWeeks) hard weeks — targets sit at your usual best plus 1 rep, then the deload follows.")
            case .deload:
                lines.append("You are in deload week — rep targets sit at \(pctLabel(profile.mesocyclePercentages(on: ctx.now).deloadRepsPct)) of your usual reps, so they read low on purpose. Deload is fatigue management, not extra growth.")
            case .off:
                lines.append("Your mesocycle has not started yet, so targets follow your last performance for each exercise.")
            }
            let percentages = profile.mesocyclePercentages(on: ctx.now)
            if percentages.rampEnabled {
                lines.append("The ramp in your settings: week 1 asks \(pctLabel(percentages.rampStartRepsPct)) of your usual reps, climbing to \(pctLabel(percentages.rampEndRepsPct)) at peak\(percentages.rampEndRepsPct >= 0.999 ? " plus 1 rep" : ""), then deload drops to \(pctLabel(percentages.deloadRepsPct)). One target runs the whole week — Monday cannot raise Thursday's, though demonstrating fewer reps earlier in the week caps the rest of that week at what you actually did.")
            } else if mesoPhase != .off {
                // Patch 677: ramp-off shape, stated plainly.
                lines.append("The ramp is off: build weeks ask your usual reps, peak asks your usual plus 1, deload drops to \(pctLabel(percentages.deloadRepsPct)), and the next cycle returns to your usual — the deload's reduced reps never carry over.")
            }
        } else {
            lines.append("No mesocycle is running, so a target simply repeats the best completed working set from the last time you did that exercise. With no history for it, the middle of its rep range stands in.")
        }
        lines.append("Previous is different from the target: Previous is the most recent time you did that exact exercise, on any day, and tapping it copies those sets exactly. In a ramp or deload week the target is scaled from your usual performance, so it can differ from Previous on purpose.")

        guard let exercise else {
            if let askedReps {
                lines.append("You asked about \(askedReps) reps, but I cannot see which exercise is on your screen, so I cannot show that exact maths. Ask with the exercise named — for example “Why is my pec deck target \(askedReps) reps?” — and I will walk through its baseline and percentage.")
            } else {
                lines.append("Name the exercise — for example “Why is my pec deck target 11 reps?” — and I will walk through its exact baseline and percentage.")
            }
            return lines.joined(separator: " ")
        }

        // Exact maths for the named exercise, mirroring the
        // live workout: baseline candidates un-scaled by the
        // week they were performed in, anchored before the
        // current cycle (ramp) or current week (deload).
        let history = exerciseHistory(ctx, exercise: exercise)
        let range = programRepRange(ctx, exercise: exercise)
            ?? defaultRepRange(for: exercise)
        // Patch 678: history is already cut off at today
        // by the one engine; Previous is its most recent
        // entry with a completed set, as live.
        let previous = history.last {
            $0.logged.sets.contains(where: \.isComplete)
        }
        // Patch 676: top working set only, as live.
        let previousBest = previous.flatMap { topSet($0.logged)?.reps }

        guard let range else {
            lines.append("\(exercise.name) has no rep range, so it carries no rep target to explain.")
            return lines.joined(separator: " ")
        }

        var baseline: Int?
        var computed: Int?
        var maths: String?
        // Patch 676: reference load exactly as live —
        // top load of the most recent non-deload session.
        let referenceWeight: Double? = {
            guard mesoOn, let start = profile.mesocycleStartDate else { return nil }
            for entry in history.reversed()
            where entry.date < (ctx.calendar.date(byAdding: .day, value: 1, to: ctx.today) ?? ctx.today) {
                let entryPhase = phase(
                    startDate: start, today: entry.date,
                    hardWeeks: profile.mesocycleHardWeeks,
                    deloadWeeks: profile.mesocycleDeloadWeeks,
                    extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
                if entryPhase != .deload, let top = topSet(entry.logged), top.weight > 0 {
                    return top.weight
                }
            }
            return nil
        }()
        func adjustedBaseline(_ chosen: MesocycleScaledBaseline?) -> Int? {
            chosen.map {
                min(mesocycleLoadAdjustedReps(
                    reps: $0.reps, fromWeight: $0.weight,
                    toWeight: referenceWeight ?? 0),
                    range.upperBound + 2)
            }
        }
        if mesoOn, mesoPhase == .deload, let start = profile.mesocycleStartDate {
            let cutoff = mesocycleCurrentWeekStartDate(
                startDate: start, today: ctx.now,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) ?? ctx.today
            baseline = adjustedBaseline(scaledBaseline(ctx, profile: profile, history: history, before: cutoff, repRange: range))
            let raw = singleRepTarget(
                baselineBestReps: baseline, repRange: range,
                repsPct: profile.mesocyclePercentages(on: ctx.now).deloadRepsPct)
            // Patch 649: every demonstrated session this
            // deload week, best caps — not only the latest.
            let demonstrated: [MesocycleDemonstratedSession] = history.compactMap { entry in
                guard ctx.calendar.startOfDay(for: entry.date)
                        >= ctx.calendar.startOfDay(for: cutoff),
                      entry.date < (ctx.calendar.date(byAdding: .day, value: 1, to: ctx.today) ?? ctx.today),
                      let top = topSet(entry.logged)
                else { return nil }
                return MesocycleDemonstratedSession(
                    bestReps: top.reps, repsPct: nil, inSameWeek: true,
                    weight: top.weight)
            }
            computed = mesocycleRangeClampedTarget(
                mesocycleDeloadTargetAdjusted(
                    rawTarget: raw, demonstrated: demonstrated,
                    repRange: range,
                    deloadRepsPct: profile.mesocyclePercentages(on: ctx.now).deloadRepsPct,
                    baselineWeight: referenceWeight),
                repRange: range)
            let usualPhrase = baseline.map { "your usual \($0) reps" }
                ?? "the middle of the \(range.lowerBound)–\(range.upperBound) range, since no earlier performance anchors it"
            maths = "deload \(pctLabel(profile.mesocyclePercentages(on: ctx.now).deloadRepsPct)) of \(usualPhrase)"
        } else if mesoOn, mesoPhase != .deload, mesoPhase != .off,
                  let start = profile.mesocycleStartDate {
            // Patch 677: hard weeks mirror live ramp-on
            // and ramp-off (usual, peak usual + 1).
            let ramp = rampPct(profile: profile, mesoPhase: mesoPhase, on: ctx.now)
            let pct = ramp ?? 1
            let cutoff = mesocycleCurrentCycleStartDate(
                startDate: start, today: ctx.now,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0) ?? start
            baseline = adjustedBaseline(scaledBaseline(ctx, profile: profile, history: history, before: cutoff, repRange: range))
            let raw = singleRepTarget(
                baselineBestReps: baseline, repRange: range, repsPct: pct,
                overloadReps: (ramp != nil && pct >= 0.999)
                    || (ramp == nil && mesoPhase == .peak) ? 1 : 0)
            let sameWeekStart = mesocycleCurrentWeekStartDate(
                startDate: start, today: ctx.now,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            // Patch 649: every demonstrated session this
            // cycle — best earlier week re-anchors, a
            // later repeat cannot hide it, and a new
            // exercise with no pre-cycle baseline anchors
            // to demonstrated performance both ways.
            let demonstrated: [MesocycleDemonstratedSession] = history.compactMap { entry in
                guard ctx.calendar.startOfDay(for: entry.date)
                        >= ctx.calendar.startOfDay(for: cutoff),
                      entry.date < (ctx.calendar.date(byAdding: .day, value: 1, to: ctx.today) ?? ctx.today),
                      let top = topSet(entry.logged)
                else { return nil }
                let entryPhase = phase(
                    startDate: start, today: entry.date,
                    hardWeeks: profile.mesocycleHardWeeks,
                    deloadWeeks: profile.mesocycleDeloadWeeks,
                    extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
                return MesocycleDemonstratedSession(
                    bestReps: top.reps,
                    repsPct: rampPct(
                        profile: profile, mesoPhase: entryPhase,
                        on: entry.date)
                        ?? (entryPhase == .deload
                            || entryPhase == .off ? nil : 1),
                    inSameWeek: sameWeekStart.map {
                        ctx.calendar.startOfDay(for: entry.date)
                            >= ctx.calendar.startOfDay(for: $0)
                    } ?? false,
                    weight: top.weight,
                    overloadReps: entryPhase == .peak
                        && (rampPct(
                            profile: profile, mesoPhase: entryPhase,
                            on: entry.date) ?? 1) >= 0.999 ? 1 : 0)
            }
            computed = ramp == nil
                ? mesocycleHardWeekTarget(
                    baselineBestReps: baseline, repRange: range,
                    isPeak: mesoPhase == .peak,
                    demonstrated: demonstrated,
                    baselineWeight: referenceWeight)
                : mesocycleRampTargetAdjusted(
                    rawTarget: raw, baselineBestReps: baseline,
                    demonstrated: demonstrated, currentRepsPct: pct,
                    baselineWeight: referenceWeight, repRange: range)
            let usualPhrase = baseline.map { "your usual \($0) reps" }
                ?? (demonstrated.isEmpty
                    ? "the middle of the \(range.lowerBound)–\(range.upperBound) range, since no earlier performance anchors it yet"
                    : "the usual your demonstrated reps this cycle imply, since \(exercise.name) has no pre-cycle baseline")
            maths = ramp == nil
                ? (mesoPhase == .peak
                    ? "\(usualPhrase), plus 1 overload rep for peak week"
                    : "\(usualPhrase) — build weeks ask the usual, so a deload week's reduced reps never carry into this cycle")
                : "\(pctLabel(pct)) of \(usualPhrase)\(pct >= 0.999 ? ", plus 1 overload rep" : "")"
            if let computed, computed < raw {
                maths = (maths ?? "") + ", capped by what you demonstrated earlier this cycle"
            } else if let computed, computed > raw {
                // Patch 617: beating an earlier ramp week
                // re-anchored the usual upward.
                maths = (maths ?? "") + ", raised because you beat an earlier week, which implies a higher usual"
            }
        } else {
            computed = singleRepTarget(
                baselineBestReps: previousBest, repRange: range, repsPct: 1)
            maths = previousBest.map {
                "your best completed working set last time, \($0) reps"
            } ?? "the middle of the \(range.lowerBound)–\(range.upperBound) range, since \(exercise.name) has no logged history yet"
        }

        if let computed, let maths {
            lines.append("For \(exercise.name), the target I calculate is \(computed) reps: \(maths).")
            if let baseline {
                lines.append("That usual \(baseline) is the top working set of your demonstrated performance before this cycle, expressed at the load you are lifting now — pre-mesocycle training counts as the usual directly, a real ramp or deload session is un-scaled so the reduction never compounds, and drop or back-off sets never set it.")
            }
            if let askedReps, askedReps != computed {
                lines.append("You asked about \(askedReps) reps, which does not match the \(computed) I calculate from your logged history. The live workout may be counting sets from the session in progress, which I cannot see from here — if it still reads \(askedReps) after you finish and save, ask again and I will re-check against the saved record.")
            }
        }
        if let previous, let previousBest {
            lines.append("Previous \(exercise.name) was \(dateLabel(previous.date)), top working set \(previousBest) reps.")
        }
        return lines.joined(separator: " ")
    }

    /// Patch 676: top working set of a logged exercise,
    /// exactly as the live workout reads it. Patch 677:
    /// a 0-load set on a loaded exercise is not
    /// demonstrated and never sets the usual.
    static func topSet(_ logged: LoggedExercise) -> MesocycleSetPerformance? {
        mesocycleTopSet(logged.sets.map {
            MesocycleSetPerformance(
                weight: $0.weight, reps: $0.reps,
                type: $0.type, isComplete: $0.isComplete)
        }, requiresLoad: exerciseRequiresLoad(
            ExerciseLibrary.entry(forId: logged.exerciseId)))
    }

    /// Patch 515, reworked in Patch 676: baseline
    /// candidates exactly as the live workout builds
    /// them — top working set per session, each carrying
    /// the percentage it was performed under so the
    /// shared rule can un-scale it (pre-mesocycle
    /// sessions carry 1 and stand as the usual directly).
    static func scaledBaseline(
        _ ctx: Context, profile: Profile,
        history: [ExerciseHistoryEntry], before cutoff: Date,
        repRange: ClosedRange<Int>
    ) -> MesocycleScaledBaseline? {
        guard let start = profile.mesocycleStartDate else { return nil }
        let candidates = history.compactMap { entry -> MesocycleScaledBaselineCandidate? in
            guard let top = topSet(entry.logged) else { return nil }
            let candidatePhase = mesocycleBaselinePhase(
                startDate: start, date: entry.date,
                hardWeeks: profile.mesocycleHardWeeks,
                deloadWeeks: profile.mesocycleDeloadWeeks,
                extraDeloadWeeks: profile.mesocycleDeloadExtensionWeeks ?? 0)
            // Patch 677: percentages in force on the
            // session's date, never today's edit.
            let scalePct: Double = candidatePhase == .deload
                ? profile.mesocyclePercentages(on: entry.date).deloadRepsPct
                : (rampPct(
                    profile: profile, mesoPhase: candidatePhase,
                    on: entry.date) ?? 1)
            return MesocycleScaledBaselineCandidate(
                date: entry.date, bestReps: top.reps,
                phase: candidatePhase, scalePct: scalePct,
                weight: top.weight)
        }
        return mesocycleScaledBaseline(
            candidates: candidates, before: cutoff, repRange: repRange)
    }

    /// Patch 515: the rep range his program actually sets
    /// for the exercise, when it sets one.
    static func programRepRange(
        _ ctx: Context, exercise: ExerciseEntry
    ) -> ClosedRange<Int>? {
        let program = ctx.data.programs.first(where: { $0.isActive })
            ?? ctx.data.programs.first
        guard let program else { return nil }
        // Patch 678: canonical id (a merged duplicate's
        // prescribed range counts, as live), and only when
        // the program prescribes ONE range for the lift.
        // Different ranges on different days are that day's
        // prescription live; with no day in the question,
        // picking the first day's range was arbitrary, so
        // the library default stands in instead.
        let canonicalId = ExerciseLibrary.canonicalExerciseId(exercise.id)
        var ranges: Set<String> = []
        var found: ClosedRange<Int>?
        for day in program.days {
            for entry in day.exercises
            where ExerciseLibrary.canonicalExerciseId(entry.exerciseId)
                == canonicalId {
                if entry.repRangeLower > 0,
                   entry.repRangeUpper >= entry.repRangeLower {
                    ranges.insert(
                        "\(entry.repRangeLower)-\(entry.repRangeUpper)")
                    found = entry.repRangeLower...entry.repRangeUpper
                }
            }
        }
        return ranges.count == 1 ? found : nil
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
            sessionDates: ctx.data.sessions
                .filter { $0.date.dayStart <= ctx.today }
                .map(\.date),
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
                let percentages = profile.mesocyclePercentages(on: ctx.now)
                lines.append("Mesocycle: deload week, \(cycleLabel). \(deloadWeekSummary(weightPct: percentages.deloadWeightPct, setsPct: percentages.deloadSetsPct, repsPct: percentages.deloadRepsPct)) Deload is fatigue management, not extra growth. The next cycle starts when the deload ends.")
            case .off:
                lines.append("Mesocycle is on but has not started yet (starts \(dateLabel(start))).")
            }
        } else if let profile = ctx.profile,
                  profile.mesocyclePausedAt != nil {
            // Patch 677: off is a pause.
            lines.append("Mesocycle is paused — the cycle does not advance while it is off, and turning it on resumes the week you paused in.")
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
            // Patch 644: when the saved split differs from the
            // current rule at the SAME centre, say both and
            // where to update — Ask must not report the stale
            // 124g as if it were the chosen 146g, nor quote
            // recommendation-centre macros as the refresh.
            // Dismissal silences only the Settings card; Ask
            // still states the facts (dismissedKey: nil here).
            if let offer = customMacroRefreshOffer(
                centre: profile.customCalorieCenter,
                protein: profile.customProteinTop,
                carbs: profile.customCarbsTop,
                fat: profile.customFatTop,
                engineVersion: profile.customMacroEngineVersion,
                dismissedKey: nil,
                weightLbs: weight,
                goal: profile.goal) {
                lines.append("Macro targets in use: \(whole(macros.protein))g protein, \(whole(macros.carbs))g carbs, \(whole(macros.fat))g fat — your saved split. At the same \(offer.centre) Cal centre the current protein rule gives \(offer.freshProtein)g / \(offer.freshCarbs)g / \(offer.freshFat)g; Settings → Nutrition targets can update the split without moving your centre.")
            } else {
                lines.append("Macro targets: \(whole(macros.protein))g protein, \(whole(macros.carbs))g carbs, \(whole(macros.fat))g fat.")
            }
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


    // MARK: Status report + detailed follow-up (Patch 630)

    /// Patch 630: status intent — the words Michael
    /// actually used ("status report of the last 8 days",
    /// "be detailed") plus the natural neighbours (recap,
    /// how am I doing, on track, overview, summary over a
    /// span). None of these carried a topic word the old
    /// router knew, so all of them hit the wall.
    static func isStatusRequest(_ ctx: Context) -> Bool {
        let raw = " " + ctx.raw + " "
        let phrases = [" status report ", " status update ",
                       " how am i doing ", " how is it going ",
                       " how s it going ", " am i on track ",
                       " on track ", " recap ", " overview ",
                       " report card ", " progress report ",
                       " show me everything ", " everything ",
                       " how is my progress ", " my progress "]
        if phrases.contains(where: { raw.contains($0) }) { return true }
        if ctx.has(["status", "recap", "overview"]) { return true }
        // "Summary" over a span is a report; a bare
        // "summary today" stays the day summary.
        if ctx.has(["summary", "report"]),
           ctx.has(["week", "month", "last", "past", "days"]) {
            return true
        }
        if ctx.has(["doing"]), ctx.has(["week", "month", "last", "past"]) {
            return true
        }
        return false
    }

    static func isDetailRequest(_ words: [String]) -> Bool {
        let raw = " " + words.joined(separator: " ") + " "
        let phrases = [" be detailed ", " more detail ",
                       " in detail ", " detailed ",
                       " explain more ", " break it down ",
                       " breakdown ", " go deeper ",
                       " elaborate ", " expand on that ",
                       " tell me more ", " more info ",
                       " full detail ", " all the details "]
        // A detail word with its own topic ("detailed
        // protein breakdown last week") still counts: the
        // topic rides along in the same question.
        return phrases.contains { raw.contains($0) }
            || words.contains("detail")
    }

    /// Patch 632: honest meta answers. He is a keyword
    /// router over logged data plus built-in guidance —
    /// not an AI service — so exact-format requests,
    /// open-ended reasoning, and anything outside the
    /// logged data are real limits, said plainly.
    static func metaAnswer(_ ctx: Context) -> String? {
        // Words, not raw: "didn’t" tokenizes to didn + t.
        let raw = " " + ctx.words.joined(separator: " ") + " "
        let whyPhrases = [" why didn t you ", " why did you not ",
                          " why can t you ", " why cant you ",
                          " exactly how i asked ", " exactly as i asked ",
                          " not what i asked ", " you didn t answer ",
                          " you did not answer ", " wrong answer ",
                          " that s not right ", " thats not right "]
        if whyPhrases.contains(where: { raw.contains($0) }) {
            return """
            **Fair question — here's the honest limit**

            • I'm not an AI service like ChatGPT. I'm a keyword router on this phone: I match your words to topics, then read your logged data and built-in guidance.
            • So I can miss the exact format or sections you asked for, and I can't reason freely or browse anything.
            • What I do honor: named sections (weight, macros, fiber, micronutrients), named periods (last 8 days), and "be detailed" follow-ups.
            • If I get it wrong, name the section and period again — "Status report, last 8 days, weight and fiber only" — and I'll stick to that.
            """
        }
        let limitPhrases = [" your limitations ", " limitations ",
                            " what are your limits ", " what can t you do ",
                            " what cant you do ", " are you ai ",
                            " are you chatgpt ", " are you an ai ",
                            " how do you work ", " how does this work "]
        if limitPhrases.contains(where: { raw.contains($0) }) {
            return """
            **What I am — and my limits**

            • On-device only: no AI service, no network, nothing leaves this phone.
            • I answer from your logged data (food, weight, workouts, water, DEXA, check-ins) plus built-in training/nutrition guidance.
            • I match keywords, so unusual phrasing can miss; I can't diagnose, guess unlogged food, or invent numbers that weren't listed.
            • Named sections and periods I honor exactly; open-ended advice beyond the built-in guidance is beyond me.
            """
        }
        if raw.contains(" what can you do ") || raw.contains(" what do you know ") {
            return """
            **What I can do**

            • **Status reports** — "Status report, last 8 days, weight, macros, fiber and micronutrients"
            • **Your logs** — protein yesterday, weight trend, last workout, water today, last DEXA, targets
            • **Follow-ups** — "Be detailed", "And yesterday?"
            • **General guidance** — progressive overload, protein per pound, RIR, deloads, sleep

            All from your logged data and built-in guidance, on this phone. No AI service, no network.
            """
        }
        return nil
    }

    /// Patch 630: greetings / help / who-are-you. Short,
    /// friendly, three examples — never the wall.
    static func greetingAnswer(_ words: [String]) -> String? {
        let raw = " " + words.joined(separator: " ") + " "
        let greetings = [" hi ", " hello ", " hey ",
                         " good morning ", " good afternoon ",
                         " good evening ", " thanks ",
                         " thank you ", " who are you ",
                         " what can you do ", " help ",
                         " what do you know "]
        guard greetings.contains(where: { raw.contains($0) }),
              words.count <= 6 else { return nil }
        return "Hey — I answer from your logged data and built-in training/nutrition guidance, right on this phone. Try “Status report for the last 7 days”, “How much protein yesterday?”, or “What should I train today?”"
    }

    /// Patch 630: the status window. An explicit span
    /// ("last 8 days", "this week", "last month") is
    /// honoured; no period named means the last 7 days,
    /// never just today.
    static func statusWindow(_ ctx: Context) -> Scope {
        let window = scope(ctx)
        if window.dayCount > 1 { return window }
        if ctx.has(["today", "yesterday", "tomorrow"]) { return window }
        let cal = ctx.calendar
        let end = cal.date(byAdding: .day, value: 1, to: ctx.today) ?? ctx.today
        let start = cal.date(byAdding: .day, value: -7, to: end) ?? ctx.today
        return Scope(start: start, end: end,
                     label: "the last 7 days", dayCount: 7)
    }

    /// Patch 630: detailed multi-line status report —
    /// weight trend, intake/protein versus target,
    /// workouts, water, check-ins, and the latest DEXA
    /// when one exists. Every number is summed from the
    /// records in the window; a section with no records
    /// says so instead of vanishing or guessing.
    /// Patch 632: sections named in a status ask.
    /// Empty means the full report; non-empty means
    /// exactly those sections, in report order.
    static func requestedStatusSections(_ ctx: Context) -> Set<String> {
        var sections: Set<String> = []
        if ctx.has(["weight", "weigh", "weighins", "weighin"]) { sections.insert("weight") }
        if ctx.has(["nutrition", "macro", "macros", "food", "calories",
                    "protein", "carbs", "carb", "fat", "fiber", "fibre",
                    "micronutrient", "micronutrients", "micros",
                    "vitamin", "vitamins", "mineral", "minerals",
                    "sugar", "sodium"]) { sections.insert("food") }
        if ctx.has(["workout", "training", "exercise", "exercises", "cardio"]) {
            sections.insert("workouts")
        }
        if ctx.has(["water", "hydration", "drink", "drinks"]) { sections.insert("water") }
        if ctx.has(["checkin", "checkins", "sleep", "soreness"]) { sections.insert("checkins") }
        if ctx.has(["dexa", "scan", "bodyfat"]) { sections.insert("dexa") }
        // A bare "status report last 8 days" names none.
        return sections
    }

    static func statusReportAnswer(_ ctx: Context) -> String {
        let window = statusWindow(ctx)
        let cal = ctx.calendar
        var lines: [String] = []
        let endDay = cal.date(byAdding: .day, value: -1, to: window.end) ?? window.start
        // Patch 631: verdict first, then bold sections
        // with blank lines — ChatGPT-style, no wall.
        // Patch 632: honor named sections exactly. The
        // Dec 29 ask named Weight, Nutrition macros,
        // Fiber and micronutrients; the report gave every
        // section and omitted fiber/micros. When sections
        // are named, only those print (no verdict either).
        let requested = requestedStatusSections(ctx)
        lines.append("**Status report — \(window.label)**")
        lines.append("\(dateLabel(window.start)) – \(dateLabel(endDay))")
        // Patch 647: the food average is the Patch 609
        // Average-calories metric, not a calendar-window
        // average. A trailing "last N days" report (the
        // default last 7 included) reads its food — verdict,
        // table, fiber/micros, range and protein verdicts —
        // from the shared lastCompleteLoggedDays selection:
        // today excluded, 0-Cal and unlogged days skipped,
        // reaching back for N logged days. That is why this
        // now matches Progress exactly (Dec 29: 2,216 over
        // Dec 22-28, not 2,237 over Dec 23-29 with today in).
        // The header window still drives weight, workouts,
        // water, and check-ins, where today belongs. An
        // explicit calendar period (today, yesterday, this /
        // last week or month) keeps its calendar food window.
        let usesCompleteLoggedDays = window.label.hasPrefix("the last ")
            && window.label.hasSuffix(" days")
        let completeFood: CompleteLoggedDays?
        let statusFood: [FoodEntry]
        if usesCompleteLoggedDays {
            var totalsByDay: [Date: Double] = [:]
            for entry in ctx.data.food {
                totalsByDay[cal.startOfDay(for: entry.date), default: 0]
                    += entry.calories
            }
            let selection = lastCompleteLoggedDays(
                dayTotals: totalsByDay, today: ctx.today,
                count: window.dayCount, calendar: cal)
            completeFood = selection
            let selectedDays = Set(selection.dates)
            statusFood = ctx.data.food.filter {
                selectedDays.contains(cal.startOfDay(for: $0.date))
            }
        } else {
            completeFood = nil
            statusFood = ctx.data.food.filter { window.contains($0.date) }
        }
        let statusFoodDays = completeFood?.days
            ?? Set(statusFood.map { cal.startOfDay(for: $0.date) }).count
        if requested.isEmpty {
        lines.append("")
        lines.append("**Verdict**")
        let verdictSessions = ctx.data.sessions.filter { window.contains($0.date) && !$0.exercises.isEmpty }
        if statusFood.isEmpty && verdictSessions.isEmpty {
            lines.append(completeFood != nil
                && ctx.data.food.contains { window.contains($0.date) }
                ? "• No complete logged days yet — today is not counted until the day is over."
                : "• Nothing logged in this window yet.")
        } else {
            if !statusFood.isEmpty {
                let days = max(1, statusFoodDays)
                let avg = completeFood?.averageCalories
                    ?? statusFood.reduce(0) { $0 + $1.calories } / Double(days)
                var verdict = completeFood != nil
                    ? "• Averaging **\(whole(avg)) Cal** over \(countLabel(days, "complete logged day", "complete logged days"))"
                    : "• Averaging **\(whole(avg)) Cal** over \(countLabel(days, "logged day", "logged days"))"
                if let profile = ctx.profile,
                   let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: latestWeightLbs(ctx)) {
                    verdict += avg > center + 50 ? " — over your range."
                        : avg < center - 50 ? " — under your range."
                        : " — inside your range."
                } else { verdict += "." }
                lines.append(verdict)
            }
            lines.append("• **\(countLabel(verdictSessions.count, "workout", "workouts"))** logged.")
        }
        }
        if requested.isEmpty || requested.contains("weight") {
        lines.append("")
        lines.append("**Weight**")

        // Weight: latest in window, change across it, and
        // the app trend (median last 7 vs prior 7).
        let weighIns = ctx.data.weighIns
            .filter { window.contains($0.date) }
            .sorted { $0.date < $1.date }
        if let latest = weighIns.last {
            var line = "• Latest **\(weightLabel(latest.weightLbs, ctx))** on \(dateLabel(latest.date))"
            if let first = weighIns.first, weighIns.count > 1 {
                let change = latest.weightLbs - first.weightLbs
                line += ", \(change >= 0 ? "+" : "")\(oneDecimal(change)) lbs across \(countLabel(weighIns.count, "weigh-in", "weigh-ins")) in the window"
            } else {
                line += " (\(countLabel(weighIns.count, "weigh-in", "weigh-ins")) in the window)"
            }
            lines.append(line + ".")
            let recentStart = cal.date(byAdding: .day, value: -6, to: ctx.today) ?? ctx.today
            let priorStart = cal.date(byAdding: .day, value: -13, to: ctx.today) ?? ctx.today
            let recent = ctx.data.weighIns.filter { $0.date >= recentStart && $0.date < window.end }
            let recentDays = Set(recent.map { cal.startOfDay(for: $0.date) }).count
            if recentDays >= 3, let trend = median(recent.map(\.weightLbs)) {
                var trendLine = "• Trend **\(weightLabel(trend, ctx))** (median, last 7 days)"
                let prior = ctx.data.weighIns
                    .filter { $0.date >= priorStart && $0.date < recentStart }
                    .map(\.weightLbs)
                if let priorMedian = median(prior) {
                    let change = trend - priorMedian
                    trendLine += ", \(abs(change) < 0.05 ? "flat" : (change > 0 ? "up" : "down") + " " + weightLabel(abs(change), ctx)) versus the prior 7 days (\(weightLabel(priorMedian, ctx)))"
                }
                lines.append(trendLine + ".")
            }
        } else {
            lines.append("• No weigh-ins logged.")
        }
        // Patch 632: weight named in the ask lists every
        // weigh-in in the window, date + weight.
        if requested.contains("weight"), !weighIns.isEmpty {
            lines.append("")
            lines.append("| Date | Weight |")
            lines.append("|---|---|")
            for entry in weighIns {
                lines.append("| \(dateLabel(entry.date)) | **\(weightLabel(entry.weightLbs, ctx))** |")
            }
        }
        }

        // Food: logged days, averages per logged day, and
        // the verdict against the calorie range and the
        // protein target. Averages divide by logged days,
        // never by the whole window — an unlogged day is
        // unknown, not zero.
        if requested.isEmpty || requested.contains("food") {
        lines.append("")
        lines.append("**Food**")
        let food = statusFood
        if food.isEmpty {
            lines.append(completeFood != nil
                && ctx.data.food.contains { window.contains($0.date) }
                ? "• No complete logged days yet — today is not counted until the day is over."
                : "• Nothing logged.")
        } else {
            let loggedDays = max(1, statusFoodDays)
            let calories = food.reduce(0) { $0 + $1.calories }
            let protein = food.reduce(0) { $0 + $1.protein }
            let carbs = food.reduce(0) { $0 + $1.carbs }
            let fat = food.reduce(0) { $0 + $1.fat }
            if let selection = completeFood,
               let firstDay = selection.dates.first,
               let lastDay = selection.dates.last {
                // Patch 647: the Food section names its own
                // complete days, which differ from the header
                // window by design (today excluded).
                lines.append("Last \(countLabel(selection.days, "complete logged day", "complete logged days")) (\(dateLabel(firstDay)) – \(dateLabel(lastDay)); today not counted until the day is over, days with no food skipped)")
                lines.append("Logged \(countLabel(selection.days, "complete day", "complete days")) · \(whole(calories)) Cal total")
            } else {
                lines.append("Logged \(loggedDays) of \(window.dayCount) days · \(whole(calories)) Cal total")
            }
            lines.append("")
            lines.append("| Per logged day | Average |")
            lines.append("|---|---|")
            lines.append("| Calories | **\(whole(calories / Double(loggedDays))) Cal** |")
            lines.append("| Protein | **\(whole(protein / Double(loggedDays)))g protein** |")
            lines.append("| Carbs | \(whole(carbs / Double(loggedDays)))g |")
            lines.append("| Fat | \(whole(fat / Double(loggedDays)))g |")
            // Patch 632: fiber + micronutrients, listed
            // values only. Nil means not listed, never
            // zero — averages are listed totals per logged
            // day with completeness, so a partial average
            // reads as a floor, not a fact. Nothing invented.
            let fiberListed = food.compactMap(\.fiber)
            if fiberListed.isEmpty {
                lines.append("| Fiber | not listed |")
            } else {
                lines.append("| Fiber | **\(whole(fiberListed.reduce(0, +) / Double(loggedDays)))g** |")
            }
            lines.append("")
            lines.append("**Fiber & micronutrients**")
            lines.append("Listed on \(fiberListed.count) of \(food.count) foods for fiber; averages below are listed totals per logged day.")
            lines.append("")
            lines.append("| Nutrient | Avg/day | Listed |")
            lines.append("|---|---|---|")
            let nutrients: [(String, KeyPath<FoodEntry, Double?>, String)] = [
                ("Fiber", \.fiber, "g"), ("Sugar", \.sugar, "g"),
                ("Sodium", \.sodium, "mg"), ("Cholesterol", \.cholesterol, "mg"),
                ("Vitamin C", \.vitaminC, "mg"), ("Vitamin D", \.vitaminD, "mcg"),
                ("Vitamin B12", \.vitaminB12, "mcg"), ("Calcium", \.calcium, "mg"),
                ("Iron", \.iron, "mg"), ("Magnesium", \.magnesium, "mg"),
                ("Potassium", \.potassium, "mg"), ("Zinc", \.zinc, "mg"),
            ]
            for (name, keyPath, unit) in nutrients {
                let listed = food.compactMap { $0[keyPath: keyPath] }
                if listed.isEmpty {
                    lines.append("| \(name) | not listed | 0/\(food.count) |")
                } else {
                    let average = listed.reduce(0, +) / Double(loggedDays)
                    let value = average < 10 ? oneDecimal(average) : whole(average)
                    lines.append("| \(name) | **\(value) \(unit)** | \(listed.count)/\(food.count) |")
                }
            }
            if let profile = ctx.profile,
               let center = PlatonTargets.calorieCenter(profile: profile, weightLbs: latestWeightLbs(ctx)) {
                let average = calories / Double(loggedDays)
                let low = center - 50
                let high = center + 50
                lines.append("")
                if average < low {
                    lines.append("• **\(whole(low - average)) Cal under** your \(whole(low))–\(whole(high)) Cal range.")
                } else if average > high {
                    lines.append("• **\(whole(average - high)) Cal over** your \(whole(low))–\(whole(high)) Cal range.")
                } else {
                    lines.append("• Inside your \(whole(low))–\(whole(high)) Cal range.")
                }
                if let macros = PlatonTargets.macroTargets(profile: profile, weightLbs: latestWeightLbs(ctx)) {
                    let proteinAverage = protein / Double(loggedDays)
                    lines.append(proteinAverage >= macros.protein
                        ? "• Protein meets your **\(whole(macros.protein))g** target."
                        : "• Protein **\(whole(macros.protein - proteinAverage))g under** your \(whole(macros.protein))g target.")
                }
            }
        }
        }

        // Workouts + cardio in the window.
        if requested.isEmpty || requested.contains("workouts") {
        lines.append("")
        lines.append("**Workouts**")
        let sessions = ctx.data.sessions
            .filter { window.contains($0.date) && !$0.exercises.isEmpty }
            .sorted { $0.date < $1.date }
        if sessions.isEmpty {
            lines.append("• None logged.")
        } else {
            lines.append("**\(countLabel(sessions.count, "session", "sessions"))**")
            for session in sessions {
                lines.append("• \(session.workoutName) — \(dateLabel(session.date))")
            }
            let volume = sessions.reduce(0) { $0 + $1.workingVolume }
            if volume > 0 {
                lines.append("• Working volume **\(whole(volume)) lbs** total.")
            }
        }
        let cardio = ctx.data.activities.filter { window.contains($0.date) }
        if !cardio.isEmpty {
            lines.append("• Cardio: **\(countLabel(cardio.count, "entry", "entries"))** — \(cardio.map { activitySummary($0) }.joined(separator: "; ")).")
        }

        }

        // Water versus goal.
        if requested.isEmpty || requested.contains("water") {
        lines.append("")
        lines.append("**Water**")
        let drinks = ctx.data.hydration.filter { window.contains($0.date) }
        if drinks.isEmpty {
            lines.append("• No drinks logged.")
        } else {
            let loggedDays = max(1, Set(drinks.map { cal.startOfDay(for: $0.date) }).count)
            let total = drinks.reduce(0) { $0 + $1.amountOz }
            var line = "• Average **\(whole(total / Double(loggedDays))) oz/day** (\(whole(total)) oz total, \(loggedDays) of \(window.dayCount) days logged)"
            if let goal = ctx.profile?.hydrationGoalOz, goal > 0 {
                let average = total / Double(loggedDays)
                line += average >= goal
                    ? ", at or above your \(whole(goal)) oz goal."
                    : ", \(whole(goal - average)) oz under your \(whole(goal)) oz goal."
            } else {
                line += "."
            }
            lines.append(line)
        }

        }

        // Check-ins: daily count + averages in window, and
        // the latest weekly verdict.
        if requested.isEmpty || requested.contains("checkins") {
        lines.append("")
        lines.append("**Check-ins**")
        let daily = ctx.data.dailyCheckIns.filter { entry in
            entry.date.map { window.contains($0) } ?? false
        }
        if daily.isEmpty {
            lines.append("• Daily: none in the window.")
        } else {
            var parts = ["\(countLabel(daily.count, "check-in", "check-ins"))"]
            let soreness = daily.map(\.soreness).filter { $0 > 0 }
            if !soreness.isEmpty {
                parts.append("average soreness \(oneDecimal(Double(soreness.reduce(0, +)) / Double(soreness.count)))/5")
            }
            let sleeps = daily.compactMap(\.sleepHours).filter { $0 > 0 }
            if !sleeps.isEmpty {
                parts.append("average sleep \(oneDecimal(sleeps.reduce(0, +) / Double(sleeps.count))) hours")
            }
            lines.append("• Daily: \(parts.joined(separator: " · ")).")
        }
        if let weekly = ctx.data.checkIns.max(by: { $0.weekStartDate < $1.weekStartDate }) {
            lines.append("• Weekly (\(dateLabel(weekly.weekStartDate))): \(weekly.verdict)")
        }

        }

        // DEXA: latest scan, labelled with its date so an
        // older scan is never read as this window's result.
        if requested.isEmpty || requested.contains("dexa"),
           let dexa = ctx.data.dexa.max(by: { $0.date < $1.date }) {
            var parts = [weightLabel(dexa.weightLbs, ctx)]
            if let bf = dexa.bodyFatPct { parts.append("\(oneDecimal(bf))% body fat") }
            if let lean = dexa.leanMassLbs { parts.append("lean \(weightLabel(lean, ctx))") }
            lines.append(""); lines.append("**DEXA**"); lines.append("• Last scan \(dateLabel(dexa.date)) — \(parts.joined(separator: ", ")).")
        }

        return lines.joined(separator: "\n")
    }

    /// Patch 630: "Be detailed" expands the previous
    /// topic instead of starting over. A food/protein
    /// topic gets the per-day breakdown plus the status
    /// context; a status topic re-runs the report; any
    /// other topic re-answers in full and appends the
    /// status report for its window. No previous topic
    /// means a detailed status report for the last 7
    /// days — still never the wall.
    static func detailedAnswer(
        words: [String], data: PhilosopherData, now: Date,
        previousQuestion: String?
    ) -> String {
        // A topic named in the same breath wins
        // ("be detailed about my protein last week").
        let topicWords = words.filter {
            !["be", "detailed", "detail", "more", "explain",
              "break", "it", "down", "breakdown", "go",
              "deeper", "elaborate", "expand", "on", "that",
              "tell", "me", "full", "all", "the", "info",
              "about", "please"].contains($0)
        }
        let source: String?
        if topicWords.count >= 2 {
            source = topicWords.joined(separator: " ")
        } else {
            source = previousQuestion
        }
        guard let source, !source.isEmpty else {
            let ctx = Context(words: ["status", "report", "last", "7", "days"],
                              raw: "status report last 7 days",
                              data: data, now: now)
            return statusReportAnswer(ctx)
        }
        let sourceWords = normalizedWords(tokenize(source))
        let ctx = Context(words: sourceWords,
                          raw: source.lowercased(),
                          data: data, now: now)
        if isStatusRequest(ctx) {
            return statusReportAnswer(ctx)
        }
        var lines: [String] = []
        // Per-day food breakdown: the Dec 29 case was
        // protein over 8 days, answered with one total.
        // Detailed means each day's number, then the
        // average against target.
        let window = statusWindow(ctx)
        let food = data.food.filter { window.contains($0.date) }
        if ctx.has(["protein", "calories", "carbs", "carb", "fat",
                    "food", "eat", "ate", "meal", "meals", "macro", "macros"]),
           !food.isEmpty {
            let cal = ctx.calendar
            lines.append("**Detailed — \(window.label), day by day**")
            lines.append("")
            lines.append("| Day | Cal | Protein | Carbs | Fat |")
            lines.append("|---|---|---|---|---|")
            var day = window.start
            while day < window.end {
                let next = cal.date(byAdding: .day, value: 1, to: day) ?? window.end
                let entries = food.filter { $0.date >= day && $0.date < next }
                // Patch 647: today's calendar row stays, but
                // says "today so far" so it cannot be read as
                // a complete day in the average below.
                let dayLabel = day >= ctx.today
                    ? "\(dateLabel(day)) (today so far)" : dateLabel(day)
                if entries.isEmpty {
                    lines.append("| \(dayLabel) | — | — | — | — |")
                } else {
                    let calories = entries.reduce(0) { $0 + $1.calories }
                    let protein = entries.reduce(0) { $0 + $1.protein }
                    let carbs = entries.reduce(0) { $0 + $1.carbs }
                    let fat = entries.reduce(0) { $0 + $1.fat }
                    lines.append("| \(dayLabel) | \(whole(calories)) | \(whole(protein))g protein | \(whole(carbs))g | \(whole(fat))g |")
                }
                day = next
            }
            lines.append("")
            lines.append(statusReportAnswer(ctx))
            return lines.joined(separator: "\n")
        }
        if let reply = dataAnswer(ctx) ?? guidanceAnswer(ctx) {
            lines.append(reply)
        }
        lines.append("")
        lines.append(statusReportAnswer(ctx))
        return lines.joined(separator: "\n")
    }

    // MARK: Fixed guidance (general topics, no data)

    /// Patch 629: strong general phrasing with no personal
    /// marker. "What is my weight trend?" carries "my" and
    /// "trend", so it stays a data answer; "What is
    /// progressive overload?" carries neither, so it reaches
    /// the science answer instead of a workout read-back.
    static func isGeneralKnowledgeQuestion(_ ctx: Context) -> Bool {
        let personalMarkers = ["my", "today", "yesterday", "tomorrow",
                               "logged", "trend", "streak", "dexa",
                               "remaining", "left"]
        if ctx.has(personalMarkers) { return false }
        let raw = " " + ctx.raw + " "
        let phrases = [" what is ", " what are ", " what does ",
                       " why is ", " why do ", " why does ",
                       " how does ", " how do ", " explain ",
                       " generally ", " in general ",
                       " per pound ", " per lb ", " per kg ",
                       " how many sets ", " how often should ",
                       " should i train ", " should i do ",
                       " should i take ", " should i stretch ",
                       " should i warm ", " should i deload ",
                       " when should i ", " how much water should "]
        return phrases.contains { raw.contains($0) }
    }

    /// Patch 629: built-in general knowledge, science-based
    /// and on-device. Ranges, not prescriptions; no medical
    /// diagnosis (the clinician gate above still runs
    /// first), and personal-data answers keep priority via
    /// the routing in `answer(...)`. Specific topics sit
    /// before broad ones, so "protein timing" is timing and
    /// "how fast should I lose fat" is a rate, not a deficit.
    static func guidanceAnswer(_ ctx: Context) -> String? {
        let answers: [(keywords: [String], answer: String)] = [
            (["timing", "window", "preworkout", "postworkout"],
             "Meal timing matters far less than daily totals. Hit your calories and protein for the day first; spreading protein over 3 to 5 meals helps a little, and eating some carbs and protein in the few hours before and after training is plenty — there is no narrow anabolic window you must catch."),
            (["rir", "failure", "reserve"],
             "RIR means reps in reserve: how many more reps you could have done before failure. Most working sets do best around 0 to 3 RIR — hard, but not every set to failure. Save true failure for the last set of safer isolation work, and keep a rep or two in reserve on heavy compounds."),
            (["overload", "progressive", "progression"],
             "Progressive overload means asking a little more over time: an extra rep, a little more weight, or an extra set at the same effort. Small, repeatable jumps beat heroic ones — when you reach the top of your rep range on every set, add the smallest weight step and build the reps back up."),
            (["deload", "mesocycle", "meso"],
             "A mesocycle is a block of training weeks that build in effort, followed by a deload week of easier work so fatigue clears and progress shows. A deload usually cuts sets roughly in half and keeps weights moderate, around 50 to 60 percent of your usual reps. Platón runs 5 hard weeks and 1 deload by default; ask me about your program to see where you are in the cycle."),
            (["volume", "sets", "frequency", "often"],
             "For most muscles, roughly 10 to 20 hard sets per week is the productive range, spread over at least 2 sessions when you can. Start near the low end, add a set when you are recovering well and progress stalls, and let soreness, performance, and sleep — not a fixed number — tell you when it is too much."),
            (["warmup", "warm"],
             "Warm up with 5 minutes of easy movement to raise temperature, then ramp-up sets on your first lift: start light and add weight in steps toward your working weight. The goal is warm, practiced, and ready — not tired before the work starts."),
            (["stretch", "stretching", "mobility", "flexibility"],
             "Stretching improves range of motion, and the range you train through matters more than stretching alone. Brief dynamic movement before training is fine; save long static holds for after training or separate sessions, and train muscles through a full, comfortable range of motion."),
            (["cardio", "aerobic", "conditioning"],
             "Cardio supports heart health and work capacity, and it does not kill muscle when calories and protein are covered. A common target is around 150 minutes a week of moderate effort, or less at higher intensity. Keep hard cardio away from leg day when you can, and build up gradually."),
            (["caffeine", "coffee", "pre"],
             "Caffeine can improve performance at roughly 3 to 6 mg per kg of body weight before training, but more is not better — jitters and ruined sleep cost more than the boost gains. Keep it earlier in the day so it does not steal the sleep your recovery depends on."),
            (["creatine"],
             "Creatine monohydrate is one of the most studied supplements: 3 to 5 grams a day, any time, no loading phase needed. It helps you squeeze out a little more work over time. Any decision about supplements is yours, and worth discussing with a clinician."),
            (["fiber", "fibre"],
             "Fiber supports digestion and fullness. A common target is about 14 grams per 1,000 Cal, which lands near 25 to 38 grams a day for most adults. Raise it gradually and drink enough water alongside it."),
            (["hydration", "water", "drink", "thirst"],
             "For most people, drinking to thirst and keeping urine pale yellow covers hydration. Needs rise with heat, long sessions, and heavy sweating, so drink more around those. Ask me “How much water today?” to see your logged total against your goal."),
            (["protein"],
             "For building or keeping muscle, research supports roughly 0.7 to 1.0 grams of protein per pound of body weight a day (about 1.6 to 2.2 g/kg), with the higher end helping most in a calorie deficit. Daily total matters more than timing. Ask me “What are my targets?” for your personal number."),
            (["deficit", "cutting", "cut", "lose", "losing"],
             "Fat loss needs a calorie deficit: eating less than you burn. A moderate deficit of roughly 300 to 500 Cal a day, losing about 0.5 to 1 percent of body weight a week, protects muscle and training far better than crash dieting. Keep protein high and keep lifting heavy."),
            (["surplus", "bulk", "bulking", "gain", "gaining"],
             "Muscle gain needs a small calorie surplus plus progressive training. Roughly 100 to 300 Cal a day above maintenance is enough for most people; bigger surpluses mostly add fat. Expect the scale to rise slowly — beginners can gain around 1 to 2 lbs of muscle a month, and that rate tapers with experience."),
            (["calories", "calorie", "maintenance", "tdee"],
             "Maintenance is the intake where your weight trend holds steady; eat below it to lose, above it to gain. Formulas only estimate it — your logged intake against your weight trend is the real measure, which is how Platón estimates your TDEE. Judge by the weekly trend, never one morning."),
            (["sleep"],
             "Most adults do best on roughly 7 to 9 hours of sleep a night, and training recovery is one of the first things short sleep costs. Your daily check-in tracks how you actually slept — ask me about your check-in to see the recent average."),
            (["recovery", "recover", "rest"],
             "Recovery is where adaptation happens: enough sleep, enough food and protein, and training stress you can actually bounce back from. If performance, motivation, and soreness all slide for a week or more, that is fatigue talking — an easier week usually fixes it."),
            (["plateau", "stuck"],
             "A plateau is a signal to check the trend, not one day. Confirm calories, protein, sleep, and effort are consistent for 2 to 3 weeks, then change one thing: a small calorie step, an added set, or a deload if fatigue is high. Ask me “What is my weight trend?” and check the weekly check-in before changing anything."),
            (["sore", "soreness"],
             "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle."),
            (["motivation", "motivated", "motivate"],
             "Motivation follows action more often than it precedes it. A short session kept is worth more than a perfect session skipped."),
            (["form", "technique"],
             "For exercise form, open the exercise in the Workout tab or the exercise library and read its Form Guide, which lists the steps and coaching cues. You can also ask me about a named exercise, for example “How do I do a Romanian deadlift?”"),
        ]
        for entry in answers where ctx.has(entry.keywords) {
            // Patch 631: bold title, lead sentence, short
            // bullets — same words, readable presentation.
            let titles: [String: String] = [
                "timing": "Meal timing", "rir": "RIR & failure",
                "overload": "Progressive overload",
                "deload": "Mesocycle & deload", "volume": "Volume & frequency",
                "warmup": "Warm-up", "stretch": "Stretching & mobility",
                "cardio": "Cardio", "caffeine": "Caffeine",
                "creatine": "Creatine", "fiber": "Fiber",
                "hydration": "Hydration", "protein": "Protein",
                "deficit": "Fat loss", "surplus": "Muscle gain",
                "calories": "Calories & maintenance", "sleep": "Sleep",
                "recovery": "Recovery", "plateau": "Plateaus",
                "sore": "Soreness", "motivation": "Motivation",
                "form": "Form",
            ]
            let title = titles[entry.keywords[0]] ?? "Guidance"
            let body = presented(entry.answer)
            return "**\(title)**\n\n\(body)"
        }
        return nil
    }
}
