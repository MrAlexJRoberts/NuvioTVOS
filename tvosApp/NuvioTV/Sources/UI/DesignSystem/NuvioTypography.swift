//
//  NuvioTypography.swift
//  NuvioTV
//
//  Semantic text styles for a television: Apple's tvOS text styles as the
//  baseline, scaled through SwiftUI's Dynamic Type environment.
//
//  How the size is decided (one rule, no multiplied factors):
//  - Text Size "Automatic" (the default) follows the Apple TV's own Text Size
//    (Settings > Accessibility > Display > Text Size, tvOS 27 and later). Before
//    tvOS 27 there is no system setting, so Automatic is Standard.
//  - Any other Text Size replaces the system choice for Nuvio, on every tvOS
//    version, by setting the Dynamic Type size of the whole app.
//  Either way the result is one `DynamicTypeSize` in the environment, which
//  every `nuvioFont` reads. Changing it redraws text in place: navigation,
//  focus, scroll position and playback are kept.
//

import SwiftUI
import UIKit

/// Apple's tvOS text styles (Human Interface Guidelines > Typography >
/// Specifications > tvOS), at the default text size.
enum NuvioTextStyle: CaseIterable, Sendable {
    case title1
    case title2
    case title3
    case headline
    case callout
    case body
    case caption1
    case caption2

    var size: CGFloat {
        switch self {
        case .title1: return 76
        case .title2: return 57
        case .title3: return 48
        case .headline: return 38
        case .callout: return 31
        case .body: return 29
        case .caption1: return 25
        case .caption2: return 23
        }
    }

    /// tvOS draws its text styles in Medium.
    var weight: Font.Weight { .medium }

    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .title1: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .callout: return .callout
        case .body: return .body
        case .caption1: return .caption1
        case .caption2: return .caption2
        }
    }
}

/// Which typeface a `nuvioFont` uses.
enum NuvioFontFamily: Sendable {
    /// The font chosen in Settings > Appearance (Inter by default).
    case app
    /// San Francisco, for SF Symbols and fixed-format figures.
    case system
}

/// Settings > Appearance > Text Size.
enum TextSizePreference: String, CaseIterable, Sendable {
    case automatic
    case standard
    case large
    case extraLarge
    case accessibility

    static let defaultValue = TextSizePreference.automatic

    /// The Dynamic Type size this choice sets for the app; nil follows the system.
    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .automatic: return nil
        case .standard: return .large
        case .large: return .xLarge
        case .extraLarge: return .xxxLarge
        case .accessibility: return .accessibility1
        }
    }

    var label: String {
        switch self {
        case .automatic: return L10n.string("appearance_text_size_automatic", fallback: "Automatic")
        case .standard: return L10n.string("layout_preset_standard", fallback: "Standard")
        case .large: return L10n.string("tvos_settings_option_large", fallback: "Large")
        case .extraLarge: return L10n.string("appearance_text_size_extra_large", fallback: "Extra Large")
        case .accessibility: return L10n.string("appearance_text_size_accessibility", fallback: "Accessibility")
        }
    }

    /// Reads a stored value, including the percentages an unreleased test build stored.
    init(stored: Any?) {
        if let text = stored as? String {
            if let value = TextSizePreference(rawValue: text) {
                self = value
                return
            }
            if let percent = Int(text) {
                self = TextSizePreference(percent: percent)
                return
            }
        }
        if let number = stored as? NSNumber {
            self = TextSizePreference(percent: number.intValue)
            return
        }
        self = .defaultValue
    }

    private init(percent: Int) {
        switch percent {
        case ..<108: self = .standard
        case ..<123: self = .large
        case ..<160: self = .extraLarge
        default: self = .accessibility
        }
    }
}

enum NuvioTypography {
    /// The smallest essential text Apple recommends on tvOS, at the default size.
    static let minimumEssentialSize: CGFloat = 23

    /// The largest Dynamic Type size Nuvio's layouts are built for. Larger system
    /// sizes are held here rather than letting text overlap or clip.
    static let largestSupportedSize: DynamicTypeSize = .accessibility2

