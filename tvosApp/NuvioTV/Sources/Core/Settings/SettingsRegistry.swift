//
//  SettingsRegistry.swift
//  NuvioTV
//
//  One typed description of every setting: its default, where it is stored, which
//  Settings pages show it and how far it syncs. The table itself is generated from
//  the app's `@AppStorage` declarations (SettingsRegistry+Generated.swift), so it
//  can't drift from the screens; `scripts/generate_settings_registry.py --check`
//  fails when two declarations of one setting disagree on its default.
//

import Foundation

/// A setting's default, as its `@AppStorage` declarations give it.
enum SettingDefault: Hashable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case text(String)
    /// The default is code (an enum's raw value, a computed constant), not a literal.
    case expression
}

/// Where a setting lives.
enum SettingStore: Hashable, Sendable {
    /// The active profile's settings (`ProfileSettings.current`, the app's default
    /// `AppStorage` store).
    case profile
    /// Shared by every profile on this Apple TV (`UserDefaults.standard`).
    case global

    var defaults: UserDefaults {
        switch self {
        case .profile: return ProfileSettings.current
        case .global: return .standard
        }
    }
}

struct SettingDefinition: Hashable, Sendable {
    let key: String
    let defaultValue: SettingDefault
    let store: SettingStore
    /// The Settings pages that show it, in sidebar order; empty for settings changed
    /// elsewhere (the player, Details, Home).
    let pages: [SettingsCategory]
    /// Listed in `SettingsKey.all`, the settings the Nuvio account and iCloud consider.
    let inSettingsList: Bool

    init(_ key: String, _ defaultValue: SettingDefault, store: SettingStore,
         pages: [SettingsCategory], inSettingsList: Bool) {
        self.key = key
        self.defaultValue = defaultValue
        self.store = store
        self.pages = pages
        self.inSettingsList = inSettingsList
    }

    /// How far it travels (`SettingsSyncPolicy`).
    var scope: SettingSyncScope { SettingsSyncPolicy.scope(for: key) }
}

enum SettingsRegistry {
    private static let byKey: [String: SettingDefinition] = Dictionary(
        definitions.map { ($0.key, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    static func definition(for key: String) -> SettingDefinition? { byKey[key] }

    /// The settings a page shows, for tooling and tests.
    static func definitions(on page: SettingsCategory) -> [SettingDefinition] {
        definitions.filter { $0.pages.contains(page) }
    }

    /// A typed handle on a setting whose default is a literal of that type; nil
    /// otherwise, so a wrong type is caught where it's asked for.
    static func bool(_ key: String) -> TypedSetting<Bool>? {
        guard case .bool(let value)? = byKey[key]?.defaultValue else { return nil }
        return TypedSetting(key: key, defaultValue: value)
    }

    static func int(_ key: String) -> TypedSetting<Int>? {
        guard case .int(let value)? = byKey[key]?.defaultValue else { return nil }
        return TypedSetting(key: key, defaultValue: value)
    }

    static func double(_ key: String) -> TypedSetting<Double>? {
        guard case .double(let value)? = byKey[key]?.defaultValue else { return nil }
        return TypedSetting(key: key, defaultValue: value)
    }

    static func string(_ key: String) -> TypedSetting<String>? {
        guard case .text(let value)? = byKey[key]?.defaultValue else { return nil }
        return TypedSetting(key: key, defaultValue: value)
    }
}

/// A value `UserDefaults` stores as a property-list scalar. Reads are strict: a value
/// of another type reads as absent (so the default applies) rather than being
/// converted, because a converted value would be a guess.
protocol SettingValue: Sendable {
    static func read(_ key: String, from defaults: UserDefaults) -> Self?
}

private extension NSNumber {
    /// Stored as a Boolean (`CFBoolean`), as `@AppStorage` and `set(_: Bool…)` store it.
    var isBoolean: Bool { CFGetTypeID(self) == CFBooleanGetTypeID() }
}

extension Bool: SettingValue {
    /// Only a stored Boolean: 0, 1 or 2 stored as a number is not a switch's value.
    static func read(_ key: String, from defaults: UserDefaults) -> Bool? {
        guard let number = defaults.object(forKey: key) as? NSNumber, number.isBoolean else { return nil }
        return number.boolValue
    }
}

extension Int: SettingValue {
    /// A whole number only: 2.5 is not read as 2, nor true as 1. 2.0 reads as 2.
    static func read(_ key: String, from defaults: UserDefaults) -> Int? {
        guard let number = defaults.object(forKey: key) as? NSNumber, !number.isBoolean else { return nil }
        if CFNumberIsFloatType(number) {
            return Int(exactly: number.doubleValue)
        }
        return Int(exactly: number.int64Value)
    }
}

extension Double: SettingValue {
    /// Any number except a Boolean; a whole number reads as its exact value.
    static func read(_ key: String, from defaults: UserDefaults) -> Double? {
        guard let number = defaults.object(forKey: key) as? NSNumber, !number.isBoolean else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }
}

extension String: SettingValue {
    static func read(_ key: String, from defaults: UserDefaults) -> String? {
        defaults.object(forKey: key) as? String
    }
}

/// Reads a setting with the default the screens use, so code outside a view doesn't
/// repeat (and drift from) the `@AppStorage` default.
struct TypedSetting<Value: SettingValue>: Sendable {
    let key: String
    let defaultValue: Value

    /// The stored value, or the default when unset or of another type.
    func value(in defaults: UserDefaults) -> Value {
        Value.read(key, from: defaults) ?? defaultValue
    }

    func set(_ value: Value, in defaults: UserDefaults) {
        defaults.set(value, forKey: key)
    }
}
