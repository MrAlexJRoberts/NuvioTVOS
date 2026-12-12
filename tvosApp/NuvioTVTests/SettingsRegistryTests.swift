import XCTest
@testable import NuvioTV

/// The generated settings registry, typed access, the ten Settings pages and migrations.
final class SettingsRegistryTests: XCTestCase {
    // MARK: Registry

    func testEachSettingIsListedOnce() {
        let keys = SettingsRegistry.definitions.map(\.key)
        XCTAssertGreaterThan(keys.count, 200)
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testDefaultsMatchWhatTheScreensShow() {
        // Details and Settings used to disagree on this one.
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.backgroundTrailersEnabled)?.defaultValue, .bool(true))
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.frameRateMatching)?.defaultValue, .text("Always"))
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.iCloudSyncEnabled)?.store, .global)
    }

    func testPagesFollowTheTenCategories() {
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.frameRateMatching)?.pages, [.pictureSound])
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.forcedSubtitles)?.pages, [.subtitles])
        XCTAssertEqual(SettingsRegistry.definition(for: SettingsKey.accountSyncWatchState)?.pages, [.sync])
        XCTAssertFalse(SettingsRegistry.definitions(on: .playback).isEmpty)
    }

    /// Picture & Sound is tuned per Apple TV, so iCloud leaves it alone.
    func testPictureAndSoundSettingsStayOutOfICloud() {
        for definition in SettingsRegistry.definitions(on: .pictureSound) where definition.inSettingsList {
            XCTAssertFalse(SettingsSyncPolicy.syncsThroughICloud(definition.key), definition.key)
        }
    }

    func testTypedAccessUsesTheRegistryDefault() throws {
        let suite = "nuvio.tests.registry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let trailers = try XCTUnwrap(SettingsRegistry.bool(SettingsKey.backgroundTrailersEnabled))
        XCTAssertTrue(trailers.value(in: defaults))
        trailers.set(false, in: defaults)
        XCTAssertFalse(trailers.value(in: defaults))

        // Asking with the wrong type gives nothing rather than a wrong value.
        XCTAssertNil(SettingsRegistry.int(SettingsKey.backgroundTrailersEnabled))
        XCTAssertNil(SettingsRegistry.bool("not.a.setting"))
    }

    func testAValueOfTheWrongTypeReadsAsTheDefault() throws {
        let suite = "nuvio.tests.registry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frameRate = try XCTUnwrap(SettingsRegistry.string(SettingsKey.frameRateMatching))
        defaults.set(3, forKey: SettingsKey.frameRateMatching)
        XCTAssertEqual(frameRate.value(in: defaults), "Always")
    }

    func testReadsAreStrictAboutType() throws {
        let suite = "nuvio.tests.registry.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "nuvio.tests.value"

        // A switch reads only a stored Boolean.
        defaults.set(true, forKey: key)
        XCTAssertEqual(Bool.read(key, from: defaults), true)

        // UserDefaults can retain CFBoolean when overwritten with an equal
        // numeric value. Remove the old value so this tests the stored type,
        // not Foundation's handling of equivalent writes.
        defaults.removeObject(forKey: key)
        defaults.set(1, forKey: key)
        XCTAssertNil(Bool.read(key, from: defaults))
        defaults.set(2, forKey: key)
        XCTAssertNil(Bool.read(key, from: defaults))
        XCTAssertFalse(TypedSetting(key: key, defaultValue: false).value(in: defaults))

        // A whole number is never truncated or taken from a Boolean.
        defaults.set(2.5, forKey: key)
        XCTAssertNil(Int.read(key, from: defaults))
        defaults.set(2.0, forKey: key)
        XCTAssertEqual(Int.read(key, from: defaults), 2)
        defaults.set(true, forKey: key)
        XCTAssertNil(Int.read(key, from: defaults))
        defaults.set(-7, forKey: key)
        XCTAssertEqual(Int.read(key, from: defaults), -7)
        defaults.set(1e300, forKey: key)
        XCTAssertNil(Int.read(key, from: defaults))

        // A decimal takes any number but a Boolean.
        defaults.set(3, forKey: key)
        XCTAssertEqual(Double.read(key, from: defaults), 3)
        defaults.set(false, forKey: key)
        XCTAssertNil(Double.read(key, from: defaults))

        defaults.set("3", forKey: key)
        XCTAssertNil(Int.read(key, from: defaults))
        XCTAssertEqual(String.read(key, from: defaults), "3")
    }

    // MARK: Categories

    func testThereAreTenCategoriesAndEveryGroupHoldsThemAll() {
        XCTAssertEqual(SettingsCategory.allCases.count, 10)
        let grouped = SettingsPageGroup.allCases.flatMap(\.categories)
        XCTAssertEqual(Set(grouped), Set(SettingsCategory.allCases))
        XCTAssertEqual(grouped.count, SettingsCategory.allCases.count)
        for category in SettingsCategory.allCases {
            XCTAssertFalse(category.title.isEmpty)
            XCTAssertFalse(category.subtitle.isEmpty)
        }
    }

    // MARK: Migrations

    func testMigrationsRunOnceInOrder() throws {
        let suite = "nuvio.tests.migrations.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = MigrationLog()
        let steps = [3, 1, 2].map { version in
            SettingsMigration(version: version, summary: "step \(version)") { _ in log.append(version) }
        }

        XCTAssertEqual(SettingsMigrator.migrate(defaults, steps: steps), [1, 2, 3])
        XCTAssertEqual(log.values, [1, 2, 3])
        XCTAssertEqual(SettingsMigrator.migrate(defaults, steps: steps), [])
        XCTAssertEqual(defaults.integer(forKey: SettingsMigrator.schemaVersionKey), 3)

        let later = steps + [SettingsMigration(version: 4, summary: "step 4") { _ in log.append(4) }]
        XCTAssertEqual(SettingsMigrator.migrate(defaults, steps: later), [4])
        XCTAssertEqual(log.values, [1, 2, 3, 4])
    }

    func testTextSizePercentagesBecomePresets() throws {
        let suite = "nuvio.tests.migrations.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(130, forKey: SettingsKey.textSize)

        SettingsMigrator.migrate(defaults)

        XCTAssertEqual(defaults.string(forKey: SettingsKey.textSize), TextSizePreference.extraLarge.rawValue)
        XCTAssertEqual(defaults.integer(forKey: SettingsMigrator.schemaVersionKey), SettingsMigrator.currentVersion)
    }

    func testAPresetAlreadyStoredIsLeftAlone() throws {
        let suite = "nuvio.tests.migrations.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(TextSizePreference.large.rawValue, forKey: SettingsKey.textSize)

        SettingsMigrator.migrate(defaults)

        XCTAssertEqual(defaults.string(forKey: SettingsKey.textSize), TextSizePreference.large.rawValue)
    }

    func testTheSchemaVersionNeverSyncs() {
        XCTAssertFalse(SettingsKey.all.contains(SettingsMigrator.schemaVersionKey))
    }
}

private final class MigrationLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int] = []

    var values: [Int] { lock.withLock { stored } }

    func append(_ value: Int) {
        lock.withLock { stored.append(value) }
    }
}
