import ActivityKit
import SwiftUI
import WidgetKit

/// Patch 195: the widget extension's entry point — the app's
/// first (and only) Live Activity, rest timer ONLY. This file
/// lives in the `PlatonLiveActivity` extension target ONLY (it
/// must never join the app target: its `@main` bundle would
/// collide with `PlatonApp`'s). It imports ONLY
/// ActivityKit/SwiftUI/WidgetKit and references NO app-only
/// type: `Design.swift` (which defines `PlatonColor` /
/// `PlatonType`) imports SwiftData, UIKit, and CoreLocation
/// and cannot compile standalone in an extension, so every
/// color here is a SwiftUI semantic color (`.primary`,
/// `.secondary`) — no brand color is duplicated as a literal.
@main
struct RestLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivityWidget()
    }
}

/// The rest-timer Live Activity: a countdown to the state's
/// deadline, with the workout name. No hold timer, no elapsed
/// timer, no other presentation. Tapping any presentation opens
/// `platon://rest`, which `PlatonApp` answers by posting
/// `.platonOpenRestWorkout` for `WorkoutView` to resume from.
struct RestLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            // Lock Screen / banner presentation: glyph, workout
            // name, countdown.
            HStack(spacing: 8) {
                Image(systemName: "timer")
                Text(context.state.workoutName)
                    .lineLimit(1)
                Spacer()
                Text(context.state.deadline, style: .timer)
                    .monospacedDigit()
            }
            .widgetURL(Self.restURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rest")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(context.state.workoutName)
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                    .widgetURL(Self.restURL)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.deadline, style: .timer)
                        .font(.title)
                        .monospacedDigit()
                        .widgetURL(Self.restURL)
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .widgetURL(Self.restURL)
            } compactTrailing: {
                Text(context.state.deadline, style: .timer)
                    .monospacedDigit()
                    .widgetURL(Self.restURL)
            } minimal: {
                Text(context.state.deadline, style: .timer)
                    .monospacedDigit()
                    .widgetURL(Self.restURL)
            }
        }
    }

    /// The URL opened when the user taps the island or the Lock
    /// Screen presentation. The `platon` scheme is declared in
    /// the app's `Info.plist` (Patch 195); the host `rest` is
    /// the only host `PlatonApp` answers.
    private static var restURL: URL {
        // Known-valid literal: the scheme/host pair above.
        URL(string: "platon://rest")!
    }
}
