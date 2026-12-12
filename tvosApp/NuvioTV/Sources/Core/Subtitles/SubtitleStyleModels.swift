//
//  SubtitleStyleModels.swift
//  NuvioTV
//
//  Subtitle appearance, language preferences and AI translation settings, moved
//  unchanged out of SettingsView.swift so that file holds views.
//

import Foundation
import Security
import SwiftUI
import UIKit

/// Typeface options available for subtitle rendering.
enum SubtitleFontOption: String, CaseIterable, Identifiable {
    case system = "System"
    case rounded = "Rounded"
    case serif = "Serif"
    case monospaced = "Monospaced"
    case trebuchetMS = "Trebuchet MS"
    case helveticaNeue = "Helvetica Neue"
    case futura = "Futura"
    case avenirNext = "Avenir Next"
    case georgia = "Georgia"
    case menlo = "Menlo"
    case courierNew = "Courier New"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Monospace"
        case .trebuchetMS: return "Trebuchet MS"
        case .helveticaNeue: return "Helvetica Neue"
        case .futura: return "Futura"
        case .avenirNext: return "Avenir Next"
        case .georgia: return "Georgia"
        case .menlo: return "Menlo"
        case .courierNew: return "Courier New"
        }
    }

    var mpvFontName: String {
        switch self {
        case .system: return ""
        case .rounded: return "Arial Rounded MT Bold"
        case .serif: return "Times New Roman"
        case .monospaced: return "Courier"
        default: return rawValue
        }
    }
}

/// Screen placement options for subtitles.
enum SubtitleVerticalPosition: String, CaseIterable, Identifiable {
    case bottom = "Bottom"
    case top = "Top"

    var id: String { rawValue }
}

enum SubtitleStyleKey {
    static let fontName = "nuvio.tv.settings.subtitleStyle.fontName"
    static let textSize = "nuvio.tv.settings.subtitleStyle.textSize"
    static let bold = "nuvio.tv.settings.subtitleStyle.bold"
    static let verticalAlignment = "nuvio.tv.settings.subtitleStyle.verticalAlignment"
    static let bottomOffset = "nuvio.tv.settings.subtitleStyle.bottomOffset"
    static let horizontalMargin = "nuvio.tv.settings.subtitleStyle.horizontalMargin"
    static let letterSpacing = "nuvio.tv.settings.subtitleStyle.letterSpacing"
    static let textColor = "nuvio.tv.settings.subtitleStyle.textColor"
    static let textOpacity = "nuvio.tv.settings.subtitleStyle.textOpacity"
    static let outlineEnabled = "nuvio.tv.settings.subtitleStyle.outlineEnabled"
    static let outlineColor = "nuvio.tv.settings.subtitleStyle.outlineColor"
    static let outlineWidth = "nuvio.tv.settings.subtitleStyle.outlineWidth"
    static let backgroundEnabled = "nuvio.tv.settings.subtitleStyle.backgroundEnabled"
    static let backgroundColor = "nuvio.tv.settings.subtitleStyle.backgroundColor"
    static let backgroundOpacity = "nuvio.tv.settings.subtitleStyle.backgroundOpacity"
    static let selectedPresetID = "nuvio.tv.settings.subtitleStyle.selectedPresetID"
    static let customPresets = "nuvio.tv.settings.subtitleStyle.customPresets"

    static let all = [
        fontName, textSize, bold, verticalAlignment, bottomOffset, horizontalMargin, letterSpacing,
        textColor, textOpacity, outlineEnabled, outlineColor, outlineWidth,
        backgroundEnabled, backgroundColor, backgroundOpacity, selectedPresetID, customPresets
    ]
}

enum SubtitleStyleDefaults {
    static let fontName = SubtitleFontOption.system.rawValue
    static let textSize = 100        // percent, 5...220
    static let bold = false
    static let verticalAlignment = SubtitleVerticalPosition.bottom.rawValue
    static let bottomOffset = 20     // Positive raises bottom-aligned captions; negative lowers them.
    // Cancel the base 22-point margin at the minimum without moving text offscreen.
    static let bottomOffsetRange = -22...160
    static let horizontalMargin = 25 // 0...200, left+right inset (mpv default is 25)
    static let letterSpacing = 0     // -8...40, negative squeezes, positive opens the text
    static let textColor = "#FFFFFF"
    static let textOpacity = 100     // percent, 20...100
    static let outlineEnabled = true
    static let outlineColor = "#000000"
    static let outlineWidth = 2      // 1...8 pt
    static let backgroundEnabled = false
    static let backgroundColor = "#000000"
    static let backgroundOpacity = 65
}

/// Curated swatch palette shared by the text-color and outline-color pickers.
enum SubtitlePalette {
    static let colors: [String] = [
        "#FFFFFF", "#F2C94C", "#56CCF2", "#EB5757", "#6FCF97",
        "#9B51E0", "#F2994A", "#27AE60", "#2F80ED", "#000000"
    ]
}

