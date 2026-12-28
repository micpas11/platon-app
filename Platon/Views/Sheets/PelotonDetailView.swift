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
    /// True when the Keychain read itself failed, so whether
    /// tokens exist is unknown (Patch 155, G16): the status
    /// must not read "Not connected" in that case. Set only
    /// by `refreshConnectionState()`.
    @State private var keychainUnreadable = false
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var syncMessage: String?
    @State private var syncFailed = false
    /// Patch 206 (F206): the re-auth form, reachable while
    /// tokens are still stored (expired sign-in). Shown on
    /// demand and automatically after an auth sync failure.
    @State private var showReauthForm = false
    /// Patch 571 (#17): Return chains Email -> Password
    /// (Continue) and Go on the password signs in — both
    /// used to just dismiss the keyboard.
    @FocusState private var signInField: SignInField?
    private enum SignInField {
        case email
        case password
    }
    /// Patch 206 (F208): the in-flight connect/sync, so
    /// toggle-off and sign-out can cancel it.
    @State private var activeTask: Task<Void, Never>?

    /// Re-reads the connection state, keeping a Keychain
    /// failure distinct from "no tokens stored" (Patch 155,
    /// G16). A failed read leaves `isConnected` false — the
    /// tokens cannot be used without reading them — but
    /// `keychainUnreadable` makes the status say so instead
    /// of claiming "Not connected".
    private func refreshConnectionState() {
        switch PelotonKeychain.tokenPresence {
        case .present:
            isConnected = true
            keychainUnreadable = false
        case .absent:
            isConnected = false
            keychainUnreadable = false
        case .unreadable:
            isConnected = false
            keychainUnreadable = true
        }
    }

    private var connectionText: String {
        if keychainUnreadable { return "Could not read the Peloton sign-in." }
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

    /// Patch 206 (F147/F208): hoisted typed binding; turning
    /// Peloton off cancels any in-flight connect/sync.
    private var pelotonEnabledBinding: Binding<Bool> {
        Binding(
            get: { profile.pelotonEnabled },
            set: { newValue in
                profile.pelotonEnabled = newValue
                modelContext.platonSaveChecked()
                if !newValue { cancelActiveWork() }
            }
        )
    }

    private func cancelActiveWork() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func startWork(_ work: @escaping () async -> Void) {
        activeTask?.cancel()
        activeTask = Task { await work() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PlatonLayout.gap) {
            // Patch 106 (F15): the on/off control lives here
            // now — the Settings row no longer carries a toggle.
            PlatonCard {
                // Patch 375 (user screenshot, Dec 20, 2026):
                // the shared switch style carries no Spacer,
                // so the plain string label jammed the switch
                // against the wording. Label HStack + Spacer
                // (the mesoToggleRow form) puts it trailing,
                // like Mesocycle.
                Toggle(isOn: pelotonEnabledBinding) {
                    HStack {
                        Text("Peloton sync")
                            .platonFont(PlatonType.body, weight: .semibold)
                        Spacer()
                    }
                }
                .foregroundStyle(PlatonColor.text)
                .platonMesoSwitch()
            }

            if !pelotonEnabled {
                // Disabled state (SH-1): Peloton is off.
                // No sign-in, sync, or sign-out card is offered;
                // tokens and imported rides are kept while it
                // is off.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Peloton is off")
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingSection)
                            .foregroundStyle(PlatonColor.text)
                        Text("Peloton sync is turned off. Turn it on above to sign in or sync. Your Peloton sign-in and imported workouts are kept while it is off.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                }
            }

            if pelotonEnabled {
                // (1) Status card. No imported-ride count: none is
                // shown rather than inventing a count query.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Status")
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingSection)
                            .foregroundStyle(PlatonColor.text)
                        Text(connectionText)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.text)
                        Text(lastSyncText)
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        // Patch 155 (W4-11): no error text
                        // here. A failure renders once: the
                        // Sync card when connected, the
                        // sign-in card when not (the two are
                        // mutually exclusive). Showing
                        // `errorMessage` here too rendered
                        // the same failure twice — once here
                        // and once in whichever card below
                        // was showing.
                    }
                }
            }

            if pelotonEnabled, isConnected {
                // (3) Sync card, shown only when connected.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Sync")
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingSection)
                            .foregroundStyle(PlatonColor.text)
                        Text("Import new Peloton workouts as activities. Only completed workouts are imported. Workouts already imported are skipped, and your other activities are never changed.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Button {
                            startWork { await syncNow() }
                        } label: {
                            PlatonBusyLabel(title: "Sync now", busyTitle: "Syncing…", isBusy: isBusy)
                        }
                        .platonPrimary()
                        .disabled(isBusy)
                        if let syncMessage {
                            Text(syncMessage)
                                // Patch 565: failure reads at the
                                // one error weight; success stays quiet.
                                .platonFont(PlatonType.sub, weight: syncFailed ? .semibold : .medium)
                                .foregroundStyle(syncFailed ? PlatonColor.danger : PlatonColor.muted)
                        }
                    }
                }

                // Patch 206 (F206): re-auth without signing out
                // first — the expired-sign-in message points here.
                if showReauthForm {
                    signInCard(title: "Sign in again")
                } else {
                    Button("Sign in again") { showReauthForm = true }
                        .platonSecondary()
                }

                // (4) Sign out card. Imported rides stay: nothing
                // here deletes any ActivityLog.
                PlatonCard {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        Text("Sign out")
                            .platonFont(PlatonType.body, weight: .bold)
                            .tracking(PlatonType.trackingSection)
                            .foregroundStyle(PlatonColor.text)
                        Text("Signing out removes your Peloton sign-in from this device. Rides already imported stay in the app.")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                        Button("Sign out") { signOut() }
                            .platonSecondary()
                    }
                }
            } else if pelotonEnabled {
                signInCard(title: "Sign in")
            }
            Text(pelotonEnabled
                ? "Peloton sync runs only when you tap Connect or Sync now — nothing syncs automatically."
                : "Peloton is off, so nothing syncs. Turn it on above to sign in or sync.")
                .platonFont(PlatonType.sub, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
        .onAppear {
            refreshConnectionState()
            if emailText.isEmpty, let savedEmail = profile.pelotonAccountEmail {
                emailText = savedEmail
            }
        }
    }

    /// The sign-in card (Patch 206, F206): one form for the
    /// disconnected state and for re-auth while tokens are
    /// stored, so the expired-sign-in message's "sign in again
    /// on this page" always has a form to point at.
    private func signInCard(title: String) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text(title)
                    .platonFont(PlatonType.body, weight: .bold)
                    .tracking(PlatonType.trackingSection)
                    .foregroundStyle(PlatonColor.text)
                Text("Sign in with your Peloton account to import your workouts. Your password is never stored. Your email is saved on this device so Settings can show which account is connected.")
                    .platonFont(PlatonType.sub, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                PlatonTextInput(placeholder: "Email", text: $emailText, keyboardType: .emailAddress, submitLabel: .continue)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .textContentType(.emailAddress)
                    .focused($signInField, equals: .email)
                    .onSubmit { signInField = .password }
                SecureField("Password", text: $passwordText)
                    .submitLabel(.go)
                    .platonField()
                    .textContentType(.password)
                    .focused($signInField, equals: .password)
                    .onSubmit {
                        // Go signs in, exactly like Connect —
                        // including its disabled rule.
                        guard !isBusy,
                              !emailText.trimmingCharacters(
                                  in: .whitespacesAndNewlines).isEmpty,
                              !passwordText.isEmpty else { return }
                        signInField = nil
                        startWork { await connect() }
                    }
                if let errorMessage {
                    PlatonInlineError(message: errorMessage)
                }
                Button {
                    startWork { await connect() }
                } label: {
                    PlatonBusyLabel(title: "Connect", busyTitle: "Connecting…", isBusy: isBusy)
                }
                .platonPrimary()
                .disabled(isBusy || emailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || passwordText.isEmpty)
                // Patch 565: VoiceOver hears why Connect is dim.
                .accessibilityHint(emailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || passwordText.isEmpty ? "Enter your email and password to connect." : "")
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
            // Patch 206 (F208): toggled off / signed out while
            // connecting — do not save the email, flip the UI,
            // or run the follow-up sync.
            guard !Task.isCancelled, pelotonEnabled else {
                refreshConnectionState()
                return
            }
            profile.pelotonAccountEmail = email
            modelContext.platonSaveChecked()
            isConnected = true
            errorMessage = nil
            showReauthForm = false
            emailText = email
            await performSync()
        } catch {
            if Task.isCancelled { refreshConnectionState(); return }
            let message = Self.messageForSignInError(error)
            errorMessage = message
            // SN-2e: re-read the connection state — an auth
            // failure may have deleted the tokens, while a
            // transient failure leaves them in place.
            refreshConnectionState()
            // Patch 206 (F207): tokens kept after a transient
            // validation failure flips the page to Connected;
            // the error must still show (Sync card) and the
            // re-auth form stays reachable, never swallowed.
            if isConnected {
                syncFailed = true
                syncMessage = message
                showReauthForm = true
            }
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
    /// (SM-11 / W4-19): the stamp is assigned, the save is
    /// attempted, and a failed save restores the previous
    /// stamp — so a failed save leaves no dirty in-memory
    /// stamp for a later unrelated save to persist. A sync
    /// failure sets both `syncMessage` and `errorMessage`
    /// (Patch 155, W4-11): the two render in mutually
    /// exclusive cards — Sync when connected, sign-in when
    /// not — so the text appears once. The duplicate came
    /// from the Status card rendering `errorMessage` as well;
    /// it no longer does.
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
        defer { refreshConnectionState() }
        // Patch 206 (F160): known ids first, so paging can
        // stop early and de-dupe runs before any per-workout
        // fetch. `since:` is deliberately not passed: a recent
        // last-sync stamp must not strand older never-imported
        // workouts behind the early stop.
        var existingIds = Set(activityLogs.compactMap(\.pelotonWorkoutId))
        do {
            let fetch = try await pelotonService.fetchWorkouts(knownWorkoutIds: existingIds)
            if Task.isCancelled { syncMessage = "Sync canceled."; return }
            let workouts = fetch.workouts
            guard !workouts.isEmpty else {
                // A completed fetch counts as a sync even
                // when it finds nothing: the last-sync date
                // records the check, not only imports. Items
                // the lenient decode skipped are still
                // reported (Patch 155, F119): "no workouts
                // found" must not hide malformed items.
                let previousLastSyncAt = profile.pelotonLastSyncAt
                profile.pelotonLastSyncAt = Date()
                do {
                    try modelContext.save()
                } catch {
                    // W4-19: restore the previous stamp so
                    // the failed save leaves nothing dirty
                    // for a later unrelated save to persist.
                    profile.pelotonLastSyncAt = previousLastSyncAt
                    syncFailed = true
                    syncMessage = "Sync failed — the sync could not be saved. Try again."
                    errorMessage = syncMessage
                    return
                }
                errorMessage = nil
                syncMessage = "No Peloton workouts found."
                    + Self.malformedSkipSuffix(skippedMalformedCount: fetch.skippedMalformedCount)
                return
            }
            var importedCount = 0
            var insertedLogs: [ActivityLog] = []
            var skippedIncompleteCount = 0
            var skippedWithoutDatesCount = 0
            var skippedAlreadyImportedCount = 0
            for var workout in workouts {
                if Task.isCancelled {
                    // Patch 206 (F208/W5-20e): nothing from a
                    // cancelled sync persists.
                    for log in insertedLogs { modelContext.delete(log) }
                    syncFailed = true
                    syncMessage = "Sync canceled."
                    errorMessage = syncMessage
                    return
                }
                // Patch 206 (F160): de-dupe/status/date gate on
                // the LIST item, before enrichment or metrics —
                // already-imported history costs no requests.
                guard PelotonImportedRide.shouldFetchDetails(workout: workout, existingIds: existingIds) else {
                    if existingIds.contains(workout.id) || workout.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        skippedAlreadyImportedCount += 1
                    } else if !PelotonImportedRide.hasCompleteStatus(workout.status) {
                        skippedIncompleteCount += 1
                    } else {
                        skippedWithoutDatesCount += 1
                    }
                    continue
                }
                // Claim the id now so a duplicate later in this
                // same fetch is gated before its own fetches.
                existingIds.insert(workout.id)
                // SN-2a: enrich a list item that carries no
                // embedded ride. Patch 206 (W5-20b): merge, never
                // replace wholesale — fields the single-workout
                // payload lacks keep the list item's values.
                if workout.ride == nil,
                   let enriched = try? await pelotonService.fetchWorkout(id: workout.id) {
                    workout = Self.mergedWorkout(list: workout, enriched: enriched)
                }
                let metrics = try? await pelotonService.fetchMetrics(workoutId: workout.id)
                let ride = PelotonImportedRide(workout: workout, metrics: metrics)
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
                    // Patch 206 (F212): unknown unit stays
                    // unknown ("") — never assumed miles.
                    distanceUnit: ride.distanceUnit ?? "",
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
                insertedLogs.append(log)
                importedCount += 1
            }
            if Task.isCancelled {
                for log in insertedLogs { modelContext.delete(log) }
                syncFailed = true
                syncMessage = "Sync canceled."
                errorMessage = syncMessage
                return
            }
            // W4-19: the stamp is assigned as part of this
            // save, and restored if the save fails — see the
            // empty-fetch branch above for the same pattern.
            let previousLastSyncAt = profile.pelotonLastSyncAt
            profile.pelotonLastSyncAt = Date()
            do {
                try modelContext.save()
            } catch {
                profile.pelotonLastSyncAt = previousLastSyncAt
                // Patch 206 (W5-20e): remove the pending inserts
                // so a later unrelated save cannot persist a
                // sync that reported failure.
                for log in insertedLogs { modelContext.delete(log) }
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
                skippedAlreadyImportedCount: skippedAlreadyImportedCount,
                skippedMalformedCount: fetch.skippedMalformedCount,
                stoppedEarly: fetch.stoppedEarly,
                fetchedCount: workouts.count
            )
        } catch {
            if Task.isCancelled {
                syncFailed = true
                syncMessage = "Sync canceled."
                errorMessage = syncMessage
                return
            }
            let message = Self.messageForSyncError(error)
            errorMessage = message
            syncFailed = true
            syncMessage = message
            // Patch 206 (F206): expired sign-in opens the
            // re-auth form the message points at.
            if let pelotonError = error as? PelotonError, case .auth = pelotonError {
                showReauthForm = true
            }
        }
    }

    /// Patch 206 (W5-20b): enrichment merged over the list
    /// item — enriched values win where present, list values
    /// survive where the single-workout payload is silent.
    private static func mergedWorkout(list: PelotonWorkout, enriched: PelotonWorkout) -> PelotonWorkout {
        var merged = enriched
        if merged.startTime == nil { merged.startTime = list.startTime }
        if merged.endTime == nil { merged.endTime = list.endTime }
        if merged.created == nil { merged.created = list.created }
        if merged.createdAt == nil { merged.createdAt = list.createdAt }
        if merged.status == nil { merged.status = list.status }
        if merged.fitnessDiscipline == nil { merged.fitnessDiscipline = list.fitnessDiscipline }
        if merged.deviceType == nil { merged.deviceType = list.deviceType }
        if merged.name == nil { merged.name = list.name }
        if merged.title == nil { merged.title = list.title }
        if merged.totalWork == nil { merged.totalWork = list.totalWork }
        if merged.instructorName == nil { merged.instructorName = list.instructorName }
        if merged.ride == nil { merged.ride = list.ride }
        if merged.overallSummary == nil { merged.overallSummary = list.overallSummary }
        if merged.distanceUnit == nil { merged.distanceUnit = list.distanceUnit }
        return merged
    }

    // MARK: - Sign out

    /// Clears Keychain tokens via the service and clears the
    /// account email and last-sync date on the profile.
    /// Imported rides STAY.
    private func signOut() {
        // Patch 206 (F208): stop in-flight work first so it
        // cannot land after sign-out.
        cancelActiveWork()
        pelotonService.signOut()
        // Patch 206 (W5-20a): verify the tokens are actually
        // gone; a failed Keychain delete must not read as a
        // successful sign-out.
        refreshConnectionState()
        if isConnected || keychainUnreadable {
            let message = "Could not remove the Peloton sign-in from this device. Try signing out again."
            errorMessage = message
            syncFailed = true
            syncMessage = message
            showReauthForm = true
            passwordText = ""
            return
        }
        profile.pelotonAccountEmail = nil
        profile.pelotonLastSyncAt = nil
        modelContext.platonSaveChecked()
        isConnected = false
        keychainUnreadable = false
        showReauthForm = false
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
        // Patch 155 (F111): the toggle lives on this page
        // since Patch 106 (F15) — "in Settings" sent the
        // user elsewhere for a control above this text.
        return "Peloton is turned off — turn it on above to sign in or sync."
    }

    /// The "; skipped N that could not be read" suffix for
    /// a sync message, empty when nothing was skipped as
    /// malformed (Patch 155, F119). Shared by the
    /// empty-fetch branch, whose "No Peloton workouts found"
    /// wording is built separately from `syncSummaryText`.
    static func malformedSkipSuffix(skippedMalformedCount: Int) -> String {
        guard skippedMalformedCount > 0 else { return "" }
        return "; skipped \(skippedMalformedCount) workout\(skippedMalformedCount == 1 ? "" : "s") that could not be read"
    }

    /// The honest sync summary: the imported count, plus a
    /// count for each skip reason that actually skipped
    /// something, plus "showing the N most recent" wording
    /// when paging stopped early at the safety cap (SM-7).
    /// Together the counts account for every fetched list
    /// item — imported + not-completed + without-dates +
    /// already-imported = `fetchedCount` — and the malformed
    /// count accounts for the list items the lenient decode
    /// dropped before the sync saw them (Patch 155, F119).
    /// The two newer counts default to 0 so existing callers
    /// and tests keep compiling unchanged.
    static func syncSummaryText(
        importedCount: Int,
        skippedIncompleteCount: Int,
        skippedWithoutDatesCount: Int,
        skippedAlreadyImportedCount: Int = 0,
        skippedMalformedCount: Int = 0,
        stoppedEarly: Bool,
        fetchedCount: Int
    ) -> String {
        var message = importedCount > 0
            ? "Synced \(importedCount) new workout\(importedCount == 1 ? "" : "s")"
            : "No new workouts"
        if skippedIncompleteCount > 0 {
            message += "; skipped \(skippedIncompleteCount) incomplete workout\(skippedIncompleteCount == 1 ? "" : "s")"
        }
        if skippedWithoutDatesCount > 0 {
            message += "; skipped \(skippedWithoutDatesCount) workout\(skippedWithoutDatesCount == 1 ? "" : "s") without dates"
        }
        if skippedAlreadyImportedCount > 0 {
            message += "; skipped \(skippedAlreadyImportedCount) already-imported workout\(skippedAlreadyImportedCount == 1 ? "" : "s")"
        }
        message += malformedSkipSuffix(skippedMalformedCount: skippedMalformedCount)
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
                // Patch 155 (F111 family): sign-in lives on
                // this page, not elsewhere in Settings.
                return "Your Peloton sign-in expired — sign in again on this page."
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
