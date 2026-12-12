import XCTest
import SwiftUI
import UIKit
@testable import NuvioTV

/// Text Size, the per-language string tables and the bounded metadata cache.
final class NuvioTypographyTests: XCTestCase {
    // MARK: Text Size preference

    func testStoredValuesReadAsAPreset() {
        XCTAssertEqual(TextSizePreference(stored: nil), .automatic)
        XCTAssertEqual(TextSizePreference(stored: "automatic"), .automatic)
        XCTAssertEqual(TextSizePreference(stored: "extraLarge"), .extraLarge)
        XCTAssertEqual(TextSizePreference(stored: "not-a-size"), .automatic)
        // Percentages stored by an unreleased test build.
        XCTAssertEqual(TextSizePreference(stored: NSNumber(value: 100)), .standard)
        XCTAssertEqual(TextSizePreference(stored: "115"), .large)
        XCTAssertEqual(TextSizePreference(stored: 130), .extraLarge)
        XCTAssertEqual(TextSizePreference(stored: 175), .accessibility)
    }

    func testEveryPresetRoundTripsThroughItsStoredValue() {
        for preset in TextSizePreference.allCases {
            XCTAssertEqual(TextSizePreference(stored: preset.rawValue), preset)
            XCTAssertFalse(preset.label.isEmpty)
        }
    }

    /// Automatic follows the system; each preset is one larger size, never past
    /// what the layouts are built for.
    func testPresetsGrowInOrderWithinTheSupportedRange() {
        XCTAssertNil(TextSizePreference.automatic.dynamicTypeSize)
        let sizes = [TextSizePreference.standard, .large, .extraLarge, .accessibility].compactMap(\.dynamicTypeSize)
        XCTAssertEqual(sizes.count, 4)
        XCTAssertEqual(sizes, sizes.sorted())
        XCTAssertEqual(Set(sizes).count, sizes.count)
        XCTAssertEqual(sizes.first, .large, "Standard is the system default size")
        for size in sizes {
            XCTAssertLessThanOrEqual(size, NuvioTypography.largestSupportedSize)
        }
    }

    // MARK: Scaling

    func testTvOSTextStylesMatchApple() {
        XCTAssertEqual(NuvioTextStyle.title1.size, 76)
        XCTAssertEqual(NuvioTextStyle.headline.size, 38)
        XCTAssertEqual(NuvioTextStyle.body.size, 29)
        XCTAssertEqual(NuvioTextStyle.caption2.size, NuvioTypography.minimumEssentialSize)
    }

    func testDefaultSizeChangesNothing() {
        for style in NuvioTextStyle.allCases {
            XCTAssertEqual(
                NuvioTypography.scaledSize(style.size, relativeTo: style, dynamicTypeSize: .large),
                style.size
            )
        }
    }

    /// One scale applies, once: the size comes from the Dynamic Type size alone, so
    /// a preset and the system setting can never multiply.
    func testLargerSizesNeverShrinkText() {
        let supported = DynamicTypeSize.allCases.filter { $0 >= .large && $0 <= NuvioTypography.largestSupportedSize }
        for style in NuvioTextStyle.allCases {
            var previous: CGFloat = 0
            for size in supported {
                let scaled = NuvioTypography.scaledSize(style.size, relativeTo: style, dynamicTypeSize: size)
                XCTAssertGreaterThanOrEqual(scaled, previous, "\(style) at \(size)")
                XCTAssertGreaterThanOrEqual(scaled, NuvioTypography.minimumEssentialSize)
                previous = scaled
            }
        }
    }