/// Snapshot of the persisted subtitle appearance. Read by the player to style
/// every libmpv session and by the settings live preview. Defaults mirror
/// `SubtitleStyleDefaults` so a fresh install renders white, outlined captions.
struct SubtitleStyle: Codable, Equatable, Hashable, Sendable {
    var fontName: String = SubtitleStyleDefaults.fontName
    var textSize: Int = SubtitleStyleDefaults.textSize
    var bold: Bool = SubtitleStyleDefaults.bold
    var verticalAlignment: String = SubtitleStyleDefaults.verticalAlignment
    var bottomOffset: Int = SubtitleStyleDefaults.bottomOffset
    var horizontalMargin: Int = SubtitleStyleDefaults.horizontalMargin
    var letterSpacing: Int = SubtitleStyleDefaults.letterSpacing
    var textColorHex: String = SubtitleStyleDefaults.textColor
    var textOpacity: Int = SubtitleStyleDefaults.textOpacity
    var outlineEnabled: Bool = SubtitleStyleDefaults.outlineEnabled
    var outlineColorHex: String = SubtitleStyleDefaults.outlineColor
    var outlineWidth: Int = SubtitleStyleDefaults.outlineWidth
    var backgroundEnabled: Bool = SubtitleStyleDefaults.backgroundEnabled
    var backgroundColorHex: String = SubtitleStyleDefaults.backgroundColor
    var backgroundOpacity: Int = SubtitleStyleDefaults.backgroundOpacity

    func applyToDefaults(_ defaults: UserDefaults = ProfileSettings.current) {
        defaults.set(fontName, forKey: SubtitleStyleKey.fontName)
        defaults.set(textSize, forKey: SubtitleStyleKey.textSize)
        defaults.set(bold, forKey: SubtitleStyleKey.bold)
        defaults.set(verticalAlignment, forKey: SubtitleStyleKey.verticalAlignment)
        defaults.set(bottomOffset, forKey: SubtitleStyleKey.bottomOffset)
        defaults.set(horizontalMargin, forKey: SubtitleStyleKey.horizontalMargin)
        defaults.set(letterSpacing, forKey: SubtitleStyleKey.letterSpacing)
        defaults.set(textColorHex, forKey: SubtitleStyleKey.textColor)
        defaults.set(textOpacity, forKey: SubtitleStyleKey.textOpacity)
        defaults.set(outlineEnabled, forKey: SubtitleStyleKey.outlineEnabled)
        defaults.set(outlineColorHex, forKey: SubtitleStyleKey.outlineColor)
        defaults.set(outlineWidth, forKey: SubtitleStyleKey.outlineWidth)
        defaults.set(backgroundEnabled, forKey: SubtitleStyleKey.backgroundEnabled)
        defaults.set(backgroundColorHex, forKey: SubtitleStyleKey.backgroundColor)
        defaults.set(backgroundOpacity, forKey: SubtitleStyleKey.backgroundOpacity)
    }

    func matches(_ other: SubtitleStyle) -> Bool {
        fontName == other.fontName
            && textSize == other.textSize
            && bold == other.bold
            && verticalAlignment == other.verticalAlignment
            && bottomOffset == other.bottomOffset
            && horizontalMargin == other.horizontalMargin
            && letterSpacing == other.letterSpacing
            && textColorHex.caseInsensitiveCompare(other.textColorHex) == .orderedSame
            && textOpacity == other.textOpacity
            && outlineEnabled == other.outlineEnabled
            && outlineColorHex.caseInsensitiveCompare(other.outlineColorHex) == .orderedSame
            && outlineWidth == other.outlineWidth
            && backgroundEnabled == other.backgroundEnabled
            && backgroundColorHex.caseInsensitiveCompare(other.backgroundColorHex) == .orderedSame
            && backgroundOpacity == other.backgroundOpacity
    }

