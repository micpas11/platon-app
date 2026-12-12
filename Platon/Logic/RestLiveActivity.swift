import ActivityKit
import Foundation

/// Patch 195: the app-side manager for the rest-timer Live
/// Activity. Rest timer ONLY: no hold timer, no elapsed timer,
/// no other activity, at most one activity at a time.
///
/// All calls are fire-and-forget from sync UI code: each entry
/// point spawns its own `Task` internally, and every failure is
/// swallowed — requesting an activity throws when Live
/// Activities are disabled in Settings, and that must never
/// crash the app or disturb the in-app rest timer, banner, or
/// haptic. No authorization check beyond what
/// request/update/end need. `start` ends any existing rest
/// activity FIRST, so at most one is ever live; `end` is
/// idempotent (a no-op when no activity exists).
///
/// The in-app rest countdown (`restDeadline` in
/// `LiveWorkoutView`) stays the single source of truth; this
/// manager only mirrors the deadline into the activity. If the
/// activity is absent (disabled, dismissed, or the app was
/// killed), the in-app bar is unaffected.
enum RestLiveActivity {

    /// Start (or restart) the rest activity for `deadline`,
    /// labelled with `workoutName`. Ends any existing rest
    /// activity first. Called from `startRestCountdown` and
    /// from the fresh-15s branch of `adjustRest` (whose rest
    /// had already ended on completion, so an update there
    /// would no-op with no activity to update).
    static func start(deadline: Date, workoutName: String) {
        Task {
            await endExistingActivities()
            do {
                _ = try await Activity.request(
                    attributes: RestActivityAttributes(),
                    content: ActivityContent(
                        state: RestActivityAttributes.ContentState(
                            deadline: deadline,
                            workoutName: workoutName
                        ),
                        staleDate: deadline
                    ),
                    pushType: nil
                )
            } catch {
                // Swallowed deliberately: a disabled Live
                // Activities setting (or any other request
                // failure) leaves the island silently absent
                // and the in-app rest timer untouched.
            }
        }
    }

    /// Move the running activity to a new deadline (the
    /// move-deadline branch of `adjustRest`). A no-op when no
    /// activity exists — the fresh-rest case goes through
    /// `start` instead.
    static func update(deadline: Date, workoutName: String) {
        Task {
            for activity in Activity<RestActivityAttributes>.activities {
                await activity.update(
                    ActivityContent(
                        state: RestActivityAttributes.ContentState(
                            deadline: deadline,
                            workoutName: workoutName
                        ),
                        staleDate: deadline
                    )
                )
            }
        }
    }

    /// End the rest activity immediately, if one exists.
    /// Called from `stopRestCountdown` (SKIP, wheel Stop,
    /// adjust-to-zero), both natural-completion branches,
    /// `finish()`, and both live-cover dismiss handlers.
    static func end() {
        Task {
            await endExistingActivities()
        }
    }

    private static func endExistingActivities() async {
        for activity in Activity<RestActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// The notification posted when the app is opened from the rest
/// Live Activity (`platon://rest`). Defined here, with the
/// manager that owns the activity lifecycle, so no existing
/// file gains a new declaration: `PlatonApp` posts it from its
/// scene-level `onOpenURL`, and `WorkoutView` observes it and
/// resumes the saved workout (or no-ops when the live cover is
/// already showing). Preferred over new app-level state: the
/// resume decision stays in `WorkoutView`, which already owns
/// the snapshot and the cover state.
extension Notification.Name {
    static let platonOpenRestWorkout = Notification.Name("platon.openRestWorkout")
}
