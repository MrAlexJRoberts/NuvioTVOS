//
//  ICloudSettingsSyncManager.swift
//  NuvioTV
//
//  Synchronizes local application settings, player configurations, and UI themes
//  across Apple TVs using NSUbiquitousKeyValueStore.
//

import Foundation
import Observation

/// What iCloud Settings Sync is doing, for Settings.
enum ICloudSyncState: Equatable, Sendable {
    /// Turned off in Settings.
    case off
    /// This build can't use iCloud key-value storage: it has no iCloud entitlement
    /// (free-account and most sideloaded signing).
    case unavailable
    /// Settings changed here and are about to be saved.
    case pending
    /// Nothing waiting.
    case idle
    /// The last save failed, or iCloud refused it (its storage limit, for example).
    case failed(String)
}

/// Bookkeeping kept apart from settings, so writing it never looks like a settings change.
private let iCloudSyncStatusDefaults = UserDefaults(suiteName: "com.nuvio.icloud-sync-status") ?? .standard

/// Settings sync through iCloud key-value storage, as a secondary to the Nuvio account.
///
/// - Signed in to a Nuvio account, the account syncs settings. iCloud keeps a copy
///   (changes here are saved to it) but what it holds is not applied here, so the two
///   never undo each other.
/// - Signed out, iCloud syncs settings between Apple TVs on the same Apple Account.
///   A conflict goes to whichever side changed its settings last.
///
/// tvOS uploads saved values when it can, and `NSUbiquitousKeyValueStore` gives no
/// confirmation that a value reached iCloud. Status therefore reports when this Apple
/// TV last saved to its iCloud store and when a change last arrived from iCloud.
@MainActor
@Observable
final class ICloudSettingsSyncManager {
    static let shared = ICloudSettingsSyncManager()

    /// Set while a new install waits to learn whether iCloud is available here.
    nonisolated static let pendingNewInstallDefaultKey = "nuvio.icloud.defaultChoice.pendingNewInstall"
    private static let lastLocalSaveKey = "lastLocalSave"
    private static let lastRemoteChangeKey = "lastRemoteChange"
    private static let lastLocalChangeKey = "lastLocalChange"

    /// Posted when iCloud settings are pulled and applied to local UserDefaults.
    static let iCloudSettingsDidSyncNotification = Notification.Name("nuvio.tv.icloud.settingsDidSync")

    private static let profileSettingsPrefix = "nuvio.icloud.profile.settings."
    private static let globalSettingsKey = "nuvio.icloud.global.settings"
    private static let cloudTimestampKey = "nuvio.icloud.lastModified"

    private(set) var state: ICloudSyncState = .off
    /// When this Apple TV last saved settings to its iCloud store (tvOS uploads them later).
    private(set) var lastLocalSave: Date?
    /// When a settings change from iCloud last arrived on this Apple TV.
    private(set) var lastRemoteChange: Date?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pushDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var isApplyingRemote = false
    @ObservationIgnored private var didStart = false
    /// When this Apple TV's own settings last changed (not by applying iCloud's).
    @ObservationIgnored private var lastLocalChange: Date?
    /// Local payloads as last seen, to tell a real settings change from any other write.
    @ObservationIgnored private var lastKnownLocalPayloads: [String: NSDictionary] = [:]

    private init() {
        let status = iCloudSyncStatusDefaults
        // The previous build kept one date in the settings store; it was a local save.
        lastLocalSave = status.object(forKey: Self.lastLocalSaveKey) as? Date
            ?? UserDefaults.standard.object(forKey: SettingsKey.iCloudLastSyncDate) as? Date
        lastRemoteChange = status.object(forKey: Self.lastRemoteChangeKey) as? Date
        lastLocalChange = status.object(forKey: Self.lastLocalChangeKey) as? Date
        state = UserDefaults.standard.bool(forKey: SettingsKey.iCloudSyncEnabled) ? .idle : .off
    }

    /// The later of the last save and the last change received.
    var lastActivityDate: Date? {
        [lastLocalSave, lastRemoteChange].compactMap { $0 }.max()
    }

    /// True while a Nuvio account syncs settings, when iCloud only keeps a copy.
    var isBackupOnly: Bool {
        NuvioSyncManager.current?.isAccountSyncActive ?? false
    }

