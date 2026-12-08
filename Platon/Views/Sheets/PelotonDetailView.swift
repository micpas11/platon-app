import SwiftUI
import SwiftData

/// Peloton detail page (pushed page, Patch 29).
///
/// NO own NavigationStack and NO sheet: SettingsView pushes this
/// view in its single NavigationStack and applies
/// `.platonPageTitle("Peloton")`, following the `default:`
/// pushed-page pattern there. The ONLY entry point is the
/// Peloton row in Settings. Interface reconciled by the Patch
/// 29 coordinator against PelotonService / PelotonKeychain /
/// Models as built (see the Patch 29 fix log).
struct PelotonDetailView: View {
    var profile: Profile

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ActivityLog.date, order: .reverse) private var activityLogs: [ActivityLog]

    private let pelotonService = PelotonService()

    @State private var emailText = ""
    @State private var passwordText = ""
    @State private var isConnected = false
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var syncMessage: String?
    @State private var syncFailed = false

    private var connectionText: String {
        guard isConnected else { return "Not connected" }
        if let email = profile.pelotonAccountEmail, !email.isEmpty {
            return "Connected as \(email)"
        }
        return "Connected"
    }

    private var lastSyncText: String {
        guard let lastSyncAt = profile.pelotonLastSyncAt else { return "Never synced" }
        return "Last synced: \(lastSyncAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// The in-page toggle (Patch 106, F15). Sign-in and sync
    /// work only while this is on (SH-1): turning Peloton off
    /// keeps the sign-in tokens and imported rides, but blocks
    /// both entry points until it is turned back on.
    private var pelotonEnabled: Bool {
        profile.pelotonEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 106 (F15): the on/off control lives here
            // now — the Settings row no longer carries a toggle.
            PlatonCard {
                Toggle("Peloton sync", isOn: Binding(
                    get: { profile.pelotonEnabled },
                    set: { profile.pelotonEnabled = $0; try? modelContext.save() }
                ))
                .font(.system(size: PlatonType.body, weight: .semibold))
            }

            if !pelotonEnabled {
                // Disabled state (SH-1): Peloton is off.
                // No sign-in, sync, or sign-out card is offered;
                // tokens and imported rides are kept while it
                // is off.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Peloton is off")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Peloton sync is turned off. Turn it on above to sign in or sync. Your Peloton sign-in and imported workouts are kept while it is off.")
                            .font(.system(size: PlatonType.body))
                    }
                }
            }

            if pelotonEnabled {
                // (1) Status card. No imported-ride count: none is
                // shown rather than inventing a count query.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Status")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text(connectionText)
                            .font(.system(size: PlatonType.body))
                        Text(lastSyncText)
                            .font(.system(size: PlatonType.sub))
                            .foregroundStyle(.secondary)
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                    }
                }
            }

            if pelotonEnabled, isConnected {
                // (3) Sync card, shown only when connected.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Sync")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Import new Peloton workouts as activities. Only completed workouts are imported. Workouts already imported are skipped, and your other activities are never changed.")
                            .font(.system(size: PlatonType.body))
                        Button("Sync now") {
                            Task { await syncNow() }
                        }
                        .platonPrimary()
                        .disabled(isBusy)
                        if let syncMessage {
                            Text(syncMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(syncFailed ? PlatonColor.danger : .secondary)
                        }
                    }
                }

                // (4) Sign out card. Imported rides stay: nothing
                // here deletes any ActivityLog.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Sign out")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Signing out removes your Peloton sign-in from this device. Rides already imported stay in the app.")
                            .font(.system(size: PlatonType.body))
                        Button("Sign out") { signOut() }
                            .platonSecondary()
                    }
                }
            } else if pelotonEnabled {
                // (2) Sign-in card, shown only when Peloton is
                // on and not connected.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Sign in")
                            .font(.system(size: PlatonType.title3, weight: .semibold))
                        Text("Sign in with your Peloton account to import your workouts. Your password is never stored. Your email is saved on this device so Settings can show which account is connected.")
                            .font(.system(size: PlatonType.body))
                        TextField("Email", text: $emailText)
                            .platonField()
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .textContentType(.emailAddress)
                        SecureField("Password", text: $passwordText)
                            .platonField()
                            .textContentType(.password)
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: PlatonType.sub))
                                .foregroundStyle(PlatonColor.danger)
                        }
                        Button("Connect") {
                            Task { await connect() }
                        }
                        .platonPrimary()
                        .disabled(isBusy || emailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || passwordText.isEmpty)
                    }
                }
            }

            Text(pelotonEnabled
                ? "Peloton sync runs only when you tap Connect or Sync now — nothing syncs automatically."
                : "Peloton is off, so nothing syncs. Turn it on in Settings to sign in or sync.")
                .font(.system(size: PlatonType.sub))
                .foregroundStyle(.secondary)
        }
        .onAppear {
            isConnected = PelotonKeychain.hasTokens
            if emailText.isEmpty, let savedEmail = profile.pelotonAccountEmail {
                emailText = savedEmail
            }
        }
    }

    // MARK: - Sign in

    /// Signs in, stores ONLY the account email on the profile,
    /// then runs ONE sync automatically and shows the connected
    /// state. The password is cleared after the
    /// attempt whether it succeeds or fails.
    private func connect() async {
        // SH-1: the live toggle gates sign-in too, not just
        // the cards. Tokens are not cleared here: turning
        // Peloton off keeps the sign-in, it only blocks use.
        if let disabledMessage = Self.disabledMessage(pelotonEnabled: pelotonEnabled) {
            errorMessage = disabledMessage
            return
        }
        guard !isBusy else { return }
        let email = emailText.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordText
        guard !email.isEmpty, !password.isEmpty else { return }
        isBusy = true
        defer {
            isBusy = false
            passwordText = ""
        }
        do {
            try await pelotonService.signIn(email: email, password: password)
            profile.pelotonAccountEmail = email
            try? modelContext.save()
            isConnected = true
            errorMessage = nil
            emailText = email
            await performSync()
        } catch {
            errorMessage = Self.messageForSignInError(error)
            // SN-2e: re-read the connection state — an auth
            // failure may have deleted the tokens, while a
            // transient failure leaves them in place.
            isConnected = PelotonKeychain.hasTokens
        }
    }

    // MARK: - Sync

    private func syncNow() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await performSync()
    }

    /// Imports new workouts only. De-dupe uses
    /// `PelotonImportedRide.shouldImport` (SM-4): any Peloton
    /// workout id already present as an ActivityLog with a
    /// matching `pelotonWorkoutId` is skipped, including
    /// duplicates within this same fetch, and empty ids never
    /// import. Only `COMPLETE` workouts with a timestamp
    /// import (SH-2 / SN-2b); the others are skipped and
    /// counted in the sync message, never given an invented
    /// day. MyWhoosh and all other activities are never
    /// overwritten or merged: only new Peloton ActivityLogs
    /// are inserted. A metrics fetch that fails for one
    /// workout does not fail the sync — that workout still
    /// imports with whatever the mapping carries
    /// (duration-only workouts import). The last-sync date
    /// is stamped only as part of the final successful save
    /// (SM-11): a failed save reports failure and does not
    /// advance the imported-count claim.
    private func performSync() async {
        // SH-1: toggle-off blocks manual sync too.
        if let disabledMessage = Self.disabledMessage(pelotonEnabled: pelotonEnabled) {
            syncFailed = true
            syncMessage = disabledMessage
            errorMessage = disabledMessage
            return
        }
        syncFailed = false
        syncMessage = "Syncing…"
        // SN-2e: re-read the connection state after every
        // sync attempt, successful or not.
        defer { isConnected = PelotonKeychain.hasTokens }
        do {
            let fetch = try await pelotonService.fetchWorkouts()
            let workouts = fetch.workouts
            guard !workouts.isEmpty else {
                // A completed fetch counts as a sync even
                // when it finds nothing: the last-sync date
                // records the check, not only imports.
                profile.pelotonLastSyncAt = Date()
                do {
                    try modelContext.save()
                } catch {
                    syncFailed = true
                    syncMessage = "Sync failed — the sync could not be saved. Try again."
                    errorMessage = syncMessage
                    return
                }
                errorMessage = nil
                syncMessage = "No Peloton workouts found."
                return
            }
            var existingIds = Set(activityLogs.compactMap(\.pelotonWorkoutId))
            var importedCount = 0
            var skippedIncompleteCount = 0
            var skippedWithoutDatesCount = 0
            for var workout in workouts {
                // SN-2a: enrich a list item that carries no
                // embedded ride, so its class title is not
                // lost. A failed enrichment is swallowed per
                // item: the list item itself still imports.
                if workout.ride == nil,
                   let enriched = try? await pelotonService.fetchWorkout(id: workout.id) {
                    workout = enriched
                }
                // Gate on the mapping without metrics first,
                // so skipped workouts cost no metrics call.
                let gateRide = PelotonImportedRide(workout: workout, metrics: nil)
                guard PelotonImportedRide.hasCompleteStatus(gateRide.status) else {
                    skippedIncompleteCount += 1
                    continue
                }
                guard gateRide.hasTimestamp else {
                    skippedWithoutDatesCount += 1
                    continue
                }
                let metrics = try? await pelotonService.fetchMetrics(workoutId: workout.id)
                let ride = PelotonImportedRide(workout: workout, metrics: metrics)
                guard PelotonImportedRide.shouldImport(
                    pelotonWorkoutId: ride.pelotonWorkoutId,
                    existingIds: existingIds
                ) else { continue }
                existingIds.insert(ride.pelotonWorkoutId)
                // SN-2c: a blank title is stored as nil;
                // displayLabel renders the "Peloton ride"
                // fallback at display time only.
                let log = ActivityLog(
                    date: ride.date,
                    kind: ride.activityKind,
                    customText: ride.customText,
                    durationMinutes: ride.durationMinutes,
                    calories: ride.calories,
                    distance: ride.distance,
                    distanceUnit: ride.distanceUnit ?? "mi",
                    avgWatts: ride.avgWatts,
                    avgSpeed: ride.avgSpeed,
                    avgHR: ride.avgHR,
                    note: nil,
                    source: "Peloton",
                    pelotonWorkoutId: ride.pelotonWorkoutId,
                    maxWatts: ride.maxWatts,
                    avgCadence: ride.avgCadence,
                    maxCadence: ride.maxCadence,
                    maxHR: ride.maxHR,
                    avgResistance: ride.avgResistance,
                    resistance: ride.resistance,
                    maxResistance: ride.maxResistance,
                    totalWorkKJ: ride.totalWorkKJ
                )
                modelContext.insert(log)
                importedCount += 1
            }
            profile.pelotonLastSyncAt = Date()
            do {
                try modelContext.save()
            } catch {
                syncFailed = true
                syncMessage = "Sync failed — your imported workouts could not be saved. Try again."
                errorMessage = syncMessage
                return
            }
            errorMessage = nil
            syncMessage = Self.syncSummaryText(
                importedCount: importedCount,
                skippedIncompleteCount: skippedIncompleteCount,
                skippedWithoutDatesCount: skippedWithoutDatesCount,
                stoppedEarly: fetch.stoppedEarly,
                fetchedCount: workouts.count
            )
        } catch {
            let message = Self.messageForSyncError(error)
            errorMessage = message
            syncFailed = true
            syncMessage = message
        }
    }

    // MARK: - Sign out

    /// Clears Keychain tokens via the service and clears the
    /// account email and last-sync date on the profile.
    /// Imported rides STAY.
    private func signOut() {
        pelotonService.signOut()
        profile.pelotonAccountEmail = nil
        profile.pelotonLastSyncAt = nil
        try? modelContext.save()
        isConnected = false
        errorMessage = nil
        syncMessage = nil
        syncFailed = false
        passwordText = ""
    }

    // MARK: - Gating and sync wording (pure, tested)

    /// SH-1 gate, as a testable predicate: nil while Peloton
    /// is on; the disabled wording while it is off. Both
    /// `connect()` and `performSync()` check this at the
    /// top, and the body hides the sign-in/sync cards while
    /// it is off. Turning Peloton off never clears tokens —
    /// sign-out owns that.
    static func disabledMessage(pelotonEnabled: Bool) -> String? {
        guard !pelotonEnabled else { return nil }
        return "Peloton is turned off in Settings — turn it on to sign in or sync."
    }

    /// The honest sync summary: the imported count, plus a
    /// count for each skip reason that actually skipped
    /// something, plus "showing the N most recent" wording
    /// when paging stopped early at the safety cap (SM-7).
    static func syncSummaryText(
        importedCount: Int,
        skippedIncompleteCount: Int,
        skippedWithoutDatesCount: Int,
        stoppedEarly: Bool,
        fetchedCount: Int
    ) -> String {
        var message = importedCount > 0
            ? "Synced \(importedCount) new workout\(importedCount == 1 ? "" : "s")"
            : "No new workouts"
        if skippedIncompleteCount > 0 {
            message += "; skipped \(skippedIncompleteCount) not completed"
        }
        if skippedWithoutDatesCount > 0 {
            message += "; skipped \(skippedWithoutDatesCount) without dates"
        }
        if stoppedEarly {
            message += "; showing the \(fetchedCount) most recent workouts only"
        }
        return message
    }

    // MARK: - Error wording

    /// Sign-in context (UM-34/35): an auth failure points at
    /// the email/password just typed. Any unrecognised error
    /// reads as a reachability problem rather than inventing
    /// a more specific cause.
    static func messageForSignInError(_ error: Error) -> String {
        message(for: error, syncContext: false)
    }

    /// Sync context (UM-35/36): an auth failure means the
    /// stored sign-in expired — the user is already signed
    /// in, so "check your email and password" would be
    /// wrong. Server and decoding failures use
    /// `PelotonError.errorDescription`'s own distinctions
    /// instead of collapsing into a reachability message.
    static func messageForSyncError(_ error: Error) -> String {
        message(for: error, syncContext: true)
    }

    private static func message(for error: Error, syncContext: Bool) -> String {
        guard let pelotonError = error as? PelotonError else {
            return "Couldn't reach Peloton — check your connection and try again."
        }
        switch pelotonError {
        case .auth:
            if syncContext {
                return "Your Peloton sign-in expired — sign in again in Settings."
            }
            return "Peloton sign-in didn't work — check your email and password."
        case .network:
            return pelotonError.errorDescription
                ?? "Couldn't reach Peloton — check your connection and try again."
        case .server:
            return (pelotonError.errorDescription ?? "Peloton returned an error.")
                + " Try again later."
        case .decoding:
            return (pelotonError.errorDescription ?? "Peloton returned a response that could not be read.")
                + " Try again later."
        }
    }
}