    static var current: SubtitleStyle {
        let defaults = ProfileSettings.current
        func intValue(_ key: String, _ fallback: Int) -> Int {
            defaults.object(forKey: key) == nil ? fallback : defaults.integer(forKey: key)
        }
        func boolValue(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        func stringValue(_ key: String, _ fallback: String) -> String {
            defaults.string(forKey: key) ?? fallback
        }
        return SubtitleStyle(
            fontName: stringValue(SubtitleStyleKey.fontName, SubtitleStyleDefaults.fontName),
            textSize: min(220, max(5, intValue(SubtitleStyleKey.textSize, SubtitleStyleDefaults.textSize))),
            bold: boolValue(SubtitleStyleKey.bold, SubtitleStyleDefaults.bold),
            verticalAlignment: stringValue(SubtitleStyleKey.verticalAlignment, SubtitleStyleDefaults.verticalAlignment),
            bottomOffset: min(SubtitleStyleDefaults.bottomOffsetRange.upperBound,
                              max(SubtitleStyleDefaults.bottomOffsetRange.lowerBound,
                                  intValue(SubtitleStyleKey.bottomOffset, SubtitleStyleDefaults.bottomOffset))),
            horizontalMargin: intValue(SubtitleStyleKey.horizontalMargin, SubtitleStyleDefaults.horizontalMargin),
            letterSpacing: intValue(SubtitleStyleKey.letterSpacing, SubtitleStyleDefaults.letterSpacing),
            textColorHex: stringValue(SubtitleStyleKey.textColor, SubtitleStyleDefaults.textColor),
            textOpacity: intValue(SubtitleStyleKey.textOpacity, SubtitleStyleDefaults.textOpacity),
            outlineEnabled: boolValue(SubtitleStyleKey.outlineEnabled, SubtitleStyleDefaults.outlineEnabled),
            outlineColorHex: stringValue(SubtitleStyleKey.outlineColor, SubtitleStyleDefaults.outlineColor),
            outlineWidth: min(8, max(1, intValue(SubtitleStyleKey.outlineWidth, SubtitleStyleDefaults.outlineWidth))),
            backgroundEnabled: boolValue(SubtitleStyleKey.backgroundEnabled, SubtitleStyleDefaults.backgroundEnabled),
            backgroundColorHex: stringValue(SubtitleStyleKey.backgroundColor, SubtitleStyleDefaults.backgroundColor),
            backgroundOpacity: intValue(SubtitleStyleKey.backgroundOpacity, SubtitleStyleDefaults.backgroundOpacity)
        )
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch fontName {
        case "Rounded":
            return .system(size: size, weight: weight, design: .rounded)
        case "Serif":
            return .system(size: size, weight: weight, design: .serif)
        case "Monospace", "Monospaced":
            return .system(size: size, weight: weight, design: .monospaced)
        case "Helvetica Neue", "Trebuchet MS", "Futura", "Avenir Next", "Georgia", "Menlo", "Courier New":
            return .custom(fontName, size: size).weight(weight)
        default:
            // A family from Custom Fonts: by its regular face, a family name alone isn't a font name.
            if let face = SubtitleFontFaces.regularFaceName(family: fontName) {
                return .custom(face, size: size).weight(weight)
            }
            return .system(size: size, weight: weight, design: .default)
        }
    }

    var mpvFontName: String {
        switch fontName {
        case "System": return ""
        case "Rounded": return "Arial Rounded MT Bold"
        case "Serif": return "Times New Roman"
        case "Monospace", "Monospaced": return "Courier"
        default: return fontName
        }
    }

    // MARK: libmpv property mapping

    /// `sub-scale` — relative subtitle text size.
    var subScale: Double { min(max(Double(textSize) / 100.0, 0.05), 3.0) }
    /// Shared vertical margin for mpv and host-rendered captions. Negative
    /// adjustments reduce the existing 22-point base margin down to zero.
    var subMarginY: Int {
        22 + min(max(bottomOffset, SubtitleStyleDefaults.bottomOffsetRange.lowerBound),
                 SubtitleStyleDefaults.bottomOffsetRange.upperBound)
    }
    /// `sub-margin-x` — left+right screen inset in scaled pixels.
    var subMarginX: Int { min(max(horizontalMargin, 0), 200) }
    /// `sub-spacing` — extra letter spacing; negative squeezes, positive opens.
    var subSpacing: Int { min(max(letterSpacing, -8), 40) }
    /// `sub-outline-size` — 0 collapses the border entirely.
    var subOutlineSize: Double {
        guard outlineEnabled else { return 0.0 }
        return Double(min(max(outlineWidth, 1), 8)) * 1.5
    }
    /// `sub-color` — `#AARRGGBB`, alpha carries Text Opacity.
    var subColor: String { Self.mpvColor(hex: textColorHex, opacity: textOpacity) }
    /// `sub-outline-color` — always fully opaque.
    var subOutlineColor: String { Self.mpvColor(hex: outlineColorHex, opacity: 100) }
    /// `sub-back-color` — used by libmpv's background-box border style.
    var subBackgroundColor: String { Self.mpvColor(hex: backgroundColorHex, opacity: backgroundOpacity) }

    /// mpv expects colors as `#AARRGGBB`. Opacity is a 0–100 percentage.
    static func mpvColor(hex: String, opacity: Int) -> String {
        let raw = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let rgb = raw.count >= 6 ? String(raw.prefix(6)) : "FFFFFF"
        let alpha = Int((Double(min(max(opacity, 0), 100)) / 100.0 * 255.0).rounded())
        return String(format: "#%02X%@", alpha, rgb.uppercased())
    }
}

// MARK: - Subtitle Style Presets (Apple TV Built-in & Custom)

struct SubtitleStylePreset: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String
    var name: String
    var isBuiltIn: Bool
    var style: SubtitleStyle

    init(id: String, name: String, isBuiltIn: Bool = false, style: SubtitleStyle) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.style = style
    }
}

extension SubtitleStylePreset {
    static let transparentBackground = SubtitleStylePreset(
        id: "appletv.transparentBackground",
        name: L10n.string("subtitle_style_transparent_bg", fallback: "Transparent Background"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 100,
            bold: false,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#FFFFFF",
            textOpacity: 100,
            outlineEnabled: false,
            outlineColorHex: "#000000",
            outlineWidth: 2,
            backgroundEnabled: true,
            backgroundColorHex: "#000000",
            backgroundOpacity: 55
        )
    )

    static let largeText = SubtitleStylePreset(
        id: "appletv.largeText",
        name: L10n.string("subtitle_style_large_text", fallback: "Large Text"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 135,
            bold: true,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#FFFFFF",
            textOpacity: 100,
            outlineEnabled: false,
            outlineColorHex: "#000000",
            outlineWidth: 2,
            backgroundEnabled: true,
            backgroundColorHex: "#000000",
            backgroundOpacity: 60
        )
    )

    static let classic = SubtitleStylePreset(
        id: "appletv.classic",
        name: L10n.string("subtitle_style_classic", fallback: "Classic"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 100,
            bold: false,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#FFFFFF",
            textOpacity: 100,
            outlineEnabled: true,
            outlineColorHex: "#000000",
            outlineWidth: 2,
            backgroundEnabled: false,
            backgroundColorHex: "#000000",
            backgroundOpacity: 0
        )
    )

    static let outlineText = SubtitleStylePreset(
        id: "appletv.outlineText",
        name: L10n.string("subtitle_style_outline_text", fallback: "Outline Text"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 105,
            bold: true,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#F2C94C",
            textOpacity: 100,
            outlineEnabled: true,
            outlineColorHex: "#000000",
            outlineWidth: 4,
            backgroundEnabled: false,
            backgroundColorHex: "#000000",
            backgroundOpacity: 0
        )
    )

    static let yellowOnBlack = SubtitleStylePreset(
        id: "appletv.yellowOnBlack",
        name: L10n.string("subtitle_style_yellow_on_black", fallback: "Yellow on Black"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 100,
            bold: true,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#F2C94C",
            textOpacity: 100,
            outlineEnabled: false,
            outlineColorHex: "#000000",
            outlineWidth: 2,
            backgroundEnabled: true,
            backgroundColorHex: "#000000",
            backgroundOpacity: 75
        )
    )

