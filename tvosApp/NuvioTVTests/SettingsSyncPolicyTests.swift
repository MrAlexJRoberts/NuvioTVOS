import XCTest
@testable import NuvioTV

/// What leaves this Apple TV, and through which sync.
final class SettingsSyncPolicyTests: XCTestCase {
    func testSecretsNeverSync() {
        for key in SettingsSyncPolicy.secretKeys {
            XCTAssertEqual(SettingsSyncPolicy.scope(for: key), .secret, key)
            XCTAssertFalse(SettingsSyncPolicy.syncsThroughICloud(key), key)
        }
    }

    /// A misspelt key would silently sync; every listed key must be a real setting.
    func testEveryClassifiedKeyIsARealSetting() {
        let all = Set(SettingsKey.all)
        for key in SettingsSyncPolicy.deviceSpecificPlayback.union(SettingsSyncPolicy.localNetworkIndexes) {
            XCTAssertTrue(all.contains(key), key)
        }
    }

    func testDeviceSpecificPlaybackStaysOutOfICloud() {
        XCTAssertFalse(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.frameRateMatching))
        XCTAssertFalse(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.hdr10ToneMapTargetPeakNits))
        XCTAssertFalse(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.smbLibraryIndex))
        // Preferences that suit any Apple TV still sync.
        XCTAssertTrue(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.subtitleLanguage))
        XCTAssertTrue(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.homeLayout))
        XCTAssertTrue(SettingsSyncPolicy.syncsThroughICloud(SettingsKey.textSize))
    }

    /// The Nuvio account's payload is not changed by the iCloud policy.
    func testDeviceLocalAndAddOnKeysKeepTheirScopes() {
        XCTAssertEqual(SettingsSyncPolicy.scope(for: SettingsKey.doubleBackToExit), .deviceLocal)
        XCTAssertEqual(SettingsSyncPolicy.scope(for: SettingsKey.iCloudSyncEnabled), .deviceLocal)
        XCTAssertEqual(SettingsSyncPolicy.scope(for: SettingsKey.streamAddonManifestURLs), .accountOnly)
    }

    @MainActor
    func testICloudPayloadHoldsOnlySyncedSettings() throws {
        let suite = "nuvio.tests.sync-policy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SettingsKey.frameRateMatching)
        defaults.set("Modern", forKey: SettingsKey.homeLayout)
        defaults.set("large", forKey: SettingsKey.textSize)

        let payload = ICloudSettingsSyncManager.shared.extractSettingsPayload(from: defaults)

        XCTAssertNil(payload[SettingsKey.frameRateMatching])
        XCTAssertEqual(payload[SettingsKey.homeLayout] as? String, "Modern")
        XCTAssertEqual(payload[SettingsKey.textSize] as? String, "large")
        for key in payload.keys {
            XCTAssertEqual(SettingsSyncPolicy.scope(for: key), .synced, key)
        }
    }

    @MainActor
    func testICloudNeverOverwritesThisAppleTVsPlaybackChain() throws {
        let suite = "nuvio.tests.sync-policy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: SettingsKey.frameRateMatching)

        _ = ICloudSettingsSyncManager.shared.applySettingsPayload(
            [SettingsKey.frameRateMatching: true, SettingsKey.homeLayout: "Classic"],
            to: defaults
        )

        XCTAssertEqual(defaults.object(forKey: SettingsKey.frameRateMatching) as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.homeLayout), "Classic")
    }
}
