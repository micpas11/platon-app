import Foundation
import UserNotifications

/// Daily weigh-in reminder scheduling (Patch 80, user-confirmed
/// Dec 1, 2026). On-device local notifications only: no entitlement,
/// no Info.plist key, no server, no push. One fixed request
/// identifier, so every (re)schedule replaces the previous request
/// instead of duplicating it. A repeating calendar trigger fires
/// daily at the stored time; when the stored time already passed
/// today the first fire is tomorrow (the trigger's own behaviour —
/// no special-case code).
///
/// Return-value contract: `sync` returns true only when a reminder
/// is now scheduled. Thrown UserNotifications errors are treated as
/// not-granted (flagged choice): the caller flips the toggle off,
/// so the UI never claims a reminder exists that was never
/// scheduled.
enum WeighInReminderService {
    /// The single request identifier for the weigh-in reminder.
    static let requestIdentifier = "platon.weighInReminder"

    /// Exact copy confirmed by the user: title + body, default
    /// sound, no badge (badge is left unset).
    static let notificationTitle = "Time to weigh in"
    static let notificationBody = "Log your weight for today"

    /// Storage keys shared with the sheet's @AppStorage pair
    /// (DashboardView.swift) — the same UserDefaults store.
    private static let enabledKey = "platon.weighInReminderEnabled"
    private static let minutesKey = "platon.weighInReminderMinutes"

    /// Default time when the key was never written (7:00 AM). An
    /// @AppStorage default is returned on read without writing the
    /// key, so a user who toggled reminders on without ever
    /// editing the time would otherwise re-assert at 00:00.
    private static let defaultMinutes = 420

    static func currentStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// The system permission prompt. No custom pre-prompt dialog
    /// and no invented copy — the prompt is Apple's own.
    static func requestPermission() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    /// Schedules (or reschedules) the single daily reminder. Any
    /// previous pending/delivered request with the same identifier
    /// is removed first, so rescheduling never duplicates.
    static func scheduleDailyReminder(minutes: Int) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = notificationTitle
        content.body = notificationBody
        content.sound = .default
        var components = DateComponents()
        components.hour = minutes / 60
        components.minute = minutes % 60
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: requestIdentifier,
            content: content,
            trigger: trigger
        )
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    static func cancelReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
    }

    /// The single entry point for every toggle/time change.
    /// - When disabled: cancels and returns false.
    /// - When enabled and already authorized: schedules, returns the
    ///   schedule result.
    /// - When enabled and undetermined: requests permission only when
    ///   `requestPermissionIfNeeded` is true (the toggle-ON path);
    ///   schedules when granted, returns false when denied.
    /// - When enabled and denied: cancels and returns false.
    static func sync(
        enabled: Bool,
        minutes: Int,
        requestPermissionIfNeeded: Bool
    ) async -> Bool {
        guard enabled else {
            cancelReminder()
            return false
        }
        switch await currentStatus() {
        case .authorized, .provisional:
            return await scheduleDailyReminder(minutes: minutes)
        case .notDetermined:
            guard requestPermissionIfNeeded else { return false }
            guard await requestPermission() else { return false }
            return await scheduleDailyReminder(minutes: minutes)
        case .denied:
            cancelReminder()
            return false
        @unknown default:
            return false
        }
    }

    /// Launch/foreground re-assert from the stored values directly,
    /// so the pending request survives restarts and edits made
    /// without opening the sheet. Never prompts: when permission is
    /// undetermined nothing happens (the user is asked only from the
    /// toggle); when it was revoked in Settings, the stored toggle
    /// is flipped off so the UI stops claiming a reminder exists.
    static func reassertFromStoredValues() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: enabledKey) else { return }
        let minutes = (defaults.object(forKey: minutesKey) as? Int) ?? defaultMinutes
        switch await currentStatus() {
        case .authorized, .provisional:
            _ = await scheduleDailyReminder(minutes: minutes)
        case .denied:
            defaults.set(false, forKey: enabledKey)
            cancelReminder()
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }
}
