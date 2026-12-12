import XCTest
@testable import NuvioTV

/// iCloud Settings Sync's default for new installs, and its last-change-wins rule.
final class ICloudSyncDecisionTests: XCTestCase {
    // MARK: Default for new installs

    func testAStoredChoiceIsNeverChanged() {
        var checkedData = false
        let choice = ICloudSettingsSyncManager.defaultChoice(
            storedChoice: false,
            pendingNewInstall: true,
            hasDataFromEarlierInstall: { checkedData = true; return false },
            isAvailable: { true }
        )
        XCTAssertEqual(choice, .keepStoredChoice)
        XCTAssertFalse(checkedData)
    }

    func testAnExistingInstallKeepsSyncOff() {
        let choice = ICloudSettingsSyncManager.defaultChoice(
            storedChoice: nil,
            pendingNewInstall: false,
            hasDataFromEarlierInstall: { true },
            isAvailable: { true }
        )
        XCTAssertEqual(choice, .turnOffForExistingInstall)
    }

    func testANewInstallTurnsOnOnlyWhereICloudWorks() {
        XCTAssertEqual(ICloudSettingsSyncManager.defaultChoice(
            storedChoice: nil, pendingNewInstall: false,
            hasDataFromEarlierInstall: { false }, isAvailable: { true }
        ), .turnOnForNewInstall)
        // A free-account build has no iCloud entitlement.
        XCTAssertEqual(ICloudSettingsSyncManager.defaultChoice(
            storedChoice: nil, pendingNewInstall: false,
            hasDataFromEarlierInstall: { false }, isAvailable: { false }
        ), .waitForAvailability)
    }

    /// A new install that waited has written settings since; it is still new.
    func testAWaitingNewInstallIsNotMistakenForAnExistingOne() {
        XCTAssertEqual(ICloudSettingsSyncManager.defaultChoice(
            storedChoice: nil, pendingNewInstall: true,
            hasDataFromEarlierInstall: { true }, isAvailable: { true }
        ), .turnOnForNewInstall)
    }

    func testRegisteringKeepsAnExplicitChoice() throws {
        let suite = "nuvio.tests.icloud-default.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: SettingsKey.iCloudSyncEnabled)
        defaults.set(true, forKey: ICloudSettingsSyncManager.pendingNewInstallDefaultKey)

        ICloudSettingsSyncManager.registerDefaultChoice(in: defaults, domainName: suite)

        XCTAssertEqual(defaults.object(forKey: SettingsKey.iCloudSyncEnabled) as? Bool, false)
        XCTAssertNil(defaults.object(forKey: ICloudSettingsSyncManager.pendingNewInstallDefaultKey))
    }

    func testRegisteringTurnsSyncOffForAnExistingInstall() throws {
        let suite = "nuvio.tests.icloud-default.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("Modern", forKey: SettingsKey.homeLayout)

        ICloudSettingsSyncManager.registerDefaultChoice(in: defaults, domainName: suite)

        XCTAssertEqual(defaults.object(forKey: SettingsKey.iCloudSyncEnabled) as? Bool, false)
    }

    /// Whether iCloud works in the test host varies, so either outcome may be right;
    /// what matters is that a new install is never left both off and not waiting.
    func testRegisteringANewInstallTurnsOnOrWaits() throws {
        let suite = "nuvio.tests.icloud-default.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        ICloudSettingsSyncManager.registerDefaultChoice(in: defaults, domainName: suite)

        let enabled = defaults.object(forKey: SettingsKey.iCloudSyncEnabled) as? Bool
        let pending = defaults.bool(forKey: ICloudSettingsSyncManager.pendingNewInstallDefaultKey)
        XCTAssertTrue((enabled == true && !pending) || (enabled == nil && pending))
    }

    // MARK: Last change wins

    func testTheLaterChangeWinsAndATiePushesNothing() {
        let five = Date(timeIntervalSince1970: 5)
        let ten = Date(timeIntervalSince1970: 10)

        XCTAssertTrue(ICloudSettingsSyncManager.remoteWins(cloudModified: 10, localModified: five))
        XCTAssertFalse(ICloudSettingsSyncManager.localWins(cloudModified: 10, localModified: five))

        XCTAssertFalse(ICloudSettingsSyncManager.remoteWins(cloudModified: 5, localModified: ten))
        XCTAssertTrue(ICloudSettingsSyncManager.localWins(cloudModified: 5, localModified: ten))

        // After a push, iCloud holds this Apple TV's own change time: neither side acts.
        XCTAssertFalse(ICloudSettingsSyncManager.remoteWins(cloudModified: 5, localModified: five))
        XCTAssertFalse(ICloudSettingsSyncManager.localWins(cloudModified: 5, localModified: five))
    }

    func testAnAppleTVWithNoChangesAdoptsICloudAndPushesNothing() {
        XCTAssertTrue(ICloudSettingsSyncManager.remoteWins(cloudModified: 5, localModified: nil))
        XCTAssertFalse(ICloudSettingsSyncManager.localWins(cloudModified: 5, localModified: nil))
    }

    func testAnEmptyICloudTakesThisAppleTVsSettings() {
        XCTAssertTrue(ICloudSettingsSyncManager.localWins(cloudModified: nil, localModified: nil))
        XCTAssertTrue(ICloudSettingsSyncManager.localWins(cloudModified: nil, localModified: Date()))
        XCTAssertFalse(ICloudSettingsSyncManager.remoteWins(cloudModified: nil, localModified: Date()))
    }

    func testOnlyRealSettingChangesCount() {
        let base: [String: NSDictionary] = ["nuvio.icloud.global.settings": ["a": 1] as NSDictionary]
        XCTAssertFalse(ICloudSettingsSyncManager.payloadsDiffer(base, base))
        XCTAssertFalse(ICloudSettingsSyncManager.payloadsDiffer(
            base, ["nuvio.icloud.global.settings": ["a": NSNumber(value: 1)] as NSDictionary]
        ))
        XCTAssertTrue(ICloudSettingsSyncManager.payloadsDiffer(
            base, ["nuvio.icloud.global.settings": ["a": 2] as NSDictionary]
        ))
        // A profile with no settings equals a missing one.
        XCTAssertFalse(ICloudSettingsSyncManager.payloadsDiffer(
            base.merging(["nuvio.icloud.profile.settings.1": NSDictionary()]) { $1 }, base
        ))
    }
}