    static let solidBlack = SubtitleStylePreset(
        id: "appletv.solidBlack",
        name: L10n.string("subtitle_style_solid_black", fallback: "Solid Black"),
        isBuiltIn: true,
        style: SubtitleStyle(
            fontName: "System",
            textSize: 100,
            bold: false,
            verticalAlignment: "Bottom",
            bottomOffset: 20,
            horizontalMargin: 25,
            letterSpacing: 0,
            textColorHex: "#FFFFFF",
            textOpacity: 100,
            outlineEnabled: false,
            outlineColorHex: "#000000",
            outlineWidth: 2,
            backgroundEnabled: true,
            backgroundColorHex: "#000000",
            backgroundOpacity: 100
        )
    )

    static let appleTVPresets: [SubtitleStylePreset] = [
        .transparentBackground,
        .largeText,
        .classic,
        .outlineText,
        .yellowOnBlack,
        .solidBlack
    ]
}

final class SubtitleStylePresetStore: @unchecked Sendable {
    static let shared = SubtitleStylePresetStore()

    static let presetsChangedNotification = Notification.Name("SubtitleStylePresetStore.presetsChangedNotification")
    private static let defaultsSeededKey = "nuvio.subtitle_presets.defaults_seeded.v1"

    func savedPresetID(defaults: UserDefaults = ProfileSettings.current) -> String? {
        defaults.string(forKey: SubtitleStyleKey.selectedPresetID)
    }

    func savePresets(_ presets: [SubtitleStylePreset], defaults: UserDefaults = ProfileSettings.current) {
        if let encoded = try? JSONEncoder().encode(presets) {
            defaults.set(encoded, forKey: SubtitleStyleKey.customPresets)
        }
        NotificationCenter.default.post(name: Self.presetsChangedNotification, object: nil)
    }

    func allPresets(defaults: UserDefaults = ProfileSettings.current) -> [SubtitleStylePreset] {
        if !defaults.bool(forKey: Self.defaultsSeededKey) {
            var seeded = SubtitleStylePreset.appleTVPresets
            if let data = defaults.data(forKey: SubtitleStyleKey.customPresets),
               let existing = try? JSONDecoder().decode([SubtitleStylePreset].self, from: data) {
                for item in existing where !seeded.contains(where: { $0.id == item.id }) {
                    seeded.append(item)
                }
            }
            savePresets(seeded, defaults: defaults)
            defaults.set(true, forKey: Self.defaultsSeededKey)
            return seeded
        }

        guard let data = defaults.data(forKey: SubtitleStyleKey.customPresets),
              let presets = try? JSONDecoder().decode([SubtitleStylePreset].self, from: data) else {
            return SubtitleStylePreset.appleTVPresets
        }
        return presets
    }

    func customPresets(defaults: UserDefaults = ProfileSettings.current) -> [SubtitleStylePreset] {
        allPresets(defaults: defaults)
    }

    func activePreset(for style: SubtitleStyle, defaults: UserDefaults = ProfileSettings.current) -> SubtitleStylePreset? {
        let presets = allPresets(defaults: defaults)
        if let exact = presets.first(where: { $0.style.matches(style) }) {
            return exact
        }
        if let savedID = savedPresetID(defaults: defaults),
           let saved = presets.first(where: { $0.id == savedID }) {
            return saved
        }
        return nil
    }

    func activePresetTitle(for style: SubtitleStyle, defaults: UserDefaults = ProfileSettings.current) -> String {
        let presets = allPresets(defaults: defaults)
        if let exact = presets.first(where: { $0.style.matches(style) }) {
            return exact.name
        }
        if let savedID = savedPresetID(defaults: defaults),
           let saved = presets.first(where: { $0.id == savedID }) {
            return saved.name
        }
        return L10n.string("subtitle_style_custom", fallback: "Custom")
    }

    func applyPreset(_ preset: SubtitleStylePreset, defaults: UserDefaults = ProfileSettings.current) {
        defaults.set(preset.id, forKey: SubtitleStyleKey.selectedPresetID)
        preset.style.applyToDefaults(defaults)
    }

    func suggestedCustomPresetName(defaults: UserDefaults = ProfileSettings.current) -> String {
        let existing = allPresets(defaults: defaults)
        let nextIndex = existing.count + 1
        return "\(L10n.string("subtitle_style_custom", fallback: "Custom Style")) \(nextIndex)"
    }

