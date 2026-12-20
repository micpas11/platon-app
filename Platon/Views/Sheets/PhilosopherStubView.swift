import SwiftUI

/// The philosopher answers questions with keyword-matched guidance
/// from a fixed set of built-in answers. Honest by design: no AI,
/// no network, no generated advice. Anything unmatched says so.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack.
struct PhilosopherStubView: View {
    @State private var question = ""
    @State private var answer: String?

    /// Fixed keyword -> answer pairs. No network, no AI.
    /// First match wins, so the pain entry is checked FIRST: any
    /// question containing a pain word gets the clinician line,
    /// even when it also mentions training or form. An RDL question
    /// with a pain word therefore gets the clinician line, not the
    /// form guidance; an RDL question without one still gets the
    /// form entry below. No other entry's keywords contain a pain
    /// word, so moving this entry first misroutes no other topic.
    private static let answers: [(keywords: [String], answer: String)] = [
        (["sore", "pain"], "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle."),
        (["train", "muscle", "growth", "workout", "lift", "strength"], "Training guidance lives in the Workout tab: each exercise has a Form Guide with steps and coaching cues, and your logged sets build the history shown on the Progress tab. Progression arrows suggest your next weight from last session's feedback — the arrows only show the suggestion; they are not buttons; nothing changes on its own."),
        (["protein"], "Protein supports muscle repair and fullness. Aim for the protein target shown on the Nutrition tab, spread across your meals."),
        (["sleep"], "Sleep is when recovery happens. A regular bedtime and a dark, cool room help more than any supplement."),
        (["plateau", "stuck"], "A plateau is a signal to check the trend, not one day. Look at the rolling trend on the Progress tab and the weekly check-in before changing anything."),
        (["motivat*"], "Motivation follows action more often than it precedes it. A short session kept is worth more than a perfect session skipped."),
        (["water", "hydrat*"], "Water supports training and appetite control. The Hydration tab tracks progress toward the daily goal."),
        (["cardio"], "Cardio supports heart health and calorie balance. Bike, treadmill, and other activities are logged from the Workout tab."),
        (["creatine"], "Creatine is one of the most studied supplements. Any decision about supplements is yours, and worth discussing with a clinician."),
        (["form", "rdl", "romanian", "deadlift", "technique"], "For exercise form, open the exercise in the Workout tab or the exercise library and read its Form Guide, which lists the steps and coaching cues. Romanian deadlifts are in the library with their Form Guide."),
    ]

    /// The prototype's six topic chips. Tapping one fills in a
    /// question on that topic; Ask still runs the keyword match.
    private static let topicChips: [(label: String, question: String)] = [
        ("Training", "How should I train for muscle growth?"),
        ("Nutrition", "How much protein should I eat?"),
        ("Cardio", "How does cardio help?"),
        ("Hydration", "How much water should I drink?"),
        ("Motivation", "How do I stay motivated?"),
        ("Form", "How do I check my form?"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Answers come from a fixed set of built-in guidance matched to keywords in your question. There is no AI and no network connection here.")
                    .font(.system(size: PlatonType.sub, weight: .medium))
                    .foregroundStyle(PlatonColor.muted)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PlatonLayout.gapRow) {
                ForEach(Self.topicChips, id: \.label) { chip in
                    // Patch 31 (UM-32): the shared chip, not a
                    // hand-rolled capsule.
                    // Patch 206 (F228): chip look, 44pt hit height.
                    Button { question = chip.question; answerQuestion() } label: {
                        PlatonChip(text: chip.label)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        // Patch 206 (F227): shared text field, not platonField.
        PlatonTextInput(placeholder: "Ask a question", text: $question)

        Button("Ask") { answerQuestion() }
            .platonPrimary()

        if let answer {
            PlatonCard {
                Text(answer)
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .foregroundStyle(PlatonColor.text)
            }
        } else {
            PlatonEmptyState(
                icon: "philosopher",
                title: "No question yet",
                message: "No question asked yet."
            )
        }
            }
            .padding(PlatonLayout.margin)
            // Patch 206 (F170): pushed page — margin, not the
            // 96pt tab clearance.
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 31 (UH-1): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: "Ask the philosopher")
    }

    private func answerQuestion() {
        // Patch 281 (QA D42/W35): blank Ask prompts instead
        // of generic fallback; keywords match whole words
        // (or word prefixes for stems like "motivat"), so
        // substrings inside other words stop misrouting.
        let words = question.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
        guard !words.isEmpty else {
            answer = "Ask a question above, or tap a topic — training, protein, sleep, plateaus, motivation, hydration, soreness, cardio, form, or creatine."
            return
        }
        // Patch 295: prefix matching only for marked stems
        // (motivat*, hydrat*). Other keywords match the
        // whole word plus plain suffixes, so "painting"
        // no longer routes to pain and "formal" to form.
        func matches(_ word: String, _ keyword: String) -> Bool {
            if keyword.hasSuffix("*") {
                return word.hasPrefix(String(keyword.dropLast()))
            }
            if word == keyword { return true }
            return ["s", "es", "ed", "ing", "ness", "ful"].contains {
                word == keyword + $0
            }
        }
        for entry in Self.answers where entry.keywords.contains(where: { keyword in
            words.contains { matches($0, keyword) }
        }) {
            answer = entry.answer
            return
        }
        answer = "I do not have built-in guidance for that question. Try asking about protein, sleep, plateaus, motivation, hydration, soreness, cardio, or creatine."
    }
}
