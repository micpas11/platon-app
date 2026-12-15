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
///
/// Patch 251 (Dec 15, 2026): the extension target is back
/// (removed Patch 202; re-added after distinct bundle IDs
/// under the same bridge cert/profile were phone-confirmed
/// to coexist), so `isExtensionAvailable` is true and
/// `start`/`update` issue real ActivityKit requests again.
/// The flag stays as the single switch: if a future build
/// must park the extension, flip it and `start`/`update`
/// fall back to Patch 249's stale-activity clearing.
enum RestLiveActivity {

    /// True since Patch 251 re-added the PlatonLiveActivity
    /// extension. See the type comment above.
    static let isExtensionAvailable = true

    /// Start (or restart) the rest activity for `deadline`,
    /// labelled with `workoutName`. Ends any existing rest
    /// activity first. Called from `startRestCountdown` and
    /// from the fresh-15s branch of `adjustRest` (whose rest
    /// had already ended on completion, so an update there
    /// would no-op with no activity to update).
    static func start(deadline: Date, workoutName: String) {
        // Patch 249/251: if the extension is ever parked
        // again, still end any stale activity instead of
        // leaving it counting an old deadline in the island
        // (Dec 15 screenshot: island 1:11 vs bar 01:27).
        guard isExtensionAvailable else { end(); return }
        Task {
            await endExistingActivities()
            do {
                _ = try Activity.request(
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
        // Patch 249/251: same stale-activity cleanup as
        // `start` if the extension is ever parked again.
        guard isExtensionAvailable else { end(); return }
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
/// Live Activity (`platon://rest`) is defined in
/// `PlatonAppDelegate.swift`, beside the other app-wide
/// notification names — not here. It used to be defined in
/// this file (Patch 195), but this file is new in that patch,
/// so a build from a project generated before the patch
/// cannot see a symbol defined only here (Patch 195.1).