    @discardableResult
    func saveCurrentAsPreset(name: String? = nil, defaults: UserDefaults = ProfileSettings.current) -> SubtitleStylePreset {
        var existing = allPresets(defaults: defaults)
        let resolvedName: String
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            resolvedName = name
        } else {
            resolvedName = suggestedCustomPresetName(defaults: defaults)
        }
        let newPreset = SubtitleStylePreset(
            id: "custom-\(UUID().uuidString)",
            name: resolvedName,
            isBuiltIn: false,
            style: SubtitleStyle.current
        )
        existing.append(newPreset)
        savePresets(existing, defaults: defaults)
        defaults.set(newPreset.id, forKey: SubtitleStyleKey.selectedPresetID)
        return newPreset
    }

    func updateCustomPresetStyle(
        id: String,
        style: SubtitleStyle,
        newName: String? = nil,
        defaults: UserDefaults = ProfileSettings.current
    ) {
        var existing = allPresets(defaults: defaults)
        guard let index = existing.firstIndex(where: { $0.id == id }) else { return }
        existing[index].style = style
        if let newName = newName?.trimmingCharacters(in: .whitespacesAndNewlines), !newName.isEmpty {
            existing[index].name = newName
        }
        savePresets(existing, defaults: defaults)
        defaults.set(id, forKey: SubtitleStyleKey.selectedPresetID)
        style.applyToDefaults(defaults)
    }

    func renameCustomPreset(id: String, newName: String, defaults: UserDefaults = ProfileSettings.current) {
        var existing = allPresets(defaults: defaults)
        guard let index = existing.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        existing[index].name = trimmed
        savePresets(existing, defaults: defaults)
    }

    func deleteCustomPreset(id: String, defaults: UserDefaults = ProfileSettings.current) {
        var existing = allPresets(defaults: defaults)
        existing.removeAll { $0.id == id }
        savePresets(existing, defaults: defaults)
        if savedPresetID(defaults: defaults) == id {
            if let first = existing.first {
                applyPreset(first, defaults: defaults)
            } else {
                defaults.removeObject(forKey: SubtitleStyleKey.selectedPresetID)
            }
        }
    }

    func movePreset(at index: Int, up: Bool, defaults: UserDefaults = ProfileSettings.current) {
        var existing = allPresets(defaults: defaults)
        let targetIndex = up ? index - 1 : index + 1
        guard existing.indices.contains(index), existing.indices.contains(targetIndex) else { return }
        existing.swapAt(index, targetIndex)
        savePresets(existing, defaults: defaults)
    }

    func resetToDefaults(defaults: UserDefaults = ProfileSettings.current) {
        defaults.removeObject(forKey: Self.defaultsSeededKey)
        defaults.removeObject(forKey: SubtitleStyleKey.customPresets)
        let seeded = allPresets(defaults: defaults)
        if let first = seeded.first {
            applyPreset(first, defaults: defaults)
        }
    }
}

enum SubtitleLanguagePreferences {
    static let disabledValues = ["System", "None"]
    static let supportedLanguages = [
        "English", "Albanian", "Arabic", "Bengali", "Bosnian", "Bulgarian",
        "Chinese", "Croatian", "Czech", "Danish", "Dutch", "Finnish", "French",
        "German", "Greek", "Hebrew", "Hindi", "Hungarian", "Indonesian",
        "Italian", "Japanese", "Korean", "Lithuanian", "Norwegian", "Polish",
        "Portuguese", "Romanian", "Russian", "Serbian", "Slovak", "Slovenian",
        "Spanish", "Swedish", "Tamil", "Thai", "Turkish", "Ukrainian",
        "Vietnamese"
    ]
    static let settingsOptions = ["System"] + supportedLanguages
    static let audioSettingsOptions = ["System", "Original"] + supportedLanguages
    static let secondaryAudioDefaultOption = "Preferred Audio"
    static let secondaryAudioSettingsOptions = [secondaryAudioDefaultOption] + supportedLanguages

    private static let languageCodes: [String: [String]] = [
        "Albanian": ["alb", "sqi", "sq"],
        "Arabic": ["ara", "ar"],
        "Bengali": ["ben", "bn"],
        "Bosnian": ["bos", "bs"],
        "Bulgarian": ["bul", "bg"],
        "Chinese": ["chi", "zho", "zh", "cn"],
        "Croatian": ["hrv", "hr"],
        "Czech": ["cze", "ces", "cs"],
        "Danish": ["dan", "da"],
        "Dutch": ["dut", "nld", "nl"],
        "English": ["eng", "en"],
        "Finnish": ["fin", "fi"],
        "French": ["fre", "fra", "fr"],
        "German": ["ger", "deu", "de"],
        "Greek": ["gre", "ell", "el"],
        "Hebrew": ["heb", "he"],
        "Hindi": ["hin", "hi"],
        "Hungarian": ["hun", "hu"],
        "Indonesian": ["ind", "id"],
        "Italian": ["ita", "it"],
        "Japanese": ["jpn", "ja"],
        "Korean": ["kor", "ko"],
        "Lithuanian": ["lit", "lt"],
        "Norwegian": ["nor", "nb", "no"],
        "Polish": ["pol", "pl"],
        "Portuguese": ["por", "pt", "pob", "pb"],
        "Romanian": ["rum", "ron", "ro"],
        "Russian": ["rus", "ru"],
        "Serbian": ["srp", "sr"],
        "Slovak": ["slo", "slk", "sk"],
        "Slovenian": ["slv", "sl"],
        "Spanish": ["spa", "es"],
        "Swedish": ["swe", "sv"],
        "Tamil": ["tam", "ta"],
        "Thai": ["tha", "th"],
        "Turkish": ["tur", "tr"],
        "Ukrainian": ["ukr", "uk"],
        "Vietnamese": ["vie", "vi"]
    ]

    private static let languageAliases: [String: [String]] = [
        "Bengali": ["bangla"],
        "Chinese": ["chinese", "mandarin", "cantonese"],
        "Dutch": ["dutch", "nederlands"],
        "Greek": ["greek", "ellinika"],
        "Norwegian": ["norwegian", "norsk", "bokmal", "bokmaal"],
        "Portuguese": ["portuguese", "portugues", "português", "brazilian", "brasil"],
        "Russian": ["russian", "russkiy", "русский"],
        "Spanish": ["spanish", "espanol", "español", "castellano"],
        "Turkish": ["turkish", "turkce", "türkçe"]
    ]

    static func ordered(_ languages: [String]) -> [String] {
        var seen: Set<String> = []
        return languages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { language in
                !language.isEmpty &&
                !isDisabled(language) &&
                seen.insert(normalized(language)).inserted
            }
    }

