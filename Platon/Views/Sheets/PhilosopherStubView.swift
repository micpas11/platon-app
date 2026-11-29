import SwiftUI

/// The philosopher answers questions with keyword-matched guidance
/// from a fixed set of built-in answers. Honest by design: no AI,
/// no network, no generated advice. Anything unmatched says so.
struct PhilosopherStubView: View {
    @State private var question = ""
    @State private var answer: String?

    /// Fixed keyword -> answer pairs. No network, no AI.
    private static let answers: [(keywords: [String], answer: String)] = [
        (["protein"], "Protein supports muscle repair and fullness. Aim for the protein target shown on the Nutrition tab, spread across your meals."),
        (["sleep"], "Sleep is when recovery happens. A regular bedtime and a dark, cool room help more than any supplement."),
        (["plateau", "stuck"], "A plateau is a signal to check the trend, not one day. Look at the rolling average on the Progress tab and the weekly check-in before changing anything."),
        (["motivat"], "Motivation follows action more often than it precedes it. A short session kept is worth more than a perfect session skipped."),
        (["water", "hydrat"], "Water supports training and appetite control. The Hydration tab tracks progress toward the daily goal."),
        (["sore", "pain"], "Soreness after hard training is common; sharp or persistent pain is different. Rest, and ask a clinician about pain that does not settle."),
        (["cardio"], "Cardio supports heart health and calorie balance. Bike, treadmill, and other activities are logged from the Workout tab."),
        (["creatine"], "Creatine is one of the most studied supplements. Any decision about supplements is yours, and worth discussing with a clinician."),
    ]

    var body: some View {
        PlatonSheet {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text("Ask the philosopher")
                    .font(.system(size: PlatonType.title2, weight: .semibold))
                Text("Answers come from a fixed set of built-in guidance matched to keywords in your question. There is no AI and no network connection here.")
                    .font(.system(size: PlatonType.sub))
                    .foregroundStyle(.secondary)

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
                Spacer()
            }
            .padding(PlatonLayout.margin)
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
