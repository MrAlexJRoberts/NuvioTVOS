//
//  SettingsSyncPolicy.swift
//  NuvioTV
//
//  Which settings may leave this Apple TV, and through which sync.
//

import Foundation

/// How far a setting travels.
enum SettingSyncScope: Equatable, Sendable {
    /// Synced through the Nuvio account and iCloud.
    case synced
    /// Synced through the Nuvio account only: its own table, or values tied to
    /// this Apple TV's picture, sound, storage or network that iCloud leaves alone.
    case accountOnly
    /// Stays on this Apple TV (`SettingsKey.deviceLocal`).
    case deviceLocal
    /// A password, key or token. Kept in Keychain or on this Apple TV; never synced.
    case secret
}

/// One place that answers "does this setting sync, and where?".
///
/// The Nuvio account's settings payload is unchanged here (it follows
/// `SettingsKey.deviceLocal` and the add-on table, as the server expects).
/// iCloud is stricter: it skips settings that describe this Apple TV's own
/// hardware, AV chain or storage, and indexes that are large and rebuilt from
/// servers. iCloud key-value storage holds 1 MB in all, so those don't belong there.
enum SettingsSyncPolicy {
    /// Picture, sound, decoding, cache and diagnostic settings tuned for one Apple TV
    /// and what it's connected to (an Apple TV HD and a 4K, or a TV and a projector,
    /// want different values).
    static let deviceSpecificPlayback: Set<String> = [
        SettingsKey.trueHDSpatialAudio, SettingsKey.trueHDSpatialAudioLayout,
        SettingsKey.preferDualLayerDolbyVision, SettingsKey.dualLayerRoute,
        SettingsKey.foldsDolbyVisionFEL, SettingsKey.profile7HDR10BaseLayer,
        SettingsKey.dolbyVisionOnHDR10Mode, SettingsKey.softwarePathHardwareDecode,
        SettingsKey.preferHDR10Plus, SettingsKey.lowResUpscaling, SettingsKey.upscaleScaler,
        SettingsKey.hdr10ToneMapTargetPeakNits, SettingsKey.losslessAudioBridge,
        SettingsKey.preserveSubwooferBassInStereo, SettingsKey.binauralAudio,
        SettingsKey.loudnessNormalizer, SettingsKey.loudnessTargetPreset,
        SettingsKey.frameRateMatching, SettingsKey.preferHardwareDecodedStreams,
        SettingsKey.preferAV1Sources,
        SettingsKey.networkCache, SettingsKey.hybridDiskCacheEnabled,
        SettingsKey.hybridDiskCacheLimitGB, SettingsKey.p2pCacheLimitGB,
        SettingsKey.audioDelayPersistEnabled, SettingsKey.persistentAudioDelayMs,
        SettingsKey.playbackDiagnostics, SettingsKey.playbackDebug,
    ]

    /// Indexes built from media servers on the local network: large, and rebuilt
    /// on each Apple TV from the servers themselves.
    static let localNetworkIndexes: Set<String> = [
        SettingsKey.smbLibraryIndex, SettingsKey.jellyfinLibraryIndex,
    ]

    /// Secrets that older versions stored with settings.
    static let secretKeys: Set<String> = ProviderCredentialStore.keys.union([
        SettingsKey.simklAccessToken, SettingsKey.simklRefreshToken,
        SettingsKey.wetrakrAccessToken, SettingsKey.wetrakrRefreshToken,
    ])

    static func scope(for key: String) -> SettingSyncScope {
        if secretKeys.contains(key) { return .secret }
        if SettingsKey.deviceLocal.contains(key) { return .deviceLocal }
        if SettingsKey.syncedViaAddonRPC.contains(key)
            || deviceSpecificPlayback.contains(key)
            || localNetworkIndexes.contains(key) {
            return .accountOnly
        }
        return .synced
    }

    static func syncsThroughICloud(_ key: String) -> Bool {
        scope(for: key) == .synced
    }
}
