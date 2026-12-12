import ActivityKit
import Foundation

/// Patch 195: the Live Activity attributes for the rest timer —
/// the app's first (and only) Live Activity. Rest timer ONLY:
/// no hold timer, no elapsed timer, no other activity.
///
/// This ONE file is compiled into BOTH targets (the app and the
/// `PlatonLiveActivity` widget extension): it is listed in both
/// targets' sources in `project.yml`, so there is no shared
/// framework and the extension takes no dependency on the app
/// target. It must therefore import ONLY ActivityKit/Foundation
/// and reference NO app-only type (no `PlatonColor`, no
/// `PlatonType`, no SwiftData model, no `@Query`).
///
/// `ContentState` carries the rest deadline — the same
/// `restDeadline` that is the in-app countdown's single source
/// of truth (`LiveWorkoutView`) — plus the workout name for the
/// island / Lock Screen label. The widget renders its countdown
/// text from the deadline (`.timer` style), so the island keeps
/// counting while the app is backgrounded or killed, with no
/// polling and no updates from the app.
struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When this rest ends. The widget counts down to it;
        /// `staleDate` is set to the same date when the activity
        /// is requested/updated, so the system removes the
        /// island at 0:00 if the app is killed mid-rest.
        var deadline: Date
        /// The live workout's name, shown in the expanded
        /// island and on the Lock Screen.
        var workoutName: String
    }
}