    static func ordered(primary: String, secondary: String, tertiary: String) -> [String] {
        // System is an explicit no-filter mode. It must override stale legacy
        // secondary/tertiary slots so every language remains visible.
        guard primary.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("System") != .orderedSame else {
            return []
        }
        return ordered([primary, secondary, tertiary])
    }

    /// Reads the unlimited ordered selection. A present JSON `[]` is an
    /// intentional System choice; an absent/invalid value falls back to the
    /// legacy three slots so existing profiles migrate without losing choices.
    static func ordered(
        encoded: String,
        primary: String,
        secondary: String,
        tertiary: String
    ) -> [String] {
        if let decoded = decodedLanguages(encoded) {
            return decoded
        }
        return ordered(primary: primary, secondary: secondary, tertiary: tertiary)
    }

    static func orderedFromDefaults(defaults: UserDefaults = ProfileSettings.current) -> [String] {
        let encoded = defaults.string(forKey: SettingsKey.subtitleLanguages) ?? ""
        if let decoded = decodedLanguages(encoded) {
            return decoded
        }
        return ordered(
            primary: defaults.string(forKey: SettingsKey.subtitleLanguage) ?? "System",
            secondary: defaults.string(forKey: SettingsKey.subtitleLanguageSecondary) ?? "None",
            tertiary: defaults.string(forKey: SettingsKey.subtitleLanguageTertiary) ?? "None"
        )
    }

    static func encode(_ languages: [String]) -> String {
        let normalizedLanguages = ordered(languages)
        guard let data = try? JSONEncoder().encode(normalizedLanguages),
              let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }

    private static func decodedLanguages(_ encoded: String) -> [String]? {
        guard !encoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = encoded.data(using: .utf8),
              let languages = try? JSONDecoder().decode([String].self, from: data) else {
            return nil
        }
        return ordered(languages)
    }

    static func smartMatchingEnabled(defaults: UserDefaults = ProfileSettings.current) -> Bool {
        (defaults.object(forKey: SettingsKey.smartSubtitleMatching) as? Bool) ?? true
    }

