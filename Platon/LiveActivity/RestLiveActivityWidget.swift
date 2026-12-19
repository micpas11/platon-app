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
/// and cannot compile standalone in an extension, so colors
/// here are semantic/literal card colors — no brand token is
/// duplicated.
///
/// Patch 251.1 (Dec 15, 2026): full card layout matching the
/// reference flow the user screenshot (layout/flow only, own
/// code/artwork): top row workout name + elapsed, exercise
/// row with thumbnail + title + "Next: Set X of Y" line,
/// divider, rest row Rest / -15 / countdown / +15 / SKIP.
/// The -15/+15/SKIP controls are `LiveActivityIntent`
/// buttons (shared file) that adjust/end the rest without
/// Patch 326: type sizes match the app tokens (caption 10,
/// sub 12.6, body 14.7, title3 16, timer 29.5) as literals —
/// the extension still cannot import Design.swift, so the
/// values are mirrored here and must move with PlatonType.
/// opening the app. Tapping anywhere else opens
/// `platon://rest`, which `PlatonApp` answers by posting
/// `.platonOpenRestWorkout` for `WorkoutView` to resume from.
@main
struct RestLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RestLiveActivityWidget()
    }
}

struct RestLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            // Lock Screen / banner card.
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(context.state.workoutName)
                        .font(.system(size: 12.6, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(context.state.workoutStart, style: .timer)
                        .font(.system(size: 12.6, weight: .medium))
                        .monospacedDigit()
                }
                HStack(spacing: 12) {
                    thumbnail(context.state.thumbnailData, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.exerciseTitle)
                            .font(.system(size: 14.7, weight: .semibold))
                            .lineLimit(1)
                        Text(context.state.nextSetText)
                            .font(.system(size: 12.6, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                Divider()
                restRow(context.state.deadline)
            }
            .padding(11)
            .activityBackgroundTint(.black)
            .foregroundStyle(.white)
            .widgetURL(Self.restURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        thumbnail(context.state.thumbnailData, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.state.exerciseTitle)
                                .font(.system(size: 12.6, weight: .semibold))
                                .lineLimit(1)
                            Text(context.state.nextSetText)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .widgetURL(Self.restURL)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.state.workoutStart, style: .timer)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Text(context.state.deadline, style: .timer)
                            .font(.system(size: 16, weight: .bold))
                            .monospacedDigit()
                    }
                    .widgetURL(Self.restURL)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    restRow(context.state.deadline)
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

    /// Rest row shared by the Lock Screen card and the
    /// expanded island: Rest / -15 / countdown / +15 / SKIP.
    /// Buttons run intents in the background; the countdown
    /// derives from the deadline so it keeps counting with
    /// the app backgrounded or killed.
    @ViewBuilder
    private func restRow(_ deadline: Date) -> some View {
        HStack(spacing: 4) {
            Text("Rest")
                .font(.system(size: 14.7, weight: .semibold))
            Spacer()
            Button(intent: RestAdjustIntent(deltaSeconds: -15)) {
                Text("-15")
                    .font(.system(size: 14.7, weight: .semibold))
                    .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
            Text(deadline, style: .timer)
                .font(.system(size: 29.5, weight: .bold))
                .monospacedDigit()
                .frame(minWidth: 84)
            Spacer()
            Button(intent: RestAdjustIntent(deltaSeconds: 15)) {
                Text("+15")
                    .font(.system(size: 14.7, weight: .semibold))
                    .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
            Button(intent: RestSkipIntent()) {
                Text("SKIP")
                    .font(.system(size: 12.6, weight: .semibold))
                    .frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        }
    }

    /// Circular exercise thumbnail from the state's tiny
    /// JPEG; dumbbell glyph on a gray disc when no photo
    /// rode along (no thumbnail, or too big for the state
    /// budget — see the shared attributes file).
    @ViewBuilder
    private func thumbnail(_ data: Data?, size: CGFloat) -> some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Color.gray.opacity(0.35))
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    /// The URL opened when the user taps the island or the Lock
    /// Screen presentation (outside the intent buttons). The
    /// `platon` scheme is declared in the app's `Info.plist`
    /// (Patch 195); the host `rest` is the only host
    /// `PlatonApp` answers.
    private static var restURL: URL {
        // Known-valid literal: the scheme/host pair above.
        URL(string: "platon://rest")!
    }
}