    deinit {
        pushDebounceTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Whether iCloud Settings Sync is enabled by the user.
    var isEnabled: Bool {
        get {
            UserDefaults.standard.bool(forKey: SettingsKey.iCloudSyncEnabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: SettingsKey.iCloudSyncEnabled)
            // The Settings switch writes this key through @AppStorage before it sets this
            // property, so the stored value can't tell whether sync was just turned on.
            // `start()` runs once; turning sync on again only syncs.
            if newValue {
                start()
                syncNow()
            } else {
                pushDebounceTask?.cancel()
                state = .off
            }
        }
    }

    /// Whether `start()` has registered the iCloud and UserDefaults observers.
    var isStarted: Bool {
        didStart
    }

    /// Starts observing iCloud and local UserDefaults changes during normal app launch,
    /// skipping automatic startup when the app is hosted inside XCTest.
    func startForAppLaunch() {
        guard NSClassFromString("XCTestCase") == nil else { return }
        guard isEnabled else {
            state = .off
            return
        }
        guard Self.isKeyValueStoreAvailable() else {
            // Nothing could sync, so don't watch every settings write for it.
            state = .unavailable
            return
        }
        start()
    }

    /// Re-checks whether iCloud can be used, for Settings.
    func refreshAvailability() {
        guard isEnabled else {
            state = .off
            return
        }
        if !Self.isKeyValueStoreAvailable() {
            state = .unavailable
        } else if state == .unavailable || state == .off {
            state = .idle
        }
    }

    /// Whether this build can use iCloud key-value storage: `synchronize()` returns
    /// false when the app wasn't signed with the iCloud entitlement, as free-account
    /// and most sideloaded builds aren't. It says nothing about whether data has
    /// reached iCloud. (`ubiquityIdentityToken` is always nil on tvOS, Apple QA1935,
    /// so whether the Apple TV is signed in to iCloud can't be checked this way.)
    nonisolated static func isKeyValueStoreAvailable() -> Bool {
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    /// What `registerDefaultChoice()` does with iCloud's default at launch.
    enum DefaultChoice: Equatable, Sendable {
        /// The person chose; never changed.
        case keepStoredChoice
        /// Nuvio was on this Apple TV before the option existed: keep sync off.
        case turnOffForExistingInstall
        /// A new install on a build that can use iCloud: turn sync on.
        case turnOnForNewInstall
        /// A new install on a build that can't use iCloud (a free-account build):
        /// leave sync off and decide again at the next launch, in case it's re-signed.
        case waitForAvailability
    }

    /// Settles iCloud's default for a launch. Pure, for tests.
    nonisolated static func defaultChoice(
        storedChoice: Bool?,
        pendingNewInstall: Bool,
        hasDataFromEarlierInstall: () -> Bool,
        isAvailable: () -> Bool
    ) -> DefaultChoice {
        if storedChoice != nil { return .keepStoredChoice }
        if !pendingNewInstall, hasDataFromEarlierInstall() { return .turnOffForExistingInstall }
        return isAvailable() ? .turnOnForNewInstall : .waitForAvailability
    }

    /// Settles iCloud's default. Call first in `App.init()`, before anything writes a
    /// setting, so a new install is told apart from an existing one.
    /// `domainName` names the store's own saved values (the app's bundle identifier
    /// for `.standard`, or a suite's name).
    nonisolated static func registerDefaultChoice(
        in defaults: UserDefaults = .standard,
        domainName: String? = Bundle.main.bundleIdentifier
    ) {
        let choice = defaultChoice(
            storedChoice: defaults.object(forKey: SettingsKey.iCloudSyncEnabled) as? Bool,
            pendingNewInstall: defaults.bool(forKey: pendingNewInstallDefaultKey),
            hasDataFromEarlierInstall: {
                // Saved values only: registered defaults and other domains don't count.
                let domain = domainName.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
                return domain.keys.contains { $0.hasPrefix("nuvio.") && $0 != pendingNewInstallDefaultKey }
            },
            isAvailable: { isKeyValueStoreAvailable() }
        )
        switch choice {
        case .keepStoredChoice:
            defaults.removeObject(forKey: pendingNewInstallDefaultKey)
        case .turnOffForExistingInstall:
            defaults.set(false, forKey: SettingsKey.iCloudSyncEnabled)
        case .turnOnForNewInstall:
            defaults.set(true, forKey: SettingsKey.iCloudSyncEnabled)
            defaults.removeObject(forKey: pendingNewInstallDefaultKey)
        case .waitForAvailability:
            defaults.set(true, forKey: pendingNewInstallDefaultKey)
        }
    }

    /// Last change wins: iCloud's settings replace this Apple TV's only when iCloud
    /// was written after this Apple TV's settings last changed.
    nonisolated static func remoteWins(cloudModified: Double?, localModified: Date?) -> Bool {
        guard let cloudModified else { return localModified == nil }
        guard let localModified else { return true }
        return cloudModified > localModified.timeIntervalSince1970
    }

    /// The other half: this Apple TV's settings go to iCloud only when they changed
    /// after iCloud's were written, or iCloud has none. A tie pushes nothing.
    nonisolated static func localWins(cloudModified: Double?, localModified: Date?) -> Bool {
        guard let cloudModified else { return true }
        guard let localModified else { return false }
        return localModified.timeIntervalSince1970 > cloudModified
    }

    /// Starts observing iCloud and local UserDefaults changes.
    func start() {
        guard isEnabled, !didStart else { return }
        didStart = true

        let center = NotificationCenter.default

        // Inbound changes from iCloud
        observers.append(center.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default,
            queue: .main
        ) { [weak self] notification in
            let changedKeys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled else { return }
                self.handleExternalChange(reason: reason, changedKeys: changedKeys)
            }
        })

        // Outbound local changes
        // UserDefaults writes can hold a store lock; this Task hops to MainActor without blocking the posting thread.
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            if let source = notification.object as? UserDefaults, source === iCloudSyncStatusDefaults { return }
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled, !self.isApplyingRemote else { return }
                self.schedulePush()
            }
        })

        // Initial check and registration with iCloud
        NSUbiquitousKeyValueStore.default.synchronize()
        lastKnownLocalPayloads = currentLocalPayloads().mapValues { $0 as NSDictionary }
        if isEnabled {
            if state == .off || state == .unavailable { state = .idle }
            applyRemoteChanges(changedKeys: nil)
            schedulePush()
        }
    }

    private func handleExternalChange(reason: Int?, changedKeys: [String]?) {
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            state = .failed(L10n.string(
                "tvos_settings_icloud_error_quota",
                fallback: "iCloud's storage limit for settings was reached"
            ))
            return
        }
        // After an iCloud account change, everything may differ.
        applyRemoteChanges(changedKeys: reason == NSUbiquitousKeyValueStoreAccountChange ? nil : changedKeys)
    }

    /// Removes the observers so a test can check `start()` from a stopped manager.
    func stopForTesting() {
        pushDebounceTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        didStart = false
    }

    /// Trigger an immediate sync (both push local and pull remote).
    func syncNow() {
        guard isEnabled else { return }
        guard Self.isKeyValueStoreAvailable() else {
            state = .unavailable
            return
        }
        if state == .unavailable || state == .off { state = .idle }
        noteLocalChanges(in: currentLocalPayloads())
        applyRemoteChanges(changedKeys: nil)
        pushLocalSettingsToCloud()
    }

    // MARK: - Outbound: Push to iCloud

    private func schedulePush() {
        pushDebounceTask?.cancel()
        if case .failed = state {} else if state != .unavailable { state = .pending }
        pushDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000) // 1.5 seconds debounce
            guard !Task.isCancelled else { return }
            self.pushLocalSettingsToCloud()
        }
    }

    /// Writes the payloads that differ from iCloud and returns whether it wrote any.
    ///
    /// Recording the sync date is itself a UserDefaults change, and applying iCloud
    /// values posts one too. Pushing only what differs lets those notifications end in
    /// a push that writes nothing, instead of a new write every 1.5 seconds.
    @discardableResult
    private func pushLocalSettingsToCloud() -> Bool {
        guard isEnabled, !isApplyingRemote else { return false }

        let store = NSUbiquitousKeyValueStore.default
        let localPayloads = currentLocalPayloads()
        noteLocalChanges(in: localPayloads)

        let cloud = store.dictionaryRepresentation
        // Only a change made here after iCloud's was written is pushed. Otherwise two
        // Apple TVs whose settings differ (one following its Nuvio account, say) would
        // keep answering each other's push with their own.
        let cloudModified = cloud[Self.cloudTimestampKey] as? Double
        let pushLocal = Self.localWins(cloudModified: cloudModified, localModified: lastLocalChange)
        // Either way, sign-in secrets an older version stored in iCloud are removed.
        let changed = Self.payloadsToPush(local: pushLocal ? localPayloads : [:], cloud: cloud)
        guard !changed.isEmpty else {
            if state == .pending { state = .idle }
            return false
        }

        for (key, payload) in changed {
            store.set(payload, forKey: key)
        }
        if pushLocal {
            // The time of the change being saved, so another Apple TV compares changes, not saves.
            store.set((lastLocalChange ?? Date()).timeIntervalSince1970, forKey: Self.cloudTimestampKey)
        }
        // `synchronize()` only says the values are queued for upload, so the status
        // reports a save on this Apple TV, never that iCloud has them.
        if store.synchronize() {
            recordLocalSave()
            state = .idle
        } else {
            state = .unavailable
        }
        return true
    }

    /// Settings as they stand on this Apple TV, keyed as iCloud stores them.
    private func currentLocalPayloads() -> [String: [String: Any]] {
        var localPayloads: [String: [String: Any]] = [:]
        for profileId in collectProfileIds() {
            let profileDefaults = ProfileSettings.store(for: profileId)
            localPayloads["\(Self.profileSettingsPrefix)\(profileId)"] = extractSettingsPayload(from: profileDefaults)
        }
        // Global settings in UserDefaults.standard
        localPayloads[Self.globalSettingsKey] = extractSettingsPayload(from: .standard)
        return localPayloads
    }

    /// Records when this Apple TV's own settings last changed, for last-change-wins.
    /// Writes that change no synced setting (and settings applied from iCloud,
    /// which update the baseline first) don't count.
    private func noteLocalChanges(in payloads: [String: [String: Any]]) {
        let current = payloads.mapValues { $0 as NSDictionary }
        defer { lastKnownLocalPayloads = current }
        guard !lastKnownLocalPayloads.isEmpty,
              Self.payloadsDiffer(current, lastKnownLocalPayloads) else { return }
        let now = Date()
        lastLocalChange = now
        iCloudSyncStatusDefaults.set(now, forKey: Self.lastLocalChangeKey)
    }

    nonisolated static func payloadsDiffer(_ lhs: [String: NSDictionary], _ rhs: [String: NSDictionary]) -> Bool {
        let keys = Set(lhs.keys).union(rhs.keys)
        return keys.contains { key in
            let left = lhs[key] ?? [:]
            let right = rhs[key] ?? [:]
            return !left.isEqual(right)
        }
    }

    /// Local settings updates retain current behavior. Old secret fields are
    /// removed from every managed iCloud dictionary, including dictionaries
    /// with no local settings, while other cloud settings are preserved.
    nonisolated static func payloadsToPush(
        local: [String: [String: Any]],
        cloud: [String: Any]
    ) -> [String: [String: Any]] {
        let managedKeys = Set(local.keys).union(cloud.keys.filter(isManagedSettingsPayloadKey))
        var changed: [String: [String: Any]] = [:]
        for key in managedKeys where isManagedSettingsPayloadKey(key) {
            let localPayload = local[key] ?? [:]
            guard let stored = cloud[key] as? NSDictionary,
                  let storedDictionary = stored as? [String: Any] else {
                if !localPayload.isEmpty { changed[key] = localPayload }
                continue
            }

            let sanitized = sanitizeCredentialValues(in: storedDictionary)
            let hadSecretFields = !stored.isEqual(to: sanitized)
            if hadSecretFields {
                var merged = sanitized
                localPayload.forEach { merged[$0.key] = $0.value }
                if !stored.isEqual(to: merged) {
                    changed[key] = merged
                }
            } else if !localPayload.isEmpty, !stored.isEqual(to: localPayload) {
                changed[key] = localPayload
            }
        }
        return changed
    }

    nonisolated private static func isManagedSettingsPayloadKey(_ key: String) -> Bool {
        key == "nuvio.icloud.global.settings" || key.hasPrefix("nuvio.icloud.profile.settings.")
    }

    nonisolated private static func sanitizeCredentialValues(in payload: [String: Any]) -> [String: Any] {
        var sanitized: [String: Any] = [:]
        for (key, value) in payload {
            guard !isSecretField(key) else { continue }
            sanitized[key] = value
        }
        return sanitized
    }

    nonisolated private static func hasLegacyCredentialFields(in cloud: [String: Any]) -> Bool {
        cloud.contains { key, value in
            guard isManagedSettingsPayloadKey(key),
                  let payload = value as? [String: Any] else { return false }
            return payload.keys.contains(where: isSecretField)
        }
    }

    nonisolated private static func isSecretField(_ key: String) -> Bool {
        SettingsSyncPolicy.secretKeys.contains(key)
    }

    private func recordLocalSave() {
        let now = Date()
        lastLocalSave = now
        iCloudSyncStatusDefaults.set(now, forKey: Self.lastLocalSaveKey)
    }

    private func recordRemoteChange() {
        let now = Date()
        lastRemoteChange = now
        iCloudSyncStatusDefaults.set(now, forKey: Self.lastRemoteChangeKey)
    }

    // MARK: - Inbound: Pull from iCloud

    private func applyRemoteChanges(changedKeys: [String]?) {
        guard isEnabled else { return }
        let store = NSUbiquitousKeyValueStore.default
        let hasLegacyCredentials = Self.hasLegacyCredentialFields(in: store.dictionaryRepresentation)

        // A signed-in Nuvio account syncs settings; applying iCloud's too would let
        // the two overwrite each other. iCloud keeps the copy that is pushed to it.
        // Settings changed here after iCloud's were written win, and are pushed.
        let cloudModified = store.object(forKey: Self.cloudTimestampKey) as? Double
        guard !isBackupOnly,
              Self.remoteWins(cloudModified: cloudModified, localModified: lastLocalChange) else {
            schedulePush()
            return
        }

        isApplyingRemote = true
        defer { isApplyingRemote = false }

        var changedAny = false
        let allCloudKeys = store.dictionaryRepresentation.keys

        // Apply profile-scoped settings
        for key in allCloudKeys where key.hasPrefix(Self.profileSettingsPrefix) {
            if let changedKeys, !changedKeys.contains(key) {
                continue
            }
            let profileId = String(key.dropFirst(Self.profileSettingsPrefix.count))
            guard !profileId.isEmpty, let dict = store.dictionary(forKey: key) else { continue }

            let profileDefaults = ProfileSettings.store(for: profileId)
            if applySettingsPayload(dict, to: profileDefaults) { changedAny = true }
        }

        // Apply global settings
        if changedKeys == nil || (changedKeys?.contains(Self.globalSettingsKey) ?? false) {
            if let globalDict = store.dictionary(forKey: Self.globalSettingsKey) {
                if applySettingsPayload(globalDict, to: .standard) { changedAny = true }
            }
        }

        // Applied values are not local changes: move the baseline past them first.
        lastKnownLocalPayloads = currentLocalPayloads().mapValues { $0 as NSDictionary }

        if changedAny {
            recordRemoteChange()
            // Notify UI to refresh appearance, layout, integrations
            AppLocaleManager.shared.reloadFromProfileStore()
            AppFontManager.shared.reloadFromProfileStore()
            NotificationCenter.default.post(name: Self.iCloudSettingsDidSyncNotification, object: nil)
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
        }
        if hasLegacyCredentials { schedulePush() }
    }

    // MARK: - Helpers

    private func collectProfileIds() -> Set<String> {
        var ids: Set<String> = ["guest", "default", "1", "2", "3", "4", "5", "6"]
        if let active = ProfileSettings.activeProfileID {
            ids.insert(active)
        }
        return ids
    }

    func extractSettingsPayload(from defaults: UserDefaults) -> [String: Any] {
        var payload: [String: Any] = [:]
        for key in SettingsKey.all {
            guard SettingsSyncPolicy.syncsThroughICloud(key) else { continue }
            if let value = defaults.object(forKey: key) {
                // Only encode plist-compatible types supported by NSUbiquitousKeyValueStore
                if let str = value as? String {
                    payload[key] = str
                } else if let num = value as? NSNumber {
                    payload[key] = num
                } else if let data = value as? Data {
                    payload[key] = data
                } else if let array = value as? [String] {
                    payload[key] = array
                }
            }
        }
        return payload
    }

    /// Writes the iCloud values that differ from `defaults` and returns whether it wrote any.
    @discardableResult
    func applySettingsPayload(_ payload: [String: Any], to defaults: UserDefaults) -> Bool {
        var changed = false
        let safePayload = Self.sanitizeCredentialValues(in: payload)
        for (key, value) in safePayload {
            // What an older version or another Apple TV stored for this Apple TV's
            // own playback chain is left alone.
            guard SettingsKey.all.contains(key),
                  SettingsSyncPolicy.syncsThroughICloud(key) else { continue }
            // Don't overwrite if identical
            let currentVal = defaults.object(forKey: key)
            if let strVal = value as? String, (currentVal as? String) != strVal {
                defaults.set(strVal, forKey: key)
                changed = true
            } else if let numVal = value as? NSNumber, (currentVal as? NSNumber) != numVal {
                defaults.set(numVal, forKey: key)
                changed = true
            } else if let dataVal = value as? Data, (currentVal as? Data) != dataVal {
                defaults.set(dataVal, forKey: key)
                changed = true
            } else if let arrayVal = value as? [String], (currentVal as? [String]) != arrayVal {
                defaults.set(arrayVal, forKey: key)
                changed = true
            }
        }

        if payload[SettingsKey.trailerSound] as? Bool != nil {
            ProfileSettings.markTrailerSoundExplicit(in: defaults)
        } else if payload[SettingsKey.trailerSound] == nil,
                  let legacySound = payload[SettingsKey.trailerPreviewSound] as? Bool {
            ProfileSettings.importLegacyTrailerSoundIfNeeded(legacySound, in: defaults)
        }
        return changed
    }
}