    static func matches(_ languageText: String?, target: String) -> Bool {
        guard let languageText else { return false }
        let text = normalized(languageText)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = Set(trimmed.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let codes = exactCodes(for: target)
        if codes.contains(trimmed) { return true }
        if let primaryCode = trimmed.components(separatedBy: CharacterSet(charactersIn: "-_")).first,
           codes.contains(primaryCode) { return true }
        if !tokens.isDisjoint(with: codes) { return true }
        return aliases(for: target).contains { alias in
            text.contains(normalized(alias))
        }
    }

    static func exactCodes(for language: String) -> [String] {
        languageCodes[language] ?? [normalized(language)]
    }

    static func aliases(for language: String) -> [String] {
        [normalized(language)] + (languageAliases[language] ?? [])
    }

    static func humanLanguageName(from codeOrName: String) -> String {
        let trimmed = codeOrName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let match = supportedLanguages.first(where: { matches(trimmed, target: $0) }) {
            return match
        }

        let lower = trimmed.lowercased()
        if let locName = Locale.current.localizedString(forLanguageCode: lower) ??
                         Locale.current.localizedString(forIdentifier: lower) {
            return locName.prefix(1).uppercased() + locName.dropFirst()
        }

        if let enName = Locale(identifier: "en").localizedString(forLanguageCode: lower) ??
                        Locale(identifier: "en").localizedString(forIdentifier: lower) {
            return enName.prefix(1).uppercased() + enName.dropFirst()
        }

        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    static func mpvLanguageList(for languages: [String]) -> String? {
        var seen: Set<String> = []
        let codes = languages.flatMap { exactCodes(for: $0) }
            .filter { seen.insert($0).inserted }
        return codes.isEmpty ? nil : codes.joined(separator: ",")
    }

    /// Expands display language names into ISO 639 codes alongside the original tag
    /// so engines with smaller English-name synonym tables still match at first frame.
    static func aetherLanguageTags(for languages: [String]) -> [String] {
        var seen: Set<String> = []
        var tags: [String] = []
        for language in languages {
            let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isDisabled(trimmed) else { continue }
            for candidate in [trimmed] + exactCodes(for: trimmed) {
                if seen.insert(candidate.lowercased()).inserted {
                    tags.append(candidate)
                }
            }
        }
        return tags
    }

    static func preferredAudioLanguage(
        meta: NuvioMeta? = nil,
        defaults: UserDefaults = ProfileSettings.current
    ) -> String? {
        let preferred: String
        if let showId = meta.flatMap({ ShowAudioLanguageStore.canonicalKey(meta: $0) }),
           let showOverride = ShowAudioLanguageStore.getLanguage(for: showId, defaults: defaults) {
            preferred = showOverride
        } else {
            preferred = defaults.string(forKey: SettingsKey.audioLanguage) ?? "System"
        }
        if preferred.caseInsensitiveCompare("Original") == .orderedSame {
            if let metaLanguage = meta?.language?.trimmingCharacters(in: .whitespacesAndNewlines), !metaLanguage.isEmpty {
                return supportedLanguages.first { matches(metaLanguage, target: $0) } ?? metaLanguage
            }
            if meta?.isAnime == true {
                return "Japanese"
            }
            return nil
        }
        if !disabledValues.contains(preferred) { return preferred }

        // App language is stored as a BCP-47 tag (or empty / "System" for device).
        let appLanguage = AppLanguage.fromStored(defaults.string(forKey: SettingsKey.language))
        if let name = appLanguage.audioLanguageName, supportedLanguages.contains(name) {
            return name
        }

        return Locale.preferredLanguages.lazy.compactMap { identifier in
            let normalizedIdentifier = normalized(identifier)
            let pieces = normalizedIdentifier.components(separatedBy: CharacterSet(charactersIn: "-_"))
            let code = pieces.first ?? normalizedIdentifier
            return supportedLanguages.first { exactCodes(for: $0).contains(code) }
        }.first
    }

    static func preferredSecondaryAudioLanguage(
        meta: NuvioMeta? = nil,
        defaults: UserDefaults = ProfileSettings.current
    ) -> String? {
        let configured = defaults.string(forKey: SettingsKey.secondaryAudioLanguage)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? secondaryAudioDefaultOption
        if let explicit = supportedLanguages.first(where: { $0.caseInsensitiveCompare(configured) == .orderedSame }) {
            return explicit
        }
        return preferredAudioLanguage(meta: meta, defaults: defaults)
    }

    static func prioritizeSecondaryAudioLanguageEnabled(
        defaults: UserDefaults = ProfileSettings.current
    ) -> Bool {
        (defaults.object(forKey: SettingsKey.prioritizeSecondaryAudioLanguage) as? Bool) ?? true
    }

    private static func isDisabled(_ value: String) -> Bool {
        disabledValues.contains { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }
}

enum AISubtitleProvider: String, CaseIterable, Identifiable {
    case gemini = "Gemini"
    case openRouter = "OpenRouter"

    var id: String { rawValue }

    var setupSubtitle: String {
        switch self {
        case .gemini:
            return L10n.string(
                "settings_ai_subtitles_gemini_setup_subtitle",
                fallback: "Create a free key in Google AI Studio; it stays on this Apple TV"
            )
        case .openRouter:
            return L10n.string(
                "settings_ai_subtitles_openrouter_setup_subtitle",
                fallback: "Use an OpenRouter API key; it stays on this Apple TV"
            )
        }
    }

    var apiKeyTitle: String {
        L10n.format("settings_ai_subtitles_provider_api_key_title", fallback: "%@ API Key", rawValue)
    }

    var apiKeySubtitle: String {
        switch self {
        case .gemini:
            return L10n.string(
                "settings_ai_subtitles_gemini_api_key_subtitle",
                fallback: "Paste a Google AI Studio API key"
            )
        case .openRouter:
            return L10n.string(
                "settings_ai_subtitles_openrouter_api_key_subtitle",
                fallback: "Paste an OpenRouter API key"
            )
        }
    }

    var privacyDescription: String {
        switch self {
        case .gemini:
            return L10n.string(
                "settings_ai_subtitles_gemini_privacy_description",
                fallback: "Gemini translates subtitle cues as they appear. Your key and subtitle text are sent directly to Google only while this feature is on."
            )
        case .openRouter:
            return L10n.string(
                "settings_ai_subtitles_openrouter_privacy_description",
                fallback: "OpenRouter translates subtitle cues as they appear. Your key and subtitle text are sent to OpenRouter and its selected model provider only while this feature is on."
            )
        }
    }
}

/// Device-local AI subtitle credentials. The non-secret enable/model
/// preferences remain per-profile in UserDefaults, while keys stay in Keychain.
enum AISubtitleKeyStore {
    private static let service = "com.nuvio.tv.ai-subtitles"
    private static let lock = NSLock()
    private static var cachedValues: [String: String] = [:]
    private static var missingAccounts: Set<String> = []

    static func apiKey(
        for provider: AISubtitleProvider,
        defaults: UserDefaults = ProfileSettings.current
    ) -> String {
        let scope = ProfileSettings.activeProfileScope
        if provider == .gemini {
            return migrateLegacyKey(from: defaults, profileScope: scope)
        }
        return read(for: provider, profileScope: scope) ?? ""
    }

    /// Moves a legacy UserDefaults key into the named Keychain namespace. This
    /// is internal so profile activation can migrate the pre-profile store
    /// before its value is intentionally excluded from settings copies.
    @discardableResult
    static func migrateLegacyKey(from defaults: UserDefaults, profileScope: String) -> String {
        if let secureKey = read(for: .gemini, profileScope: profileScope) {
            if defaults.object(forKey: SettingsKey.aiSubtitlesGeminiAPIKey) != nil {
                defaults.removeObject(forKey: SettingsKey.aiSubtitlesGeminiAPIKey)
            }
            return secureKey
        }
        let legacyKey = (defaults.string(forKey: SettingsKey.aiSubtitlesGeminiAPIKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !legacyKey.isEmpty else { return "" }
        guard save(legacyKey, for: .gemini, profileScope: profileScope) else { return "" }
        defaults.removeObject(forKey: SettingsKey.aiSubtitlesGeminiAPIKey)
        return legacyKey
    }

    @discardableResult
    static func save(
        _ key: String,
        for provider: AISubtitleProvider,
        profileScope: String = ProfileSettings.activeProfileScope
    ) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return remove(for: provider, profileScope: profileScope)
        }

        let account = accountKey(for: provider, profileScope: profileScope)
        let data = Data(trimmed.utf8)
        var addQuery = keychainQuery(for: provider, profileScope: profileScope)
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        addQuery[kSecValueData as String] = data
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        let succeeded: Bool
        if status == errSecDuplicateItem {
            succeeded = SecItemUpdate(
                keychainQuery(for: provider, profileScope: profileScope) as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            ) == errSecSuccess
        } else {
            succeeded = status == errSecSuccess
        }
        if succeeded {
            lock.withLock {
                cachedValues[account] = trimmed
                missingAccounts.remove(account)
            }
        }
        return succeeded
    }

    @discardableResult
    static func remove(
        for provider: AISubtitleProvider,
        profileScope: String = ProfileSettings.activeProfileScope
    ) -> Bool {
        let account = accountKey(for: provider, profileScope: profileScope)
        let status = SecItemDelete(keychainQuery(for: provider, profileScope: profileScope) as CFDictionary)
        let succeeded = status == errSecSuccess || status == errSecItemNotFound
        if succeeded {
            lock.withLock {
                cachedValues.removeValue(forKey: account)
                missingAccounts.insert(account)
            }
        }
        return succeeded
    }

    @discardableResult
    static func remove(profileScope: String = ProfileSettings.activeProfileScope) -> Bool {
        AISubtitleProvider.allCases.reduce(true) { result, provider in
            remove(for: provider, profileScope: profileScope) && result
        }
    }

    private static func accountKey(for provider: AISubtitleProvider, profileScope: String) -> String {
        "\(provider.rawValue.lowercased()).\(profileScope)"
    }

    private static func read(for provider: AISubtitleProvider, profileScope: String) -> String? {
        let account = accountKey(for: provider, profileScope: profileScope)
        if let cached = lock.withLock({ () -> String?? in
            if let value = cachedValues[account] { return .some(value) }
            if missingAccounts.contains(account) { return .some(nil) }
            return nil
        }) {
            return cached
        }
        var query = keychainQuery(for: provider, profileScope: profileScope)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            lock.withLock {
                cachedValues.removeValue(forKey: account)
                missingAccounts.insert(account)
            }
            return nil
        }
        guard status == errSecSuccess,
              let data = item as? Data,
              let trimmed = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        lock.withLock {
            cachedValues[account] = trimmed
            missingAccounts.remove(account)
        }
        return trimmed
    }

    private static func keychainQuery(
        for provider: AISubtitleProvider,
        profileScope: String
    ) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey(for: provider, profileScope: profileScope)
        ]
    }
}

