import ActivityKit
import AppIntents
import Foundation

/// Patch 195: the Live Activity attributes for the rest timer —
/// the app's first (and only) Live Activity. Rest timer ONLY:
/// no hold timer, no other activity.
///
/// This ONE file is compiled into BOTH targets (the app and the
/// `PlatonLiveActivity` widget extension): it is listed in both
/// targets' sources in `project.yml`, so there is no shared
/// framework and the extension takes no dependency on the app
/// target. It must therefore import ONLY
/// ActivityKit/AppIntents/Foundation and reference NO app-only
/// type (no `PlatonColor`, no `PlatonType`, no SwiftData
/// model, no `@Query`).
///
/// Patch 251.1 (Dec 15, 2026): the content state now carries
/// the full card the user asked to match (reference layout/
/// flow only, own code): workout name + start date (elapsed),
/// the next exercise's title (superset letter prefix when
/// grouped), the "Next: Set X of Y (W lbs x R reps)" line,
/// and a tiny JPEG thumbnail. The thumbnail rides IN the
/// state as data because this build deliberately ships no
/// entitlements file (see project.yml header), so there is
/// no app-group container the extension could read — and an
/// app-group entitlement might not survive bridge signing
/// anyway. ActivityKit caps the encoded content state at
/// ~4 KB, so the app shrinks the JPEG until it fits a strict
/// budget and sends nil (glyph fallback) when it cannot;
/// an oversized state would make the whole request throw
/// and no activity would appear at all.
struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When this rest ends. The widget counts down to it;
        /// `staleDate` is set to the same date when the activity
        /// is requested/updated, so the system removes the
        /// island at 0:00 if the app is killed mid-rest.
        var deadline: Date
        /// The live workout's name, top row of the card.
        var workoutName: String
        /// When the workout started; the card's elapsed timer
        /// counts up from it (`.timer` style on a past date).
        var workoutStart: Date
        /// Next exercise title, with superset letter prefix
        /// ("B: Incline Dumbbell Curls") when grouped.
        var exerciseTitle: String
        /// "Next: Set 2 of 3 (25 lbs x 12 reps)" — the
        /// parenthetical is omitted when no weight/reps are
        /// known yet, never invented.
        var nextSetText: String
        /// Tiny JPEG of the exercise thumbnail, or nil for
        /// the glyph fallback (no photo, or too big to fit
        /// the content-state budget).
        var thumbnailData: Data?
    }
}

/// Patch 251.1: pending rest adjustment written by the
/// Live Activity intents below and reconciled by the app
/// (`LiveWorkoutView.restoreRestCountdownIfNeeded`) when it
/// next appears/foregrounds. `LiveActivityIntent.perform`
/// runs in the APP's process (background, no foregrounding),
/// so `UserDefaults.standard` here is the app's own defaults
/// and the in-app countdown can adopt the exact deadline the
/// island already shows. The activity update inside
/// `perform` is the primary effect; this record only keeps
/// the in-app bar from disagreeing when the app returns.
enum RestActivityPending {
    static let deadlineKey = "platon.restActivity.pendingDeadline"
    static let skipKey = "platon.restActivity.pendingSkip"

    static func record(deadline: Date) {
        let defaults = UserDefaults.standard
        defaults.set(deadline.timeIntervalSince1970, forKey: deadlineKey)
        defaults.set(false, forKey: skipKey)
    }

    static func recordSkip() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: deadlineKey)
        defaults.set(true, forKey: skipKey)
    }

    /// Consume the pending record, if any. Returns
    /// (deadline, skipped); both nil/false when nothing is
    /// pending. Always clears, so a stale record can never
    /// adjust a later, unrelated rest.
    static func consume() -> (deadline: Date?, skipped: Bool) {
        let defaults = UserDefaults.standard
        let skipped = defaults.bool(forKey: skipKey)
        let epoch = defaults.double(forKey: deadlineKey)
        defaults.removeObject(forKey: deadlineKey)
        defaults.removeObject(forKey: skipKey)
        return (epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil, skipped)
    }

    static func clear() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: deadlineKey)
        defaults.removeObject(forKey: skipKey)
    }
}

/// Patch 251.1: the card's -15/+15 buttons. A
/// `LiveActivityIntent` (iOS 17+, this project's deployment
/// target) so the tap adjusts the rest WITHOUT opening the
/// app. Defined in this shared file so both targets see the
/// same intent type; `perform` moves every live rest
/// activity's deadline (at most one exists), preserving the
/// rest of the card, and records the pending deadline for
/// the in-app bar. Adjusting past zero ends the activity,
/// matching the in-app adjust-to-zero rule.
struct RestAdjustIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Adjust Rest"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Seconds")
    var deltaSeconds: Int

    init() { deltaSeconds = 0 }
    init(deltaSeconds: Int) { self.deltaSeconds = deltaSeconds }

    func perform() async throws -> some IntentResult {
        for activity in Activity<RestActivityAttributes>.activities {
            var state = activity.content.state
            let newDeadline = state.deadline.addingTimeInterval(Double(deltaSeconds))
            if newDeadline <= Date() {
                RestActivityPending.recordSkip()
                await activity.end(nil, dismissalPolicy: .immediate)
            } else {
                state.deadline = newDeadline
                RestActivityPending.record(deadline: newDeadline)
                await activity.update(
                    ActivityContent(state: state, staleDate: newDeadline)
                )
            }
        }
        return .result()
    }
}

/// Patch 251.1: the card's SKIP button — ends the rest
/// activity immediately and records the skip so the in-app
/// bar dismisses too when the app returns.
struct RestSkipIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Skip Rest"
    static var openAppWhenRun: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        RestActivityPending.recordSkip()
        for activity in Activity<RestActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
