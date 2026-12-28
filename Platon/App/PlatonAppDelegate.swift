import UIKit
import UserNotifications

/// App delegate (Patch 80). Exists only to own the notification
/// centre delegate: the app has no other delegate duties, and
/// `UNUserNotificationCenterDelegate` has no async/await variants,
/// so both methods use the completion-handler forms.
///
/// Tap behaviour (Patch 539, Apple round-2 idea 2): tapping the
/// weigh-in reminder — or its "Log weight" long-press action —
/// posts `.platonWeighInReminderOpened`; MainTabView selects the
/// Dashboard tab and DashboardView opens today's weigh-in sheet
/// with the keyboard up. A pending flag in UserDefaults covers
/// the cold launch, where this callback can run before the
/// Dashboard listener exists. The rest-done banner carries
/// "+30 sec" / "Done" long-press actions that work without
/// unlocking: +30 schedules a fresh 30-second rest alert and
/// records the deadline for the live workout to adopt on return;
/// Done just clears the banner. A plain tap on the rest banner
/// still returns to the live workout. These finish flows the
/// user already opted into — no new reminders are created.
///
/// Foreground presentation (judgment call, flagged): when the
/// reminder fires while the app is already open, it still shows a
/// banner and plays the sound, matching the backgrounded behaviour.
final class PlatonAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Patch 539: long-press actions on both banners.
        PlatonNotificationCategories.register()
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.identifier
        if identifier == WeighInReminderService.requestIdentifier {
            // Default tap and the "Log weight" action land in
            // the same place: today's weigh-in sheet, keyboard
            // up (Patch 539). The pending flag survives a cold
            // launch race; the post covers the warm case.
            WeighInReminderService.markPendingOpen()
            NotificationCenter.default.post(name: .platonWeighInReminderOpened, object: nil)
        } else if identifier == RestTimerNotificationService.requestIdentifier {
            switch response.actionIdentifier {
            case RestTimerNotificationService.extendActionIdentifier:
                // +30 sec without unlocking (Patch 539): a
                // fresh 30-second rest from the tap, same
                // "Next:" body, deadline recorded for the
                // live workout bar to adopt on return.
                let body = response.notification.request.content.body
                Task { @MainActor in
                    RestTimerNotificationService.extendFromNotification(body: body)
                }
            case RestTimerNotificationService.doneActionIdentifier:
                // Done = acknowledged. The banner fired AT the
                // deadline, so there is nothing to skip; just
                // clear it (and any pending +30) without
                // opening the app.
                Task { @MainActor in
                    RestTimerNotificationService.cancel()
                }
            default:
                // Patch 381: tapping the Lock Screen rest alert
                // returns to the live workout, same as tapping
                // the rest Live Activity.
                NotificationCenter.default.post(name: .platonOpenRestWorkout, object: nil)
            }
        }
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if notification.request.identifier == WeighInReminderService.requestIdentifier {
            // Patch 572: `.list` too — a foreground banner
            // without it never reached Notification Centre,
            // so swiping it away lost the reminder for good.
            completionHandler([.banner, .sound, .list])
        } else if notification.request.identifier == RestTimerNotificationService.requestIdentifier {
            // Patch 381: foreground completion already shows
            // the in-app Rest done banner, so the notification
            // contributes the sound (and a Notification Centre
            // entry) without stacking a second banner. On the
            // Lock Screen the system shows the full alert.
            completionHandler([.sound, .list])
        } else {
            completionHandler([])
        }
    }
}

extension Notification.Name {
    /// Posted when the user taps the weigh-in reminder notification
    /// (or its "Log weight" action, Patch 539). MainTabView selects
    /// the Dashboard tab; DashboardView opens today's weigh-in
    /// sheet with the keyboard up.
    static let platonWeighInReminderOpened = Notification.Name("platon.weighInReminderOpened")
    /// Posted by the check-in flow's "Review Food Logs" button
    /// (Patch 119, P1) after the flow dismisses itself.
    /// MainTabView selects the Nutrition tab on receipt.
    static let platonOpenNutritionTab = Notification.Name("platon.openNutritionTab")
    /// Posted when the app is opened from the rest Live Activity
    /// (`platon://rest`, Patch 195). `PlatonApp` posts it from its
    /// scene-level `onOpenURL`, and `WorkoutView` observes it and
    /// resumes the saved workout (or no-ops when the live cover is
    /// already showing). Defined here, beside the other app-wide
    /// names, rather than in the new `RestLiveActivity.swift`
    /// (Patch 195.1): a build from a project generated before
    /// Patch 195 cannot see a symbol defined only in a file
    /// that patch added.
    static let platonOpenRestWorkout = Notification.Name("platon.openRestWorkout")
    /// Posted by the check-in flow's visual check-in prompt
    /// (Patch 284) after the flow dismisses itself.
    /// MainTabView selects Progress; ProgressView pushes
    /// Progress Entries.
    static let platonOpenProgressPhotos = Notification.Name("platon.openProgressPhotos")
    /// Patch 295: Dashboard Workout row hand-off; object is
    /// the viewed day. MainTabView selects Workout (tag 3),
    /// WorkoutView expands that day when in the current week.
    static let platonOpenWorkoutTab = Notification.Name("platon.openWorkoutTab")
    /// Patch 304.3: posted by ExportView's "Choose CSV files"
    /// button. MainTabView presents the import host as a
    /// root-level fullScreenCover, outside the Dashboard ->
    /// Settings -> Export navigation stack, so the document
    /// picker's dismissal has no stack to unwind.
    static let platonOpenCSVImport = Notification.Name("platon.openCSVImport")
    /// Patch 525: posted by ExportView when the export files
    /// are written and ready to share; the object is an
    /// `ExportShareRequest`. MainTabView presents the share
    /// host as a root-level fullScreenCover, outside the
    /// Dashboard -> Settings -> Export navigation stack, so
    /// the share sheet's presentation/dismissal has no stack
    /// to unwind (Dec 25, 2026 video: Export All jumped to
    /// the Dashboard behind the share sheet, tab bar gone
    /// after — the Patch 122/304 family, fixed for import
    /// by the Patch 304.3 root host and now for export too).
    static let platonOpenExportShare = Notification.Name("platon.openExportShare")
}