/// Runtime configuration shared by the settings screen and the player cue
/// translator. The key remains device-local; it is never included in profile
/// sync payloads.
struct AISubtitleTranslationSettings: Equatable {
    static let defaultModel = "gemini-3.6-flash"
    /// Gemini and Gemma models that support the Gemini API's
    /// `generateContent` endpoint used for subtitle translation.
    static let availableModels = [
        "gemini-3.6-flash",
        "gemini-3.5-flash-lite",
        "gemini-3.1-flash-lite",
        "gemma-4-26b-a4b-it",
        "gemma-4-31b-it"
    ]
    /// Qwen 3.7 Flash: fast, cheap and run without reasoning, which keeps live
    /// translation quick. qwen/qwen3.7-flash is being retired.
    static let defaultOpenRouterModel = "qwen/qwen3.7-flash"

    let isEnabled: Bool
    let provider: AISubtitleProvider
    let apiKey: String
    let model: String
    let targetLanguage: String
    let autoSelect: Bool
    let stripHearingImpaired: Bool

    static func current(defaults: UserDefaults = ProfileSettings.current) -> Self {
        let preferredLanguage = SubtitleLanguagePreferences.orderedFromDefaults(defaults: defaults).first
            ?? SubtitleLanguagePreferences.preferredAudioLanguage(defaults: defaults)
            ?? "English"
        let configuredTarget = defaults.string(forKey: SettingsKey.aiSubtitlesTargetLanguage) ?? "Preferred Subtitle"
        let provider = AISubtitleProvider(
            rawValue: defaults.string(forKey: SettingsKey.aiSubtitlesProvider) ?? ""
        ) ?? .gemini
        let model: String
        switch provider {
        case .gemini:
            model = normalizedModel(defaults.string(forKey: SettingsKey.aiSubtitlesGeminiModel))
        case .openRouter:
            model = normalizedOpenRouterModel(defaults.string(forKey: SettingsKey.aiSubtitlesOpenRouterModel))
        }
        return Self(
            isEnabled: defaults.bool(forKey: SettingsKey.aiSubtitlesEnabled),
            provider: provider,
            apiKey: AISubtitleKeyStore.apiKey(for: provider, defaults: defaults),
            model: model,
            targetLanguage: configuredTarget == "Preferred Subtitle" ? preferredLanguage : configuredTarget,
            autoSelect: defaults.object(forKey: SettingsKey.aiSubtitlesAutoSelect) as? Bool ?? true,
            stripHearingImpaired: defaults.object(forKey: SettingsKey.aiSubtitlesStripHearingImpaired) as? Bool ?? true
        )
    }

    static func normalizedModel(_ storedModel: String?) -> String {
        let model = (storedModel ?? defaultModel).trimmingCharacters(in: .whitespacesAndNewlines)
        return availableModels.contains(model) ? model : defaultModel
    }

    /// OpenRouter models offered for live translation: (model id, name shown).
    /// Qwen and Claude Haiku run without reasoning, so cues come back quickly;
    /// Gemini 3.6 Flash uses minimal reasoning.
    static let availableOpenRouterModels: [(id: String, name: String)] = [
        ("qwen/qwen3.7-flash", "Qwen 3.7 Flash"),
        ("anthropic/claude-haiku-4.5", "Claude Haiku 4.5"),
        ("google/gemini-3.6-flash", "Gemini 3.6 Flash"),
    ]

    /// The stored model when it is on the list; otherwise, including a model
    /// typed in an older version, the default.
    static func normalizedOpenRouterModel(_ storedModel: String?) -> String {
        let model = (storedModel ?? defaultOpenRouterModel).trimmingCharacters(in: .whitespacesAndNewlines)
        return availableOpenRouterModels.contains { $0.id == model } ? model : defaultOpenRouterModel
    }

    var cacheModelIdentifier: String { "\(provider.rawValue):\(model)" }
}
