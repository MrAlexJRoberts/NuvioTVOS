//
//  SettingsMigrations.swift
//  NuvioTV
//
//  Numbered, run-once changes to stored settings. Each settings store records the
//  last step it ran (`schemaVersionKey`), so a step runs once per store, in order,
//  and an update that skips versions runs every step in between.
//
//  Adding a step: append it with the next number, make it safe to run on any
//  store (a profile's or the shared one), and write only values an older build can
//  ignore or read. Never renumber or remove a step that has shipped.
//

import Foundation

struct SettingsMigration: Sendable {
    let version: Int
    let summary: String
    let apply: @Sendable (UserDefaults) -> Void
}

enum SettingsMigrator {
    /// Per store, not synced (not in `SettingsKey.all`).
    static let schemaVersionKey = "nuvio.tv.settings.schemaVersion"

    static let steps: [SettingsMigration] = [
        SettingsMigration(
            version: 1,
            summary: "Text Size: percentages from a test build become presets",
            apply: { defaults in
                guard let stored = defaults.object(forKey: SettingsKey.textSize) else { return }
                let preset = TextSizePreference(stored: stored)
                if (stored as? String) != preset.rawValue {
                    defaults.set(preset.rawValue, forKey: SettingsKey.textSize)
                }
            }
        ),
    ]

    static var currentVersion: Int { steps.map(\.version).max() ?? 0 }

    /// Runs the steps this store hasn't run yet, oldest first. Returns their versions.
    @discardableResult
    static func migrate(_ defaults: UserDefaults, steps: [SettingsMigration] = SettingsMigrator.steps) -> [Int] {
        let done = defaults.integer(forKey: schemaVersionKey)
        let pending = steps.filter { $0.version > done }.sorted { $0.version < $1.version }
        for step in pending {
            step.apply(defaults)
            defaults.set(step.version, forKey: schemaVersionKey)
        }
        return pending.map(\.version)
    }
}