    /// `size` at `dynamicTypeSize`, scaled as text of `style` scales.
    ///
    /// Uses the system's own scaling (`UIFontMetrics`) when the running tvOS
    /// provides it, and otherwise Apple's documented Dynamic Type proportions
    /// for body text, so an app Text Size works on tvOS versions before 27 too.
    static func scaledSize(
        _ size: CGFloat,
        relativeTo style: NuvioTextStyle,
        dynamicTypeSize: DynamicTypeSize
    ) -> CGFloat {
        let category = contentSizeCategory(for: dynamicTypeSize)
        guard category != .large else { return size }
        // Rows of cards ask for the same few sizes on every redraw: remember them.
        let key = ScaledSizeKey(size: size, style: style, category: category.rawValue)
        if let cached = scaledSizeCache.value(for: key) { return cached }
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let systemScaled = UIFontMetrics(forTextStyle: style.uiTextStyle)
            .scaledValue(for: size, compatibleWith: traits)
        let result: CGFloat
        if systemScaled.isFinite, systemScaled > 0, abs(systemScaled - size) > 0.01 {
            result = systemScaled.rounded()
        } else {
            result = (size * fallbackFactor(for: dynamicTypeSize)).rounded()
        }
        scaledSizeCache.store(result, for: key)
        return result
    }

    fileprivate struct ScaledSizeKey: Hashable {
        let size: CGFloat
        let style: NuvioTextStyle
        let category: String
    }

    /// Bounded by the sizes and styles in the code times twelve Dynamic Type sizes.
    fileprivate final class ScaledSizeCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [ScaledSizeKey: CGFloat] = [:]

        func value(for key: ScaledSizeKey) -> CGFloat? {
            lock.withLock { values[key] }
        }

        func store(_ value: CGFloat, for key: ScaledSizeKey) {
            lock.withLock { values[key] = value }
        }
    }

    private static let scaledSizeCache = ScaledSizeCache()

    /// Body-text proportions of Apple's Dynamic Type sizes (17pt at Large on iOS:
    /// 14, 15, 16, 17, 19, 21, 23, then 28, 33, 40, 47, 53 for the accessibility sizes).
    static func fallbackFactor(for size: DynamicTypeSize) -> CGFloat {
        let body: CGFloat
        switch size {
        case .xSmall: body = 14
        case .small: body = 15
        case .medium: body = 16
        case .large: body = 17
        case .xLarge: body = 19
        case .xxLarge: body = 21
        case .xxxLarge: body = 23
        case .accessibility1: body = 28
        case .accessibility2: body = 33
        case .accessibility3: body = 40
        case .accessibility4: body = 47
        case .accessibility5: body = 53
        @unknown default: body = 17
        }
        return body / 17
    }

    static func contentSizeCategory(for size: DynamicTypeSize) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }

    static func font(
        size: CGFloat,
        weight: Font.Weight,
        family: NuvioFontFamily,
        design: Font.Design,
        boldText: Bool
    ) -> Font {
        switch family {
        case .app:
            return AppFontManager.shared.font(size: size, weight: weight, design: design, boldText: boldText)
        case .system:
            // System fonts follow Bold Text on their own.
            return .system(size: size, weight: weight, design: design)
        }
    }
}

/// Applies a text style, or a size that scales like one, at the current Dynamic Type size.
struct NuvioFontModifier: ViewModifier {
    let size: CGFloat
    let relativeTo: NuvioTextStyle
    let weight: Font.Weight
    let family: NuvioFontFamily
    let design: Font.Design

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        let scaled = NuvioTypography.scaledSize(size, relativeTo: relativeTo, dynamicTypeSize: dynamicTypeSize)
        return content.font(
            NuvioTypography.font(
                size: scaled,
                weight: weight,
                family: family,
                design: design,
                boldText: legibilityWeight == .bold
            )
        )
    }
}

/// Sets the app's Dynamic Type size from Text Size. Applied once, at the root.
struct NuvioTextSizeModifier: ViewModifier {
    let preference: TextSizePreference

    @ViewBuilder
    func body(content: Content) -> some View {
        if let size = preference.dynamicTypeSize {
            content.dynamicTypeSize(size)
        } else {
            content.dynamicTypeSize(...NuvioTypography.largestSupportedSize)
        }
    }
}

extension View {
    /// Text in one of Apple's tvOS text styles, in the app font, at the current text size.
    func nuvioFont(
        _ style: NuvioTextStyle,
        weight: Font.Weight? = nil,
        family: NuvioFontFamily = .app,
        design: Font.Design = .default
    ) -> some View {
        modifier(NuvioFontModifier(
            size: style.size,
            relativeTo: style,
            weight: weight ?? style.weight,
            family: family,
            design: design
        ))
    }

    /// A size of its own (an icon, a badge) that grows and shrinks with `style`.
    func nuvioFont(
        size: CGFloat,
        relativeTo style: NuvioTextStyle,
        weight: Font.Weight = .regular,
        family: NuvioFontFamily = .app,
        design: Font.Design = .default
    ) -> some View {
        modifier(NuvioFontModifier(
            size: size,
            relativeTo: style,
            weight: weight,
            family: family,
            design: design
        ))
    }
}
