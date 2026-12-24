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

    /// Patch 100 (M38): the UI's way to learn the denied
    /// state. Read-only — it only reads the system settings
    /// and never requests authorization, so the sheet can
    /// check it on appear and on foreground return without
    /// ever re-prompting. Same value as `currentStatus()`,
    /// under the name the UI call sites read as intent.
    static func authorizationStatus() async -> UNAuthorizationStatus {
        await currentStatus()
    }

    /// Patch 100 (M38): true only when the system-level
    /// authorization is denied. NOTE: `UNAuthorizationStatus`
    /// has no `.restricted` case — denied is the only
    /// system-off state this API can report, and the
    /// `@unknown default` arms below treat any future
    /// non-granted state as not-scheduled rather than
    /// inventing a restricted branch that cannot compile.
    static func notificationsDenied() async -> Bool {
        await currentStatus() == .denied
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
        // Patch 206 (W5-19): minutes is a time of day; anything
        // outside 0...1439 is corrupt stored state, never a
        // schedule (hour 25 would silently never fire).
        guard (0...1439).contains(minutes) else { return false }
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
        // Patch 206 (W5-19): replace only the PENDING request.
        // A delivered reminder stays in Notification Centre
        // until the user dismisses it or explicitly cancels —
        // rescheduling/reasserting must not erase it.
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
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
        // Patch 100 (M38): `.ephemeral` is a granted state
        // (temporary authorization), so it schedules like
        // `.authorized` instead of falling through to the
        // `@unknown default` no-op with the toggle left ON
        // and nothing scheduled.
        case .authorized, .provisional, .ephemeral:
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
    /// Patch 100 (M38): flipping the stored flag alone shows no
    /// explanation, so the weigh-in sheet also reads the denied
    /// state itself (`notificationsDenied()`) on appear and on
    /// foreground return and shows the Settings guidance there.
    static func reassertFromStoredValues() async {
        let defaults = UserDefaults.standard
        // Patch 516: off means off — a reminder scheduled
        // before the toggle/import turned it off must not
        // survive the re-assert (it used to early-return
        // and leave the stale request firing daily).
        guard defaults.bool(forKey: enabledKey) else {
            cancelReminder()
            return
        }
        let minutes = (defaults.object(forKey: minutesKey) as? Int) ?? defaultMinutes
        switch await currentStatus() {
        // Patch 100 (M38): `.ephemeral` is granted — see `sync`.
        case .authorized, .provisional, .ephemeral:
            // Patch 206 (W5-19): a failed reassert flips the
            // stored toggle off instead of silently claiming a
            // reminder exists that was never scheduled.
            if await scheduleDailyReminder(minutes: minutes) == false {
                defaults.set(false, forKey: enabledKey)
            }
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

/// Rest-timer completion alert (Patch 381). The in-app countdown
/// task is suspended with the app, so it cannot make a sound or
/// reach the Lock Screen by itself. A local notification is
/// therefore scheduled for the same persisted deadline whenever
/// the countdown starts, resumes, or moves. The system delivers
/// it with the default sound whether Platón is foregrounded,
/// backgrounded, or the phone is locked (subject to the user's
/// notification permission and Focus settings). One fixed
/// identifier means adjusting the timer replaces the pending
/// alert instead of stacking another one.
@MainActor
enum RestTimerNotificationService {
    nonisolated static let requestIdentifier = "platon.restTimerDone"

    /// Incremented by every schedule/cancel so an async
    /// permission request from a superseded timer can never
    /// land after the user has skipped or moved that timer.
    private static var generation = 0

    static func schedule(deadline: Date, body: String) {
        generation += 1
        let scheduledGeneration = generation
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            var status = await center.notificationSettings().authorizationStatus
            if status == .notDetermined {
                // First rest asks once, with Apple's own prompt.
                // Later rests never re-prompt: a denied status is
                // left alone and the banner + haptic still fire.
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                status = await center.notificationSettings().authorizationStatus
            }
            guard scheduledGeneration == generation else { return }
            switch status {
            case .authorized, .provisional, .ephemeral:
                break
            case .denied, .notDetermined:
                return
            @unknown default:
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "Rest done"
            content.body = body
            content.sound = .default
            content.relevanceScore = 1
            let interval = max(0.5, deadline.timeIntervalSinceNow)
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: interval,
                repeats: false
            )
            let request = UNNotificationRequest(
                identifier: requestIdentifier,
                content: content,
                trigger: trigger
            )
            center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
            do {
                try await center.add(request)
            } catch {
                return
            }
            // A skip/adjust that raced the add above wins.
            if scheduledGeneration != generation {
                center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
            }
        }
    }

    /// Skip/stop: no pending alert and no stale delivered one.
    static func cancel() {
        generation += 1
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
    }

    /// The deadline already passed while away: remove only a
    /// still-pending request (it must not fire late), preserving
    /// the delivered Lock Screen alert for the user to see.
    static func cancelPending() {
        generation += 1
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [requestIdentifier])
    }
}