    func testFallbackFollowsApplesBodyProportions() {
        XCTAssertEqual(NuvioTypography.fallbackFactor(for: .large), 1, accuracy: 0.0001)
        XCTAssertEqual(NuvioTypography.fallbackFactor(for: .xxxLarge), 23.0 / 17.0, accuracy: 0.0001)
        XCTAssertEqual(NuvioTypography.fallbackFactor(for: .accessibility2), 33.0 / 17.0, accuracy: 0.0001)
        XCTAssertEqual(NuvioTypography.contentSizeCategory(for: .accessibility5), .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(NuvioTypography.contentSizeCategory(for: .large), .large)
    }

    func testBoldTextMakesInterOneStepHeavier() {
        XCTAssertEqual(AppFontManager.boldTextWeight(for: .regular), .semibold)
        XCTAssertEqual(AppFontManager.boldTextWeight(for: .semibold), .bold)
        XCTAssertEqual(AppFontManager.boldTextWeight(for: .black), .black)
    }

    /// Text Size reaches fonts set with `.nuvioFont(...)`. A `.system(size:)` font
    /// stays one size, so the count of them may fall but not grow. Converting some?
    /// Lower `limit` to the new count.
    func testFixedSizeSystemFontsDoNotIncrease() throws {
        let limit = 874
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("NuvioTV/Sources")
        let pattern = try NSRegularExpression(pattern: #"\.system\(size:"#)
        var total = 0
        var files = 0
        let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            files += 1
            let code = try String(contentsOf: url, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            total += pattern.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
        }
        XCTAssertGreaterThan(files, 100, "no sources found at \(sources.path)")
        XCTAssertLessThanOrEqual(total, limit, "use .nuvioFont(_:) for new text so Text Size applies")
    }

    // MARK: Strings

    func testCatalogListsLanguagesWithoutLoadingThemAll() {
        let tags = L10nCatalogStore.availableTags
        XCTAssertTrue(tags.contains("en"))
        XCTAssertTrue(tags.contains("fr"))
        XCTAssertFalse(L10nCatalogStore.english.isEmpty)
        XCTAssertFalse(L10nCatalogStore.table(for: "fr")?.isEmpty ?? true)
        XCTAssertNil(L10nCatalogStore.table(for: "xx-not-a-language"))
    }

    func testEnglishStringsStillResolve() {
        XCTAssertEqual(L10n.englishString("this_key_does_not_exist", fallback: "Fallback"), "Fallback")
        let english = L10nCatalogStore.english
        if let entry = english.first(where: { !$0.value.isEmpty }) {
            XCTAssertEqual(L10n.englishString(entry.key, fallback: "?"), entry.value)
        }
    }

    // MARK: Metadata cache

    func testMetadataCacheKeepsTheNewestTitlesWithinItsLimit() {
        CinemetaCatalogRepository.clearMetadataCache()
        defer { CinemetaCatalogRepository.clearMetadataCache() }
        let context = CinemetaCatalogRepository.metadataCacheContext
        let metas = (0..<5_000).map { NuvioMeta(id: "tt-cache-limit-\($0)", name: "Title \($0)", type: "movie") }

        CinemetaCatalogRepository.cacheCatalogMetadata(metas, context: context)

        let repository = CinemetaCatalogRepository()
        XCTAssertNotNil(repository.cachedMetadata(for: "tt-cache-limit-4999"), "the newest title stays")
        XCTAssertNil(repository.cachedMetadata(for: "tt-cache-limit-0"), "the oldest title is dropped")
    }

    func testMemoryWarningTrimKeepsTheNewest() {
        CinemetaCatalogRepository.clearMetadataCache()
        defer { CinemetaCatalogRepository.clearMetadataCache() }
        let context = CinemetaCatalogRepository.metadataCacheContext
        let metas = (0..<600).map { NuvioMeta(id: "tt-cache-trim-\($0)", name: "Title \($0)", type: "movie") }
        CinemetaCatalogRepository.cacheCatalogMetadata(metas, context: context)

        CinemetaCatalogRepository.trimMetadataCache(toFraction: 0.05)

        let repository = CinemetaCatalogRepository()
        XCTAssertNotNil(repository.cachedMetadata(for: "tt-cache-trim-599"))
        XCTAssertNil(repository.cachedMetadata(for: "tt-cache-trim-0"))
    }
}
