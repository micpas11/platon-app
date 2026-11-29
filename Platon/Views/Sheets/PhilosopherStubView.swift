import SwiftUI

/// The philosopher answers questions with keyword-matched guidance
/// from a fixed set of built-in answers. Honest by design: no AI,
/// no network, no generated advice. Anything unmatched says so.
struct PhilosopherStubView: View {
    @Environment(\.dismiss) private var dismiss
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
        (["train", "muscle", "growth", "workout", "lift", "strength"], "Training guidance lives in the Workout tab: each exercise has a Form Guide with steps and coaching cues, and your logged sets build the history shown on the Progress tab. Rep ranges and overload suggestions aren't wired up in this build yet — the ↑ on a set only marks that it beat your previous best."),
        (["protein"], "Protein supports muscle repair and fullness. Aim for the protein target shown on the Nutrition tab, spread across your meals."),
        (["sleep"], "Sleep is when recovery happens. A regular bedtime and a dark, cool room help more than any supplement."),
        (["plateau", "stuck"], "A plateau is a signal to check the trend, not one day. Look at the rolling average on the Progress tab and the weekly check-in before changing anything."),
        (["motivat"], "Motivation follows action more often than it precedes it. A short session kept is worth more than a perfect session skipped."),
        (["water", "hydrat"], "Water supports training and appetite control. The Hydration tab tracks progress toward the daily goal."),
        (["cardio"], "Cardio supports heart health and calorie balance. Bike, treadmill, and other activities are logged from the Workout tab."),
        (["creatine"], "Creatine is one of the most studied supplements. Any decision about supplements is yours, and worth discussing with a clinician."),
        (["form", "rdl", "romanian", "deadlift", "technique"], "For exercise form, open the exercise in the Workout tab or the exercise library and read its Form Guide, which lists the steps and coaching cues. Romanian deadlifts are in the library with their Form Guide."),
    ]

    /// The prototype's six topic chips. Tapping one fills in a
    /// question on that topic; Ask still runs the keyword match.
    private static let topicChips: [(label: String, question: String)] = [
        ("Training", "How should I train for muscle growth?"),
        ("Nutrition", "protein"),
        ("Cardio", "cardio"),
        ("Hydration", "hydration"),
        ("Motivation", "motivation"),
        ("Form", "form"),
    ]

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Answers come from a fixed set of built-in guidance matched to keywords in your question. There is no AI and no network connection here.")
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.topicChips, id: \.label) { chip in
                            Button(chip.label) { question = chip.question }
                                .font(.system(size: PlatonType.sub, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(PlatonColor.accent.opacity(0.18))
                                .foregroundStyle(PlatonColor.accent)
                                .clipShape(Capsule())
                        }
                    }
                }

                TextField("Ask a question", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: PlatonType.body))

                Button("Ask") { answerQuestion() }
                    .platonPrimary()

                if let answer {
                    PlatonCard {
                        Text(answer)
                            .font(.system(size: PlatonType.body))
                    }
                } else {
                    PlatonEmptyState(
                        message: "No question asked yet.",
                        systemImage: "scroll.fill"
                    )
                }
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle("Ask the philosopher")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
    }

    private func answerQuestion() {
        let lowered = question.lowercased()
        for entry in Self.answers where entry.keywords.contains(where: lowered.contains) {
            answer = entry.answer
            return
        }
        answer = "I do not have built-in guidance for that question. Try asking about protein, sleep, plateaus, motivation, hydration, soreness, cardio, or creatine."
    }
}
