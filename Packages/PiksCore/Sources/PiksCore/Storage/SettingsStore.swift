import Foundation
import Observation

public enum ThemeMode: String, CaseIterable, Codable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public static func fromKey(_ key: String?) -> ThemeMode {
        guard let key else { return .system }
        return ThemeMode(rawValue: key) ?? .system
    }
}

public enum GridDensity: String, CaseIterable, Codable, Sendable {
    case micro = "micro"
    case ultra = "ultra"
    case dense = "dense"
    case condensed = "condensed"
    case compact = "compact"
    case comfortable = "comfortable"
    case large = "large"

    public var columns: Int {
        switch self {
        case .micro: return 8
        case .ultra: return 7
        case .dense: return 6
        case .condensed: return 5
        case .compact: return 4
        case .comfortable: return 3
        case .large: return 2
        }
    }

    public static func fromKey(_ key: String?) -> GridDensity {
        guard let key else { return .condensed }
        return GridDensity(rawValue: key) ?? .condensed
    }

    public static func fromColumns(_ cols: Int) -> GridDensity {
        switch cols {
        case ...2: return .large
        case 3: return .comfortable
        case 4: return .compact
        case 5: return .condensed
        case 6: return .dense
        case 7: return .ultra
        default: return .micro
        }
    }
}

public enum GridAspect: String, CaseIterable, Codable, Sendable {
    case square = "square"
    case portrait = "portrait"

    public static func fromKey(_ key: String?) -> GridAspect {
        guard let key else { return .square }
        return GridAspect(rawValue: key) ?? .square
    }
}

public enum GridSpacing: String, CaseIterable, Codable, Sendable {
    case none = "none"
    case tight = "tight"
    case normal = "normal"
    case wide = "wide"

    public var points: CGFloat {
        switch self {
        case .none: return 0
        case .tight: return 4
        case .normal: return 10
        case .wide: return 16
        }
    }

    public static func fromKey(_ key: String?) -> GridSpacing {
        guard let key else { return .normal }
        return GridSpacing(rawValue: key) ?? .normal
    }
}

public enum UploadQuality: String, CaseIterable, Codable, Sendable {
    case original = "original"
    case storageSaver = "storage_saver"

    public static func fromKey(_ key: String?) -> UploadQuality {
        guard let key else { return .storageSaver }
        return UploadQuality(rawValue: key) ?? .storageSaver
    }
}

public enum StorageSaverTarget: String, CaseIterable, Codable, Sendable {
    case both = "both"
    case imagesOnly = "images_only"
    case videosOnly = "videos_only"

    public static func fromKey(_ key: String?) -> StorageSaverTarget {
        guard let key else { return .imagesOnly }
        return StorageSaverTarget(rawValue: key) ?? .imagesOnly
    }
}

public enum AlbumSortMode: String, CaseIterable, Codable, Sendable {
    case recent = "recent"
    case nameAsc = "name"
    case mostItems = "items"

    public var label: String {
        switch self {
        case .recent: return "Recently updated"
        case .nameAsc: return "Name A–Z"
        case .mostItems: return "Most items"
        }
    }

    public static func fromKey(_ key: String?) -> AlbumSortMode {
        guard let key else { return .recent }
        return AlbumSortMode(rawValue: key) ?? .recent
    }
}

/// Layman-friendly controls for on-device People face clustering strictness.
public enum FaceGroupingStrictness: String, CaseIterable, Codable, Sendable {
    case strict = "strict"
    case balanced = "balanced"
    case relaxed = "relaxed"

    public var label: String {
        switch self {
        case .strict: return "Strict"
        case .balanced: return "Balanced"
        case .relaxed: return "Relaxed"
        }
    }

    public var summary: String {
        switch self {
        case .strict: return "Avoids mixing different people together (may split one person into a few groups)."
        case .balanced: return "Recommended balance between keeping one person together and separating others."
        case .relaxed: return "Groups more aggressively across angles, lighting, and accessories."
        }
    }

    public static func fromKey(_ key: String?) -> FaceGroupingStrictness {
        guard let key else { return .balanced }
        return FaceGroupingStrictness(rawValue: key) ?? .balanced
    }
}

public struct BackupSettings: Equatable, Codable, Sendable {
    public var autoBackupEnabled: Bool
    public var wifiOnly: Bool
    public var chargingOnly: Bool
    public var batteryNotLow: Bool
    public var includeVideos: Bool
    public var encryptAutoBackup: Bool
    public var alwaysOnMonitor: Bool
    public var uploadQuality: UploadQuality
    public var storageSaverTarget: StorageSaverTarget
    public var targetAlbumId: String
    public var lastScanEpochMs: Int64

    public init(
        autoBackupEnabled: Bool = false,
        wifiOnly: Bool = true,
        chargingOnly: Bool = false,
        batteryNotLow: Bool = true,
        includeVideos: Bool = true,
        encryptAutoBackup: Bool = false,
        alwaysOnMonitor: Bool = false,
        uploadQuality: UploadQuality = .storageSaver,
        storageSaverTarget: StorageSaverTarget = .imagesOnly,
        targetAlbumId: String = "",
        lastScanEpochMs: Int64 = 0
    ) {
        self.autoBackupEnabled = autoBackupEnabled
        self.wifiOnly = wifiOnly
        self.chargingOnly = chargingOnly
        self.batteryNotLow = batteryNotLow
        self.includeVideos = includeVideos
        self.encryptAutoBackup = encryptAutoBackup
        self.alwaysOnMonitor = alwaysOnMonitor
        self.uploadQuality = uploadQuality
        self.storageSaverTarget = storageSaverTarget
        self.targetAlbumId = targetAlbumId
        self.lastScanEpochMs = lastScanEpochMs
    }

    public func shouldCompress(mediaType: String) -> Bool {
        guard uploadQuality == .storageSaver else { return false }
        switch storageSaverTarget {
        case .both: return true
        case .imagesOnly: return mediaType == "photo"
        case .videosOnly: return mediaType == "video"
        }
    }
}

public struct AppLockSettings: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var biometricEnabled: Bool
    public var linkVaultUnlock: Bool
    public var timeoutSeconds: Int // 0 = immediate, 30, 60, 300

    public init(
        enabled: Bool = false,
        biometricEnabled: Bool = false,
        linkVaultUnlock: Bool = false,
        timeoutSeconds: Int = 30
    ) {
        self.enabled = enabled
        self.biometricEnabled = biometricEnabled
        self.linkVaultUnlock = linkVaultUnlock
        self.timeoutSeconds = timeoutSeconds
    }
}

/// Shared App Group UserDefaults store mirroring Android's DataStore SettingsStore.
@Observable
public final class SettingsStore: @unchecked Sendable {
    public static let defaultMaxCacheMb = 2048
    public static let defaultMaxThumbCacheMb = 500
    public static let defaultAccentColorHex = "#448AFF"

    @ObservationIgnored private let defaults: UserDefaults

    public var serverUrl: String
    public var themeMode: ThemeMode
    public var mapTheme: ThemeMode
    public var gridDensity: GridDensity
    public var albumGridColumns: Int
    public var roundedGridCorners: Bool
    public var gridAspect: GridAspect
    public var gridSpacing: GridSpacing
    public var maxCacheSizeMb: Int
    public var maxThumbCacheSizeMb: Int
    public var accentColorHex: String
    public var appLockSettings: AppLockSettings
    public var backupSettings: BackupSettings
    public var recentTags: [String]
    public var recentSearches: [String]
    public var albumSortMode: AlbumSortMode
    public var cachedAlbumChoices: [(id: String, name: String)] = []
    public var lastBackgroundRunEpochMs: Int64
    public var lastBackgroundUploadedCount: Int
    public static let defaultMaxSearchIndexMb = 50

    public var smartSearchEnabled: Bool
    public var smartSearchWifiOnly: Bool
    public var smartSearchLastSyncIso: String
    public var maxSearchIndexSizeMb: Int // 0 = Unlimited
    public var faceGroupingStrictness: FaceGroupingStrictness
    public var faceMatchAccessories: Bool

    public init(suiteName: String? = PiksCoreInfo.appGroupIdentifier) {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            self.defaults = suite
        } else {
            self.defaults = .standard
        }

        self.serverUrl = Self.normalizeServerUrl(defaults.string(forKey: Keys.serverUrl) ?? "")
        self.themeMode = ThemeMode.fromKey(defaults.string(forKey: Keys.themeMode))
        self.mapTheme = ThemeMode.fromKey(defaults.string(forKey: Keys.mapTheme))
        self.gridDensity = GridDensity.fromKey(defaults.string(forKey: Keys.gridDensity))
        let savedAlbumCols = defaults.object(forKey: Keys.albumGridColumns) as? Int ?? 3
        self.albumGridColumns = min(4, max(1, savedAlbumCols))
        self.roundedGridCorners = defaults.object(forKey: Keys.roundedGridCorners) as? Bool ?? true
        self.gridAspect = GridAspect.fromKey(defaults.string(forKey: Keys.gridAspect))
        self.gridSpacing = GridSpacing.fromKey(defaults.string(forKey: Keys.gridSpacing))
        self.maxCacheSizeMb = defaults.object(forKey: Keys.maxCacheMb) as? Int ?? Self.defaultMaxCacheMb
        self.maxThumbCacheSizeMb = defaults.object(forKey: Keys.maxThumbCacheMb) as? Int ?? Self.defaultMaxThumbCacheMb
        self.accentColorHex = defaults.string(forKey: Keys.accentColorHex) ?? Self.defaultAccentColorHex
        self.appLockSettings = AppLockSettings(
            enabled: defaults.bool(forKey: Keys.appLockEnabled),
            biometricEnabled: defaults.bool(forKey: Keys.appLockBiometric),
            linkVaultUnlock: defaults.bool(forKey: Keys.appLockLinkVault),
            timeoutSeconds: defaults.object(forKey: Keys.appLockTimeoutSec) as? Int ?? 30
        )
        self.backupSettings = BackupSettings(
            autoBackupEnabled: defaults.bool(forKey: Keys.autoBackupEnabled),
            wifiOnly: defaults.object(forKey: Keys.backupWifiOnly) as? Bool ?? true,
            chargingOnly: defaults.bool(forKey: Keys.backupChargingOnly),
            batteryNotLow: defaults.object(forKey: Keys.backupBatteryNotLow) as? Bool ?? true,
            includeVideos: defaults.object(forKey: Keys.backupIncludeVideos) as? Bool ?? true,
            encryptAutoBackup: defaults.bool(forKey: Keys.backupEncrypt),
            alwaysOnMonitor: defaults.bool(forKey: Keys.backupAlwaysOnMonitor),
            uploadQuality: UploadQuality.fromKey(defaults.string(forKey: Keys.uploadQuality)),
            storageSaverTarget: StorageSaverTarget.fromKey(defaults.string(forKey: Keys.storageSaverTarget)),
            targetAlbumId: defaults.string(forKey: Keys.backupAlbumId) ?? "",
            lastScanEpochMs: Int64(defaults.integer(forKey: Keys.lastScanMs))
        )
        self.recentTags = Self.splitLines(defaults.string(forKey: Keys.recentTags))
        self.recentSearches = Array(Self.splitLines(defaults.string(forKey: Keys.recentSearches)).prefix(6))
        self.albumSortMode = AlbumSortMode.fromKey(defaults.string(forKey: Keys.albumSort))
        self.lastBackgroundRunEpochMs = Int64(defaults.integer(forKey: Keys.lastBgRunMs))
        self.lastBackgroundUploadedCount = defaults.integer(forKey: Keys.lastBgUploadedCount)
        self.smartSearchEnabled = defaults.bool(forKey: Keys.smartSearchEnabled)
        self.smartSearchWifiOnly = defaults.object(forKey: Keys.smartSearchWifiOnly) as? Bool ?? true
        self.smartSearchLastSyncIso = defaults.string(forKey: Keys.smartSearchLastSyncIso) ?? ""
        self.maxSearchIndexSizeMb = defaults.object(forKey: Keys.maxSearchIndexSizeMb) as? Int ?? Self.defaultMaxSearchIndexMb
        self.faceGroupingStrictness = FaceGroupingStrictness.fromKey(defaults.string(forKey: Keys.faceGroupingStrictness))
        self.faceMatchAccessories = defaults.object(forKey: Keys.faceMatchAccessories) as? Bool ?? false
        self.cachedAlbumChoices = Self.decodeCachedAlbums(defaults.string(forKey: Keys.cachedAlbums))
    }

    public func setServerUrl(_ raw: String) {
        let normalized = Self.normalizeServerUrl(raw)
        serverUrl = normalized
        defaults.set(normalized, forKey: Keys.serverUrl)
    }

    public func setThemeMode(_ mode: ThemeMode) {
        themeMode = mode
        defaults.set(mode.rawValue, forKey: Keys.themeMode)
    }

    public func setMapTheme(_ mode: ThemeMode) {
        mapTheme = mode
        defaults.set(mode.rawValue, forKey: Keys.mapTheme)
    }

    public func setGridDensity(_ density: GridDensity) {
        gridDensity = density
        defaults.set(density.rawValue, forKey: Keys.gridDensity)
    }

    public func setAlbumGridColumns(_ columns: Int) {
        let clamped = min(4, max(1, columns))
        albumGridColumns = clamped
        defaults.set(clamped, forKey: Keys.albumGridColumns)
    }

    public func setRoundedGridCorners(_ rounded: Bool) {
        roundedGridCorners = rounded
        defaults.set(rounded, forKey: Keys.roundedGridCorners)
    }

    public func setGridAspect(_ aspect: GridAspect) {
        gridAspect = aspect
        defaults.set(aspect.rawValue, forKey: Keys.gridAspect)
    }

    public func setGridSpacing(_ spacing: GridSpacing) {
        gridSpacing = spacing
        defaults.set(spacing.rawValue, forKey: Keys.gridSpacing)
    }

    public func setMaxCacheSizeMb(_ sizeMb: Int) {
        let clamped = min(10240, max(0, sizeMb))
        maxCacheSizeMb = clamped
        defaults.set(clamped, forKey: Keys.maxCacheMb)
    }

    public func setMaxThumbCacheSizeMb(_ sizeMb: Int) {
        let clamped = min(2048, max(0, sizeMb))
        maxThumbCacheSizeMb = clamped
        defaults.set(clamped, forKey: Keys.maxThumbCacheMb)
    }

    public func setAccentColorHex(_ hex: String) {
        let normalized = Self.normalizeAccentHex(hex) ?? Self.defaultAccentColorHex
        accentColorHex = normalized
        defaults.set(normalized, forKey: Keys.accentColorHex)
    }

    public func updateAppLockSettings(_ transform: (inout AppLockSettings) -> Void) {
        var next = appLockSettings
        transform(&next)
        appLockSettings = next
        defaults.set(next.enabled, forKey: Keys.appLockEnabled)
        defaults.set(next.biometricEnabled, forKey: Keys.appLockBiometric)
        defaults.set(next.linkVaultUnlock, forKey: Keys.appLockLinkVault)
        defaults.set(next.timeoutSeconds, forKey: Keys.appLockTimeoutSec)
    }

    public func updateBackupSettings(_ transform: (inout BackupSettings) -> Void) {
        var next = backupSettings
        transform(&next)
        backupSettings = next
        defaults.set(next.autoBackupEnabled, forKey: Keys.autoBackupEnabled)
        defaults.set(next.wifiOnly, forKey: Keys.backupWifiOnly)
        defaults.set(next.chargingOnly, forKey: Keys.backupChargingOnly)
        defaults.set(next.batteryNotLow, forKey: Keys.backupBatteryNotLow)
        defaults.set(next.includeVideos, forKey: Keys.backupIncludeVideos)
        defaults.set(next.encryptAutoBackup, forKey: Keys.backupEncrypt)
        defaults.set(next.alwaysOnMonitor, forKey: Keys.backupAlwaysOnMonitor)
        defaults.set(next.uploadQuality.rawValue, forKey: Keys.uploadQuality)
        defaults.set(next.storageSaverTarget.rawValue, forKey: Keys.storageSaverTarget)
        defaults.set(next.targetAlbumId, forKey: Keys.backupAlbumId)
        defaults.set(next.lastScanEpochMs, forKey: Keys.lastScanMs)
    }

    public func setLastScanEpochMs(_ epochMs: Int64) {
        defaults.set(epochMs, forKey: Keys.lastScanMs)
        if Thread.isMainThread {
            var next = backupSettings
            next.lastScanEpochMs = epochMs
            backupSettings = next
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                var next = self.backupSettings
                next.lastScanEpochMs = epochMs
                self.backupSettings = next
            }
        }
    }

    public func recordBackgroundRun(uploadedCount: Int) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        defaults.set(nowMs, forKey: Keys.lastBgRunMs)
        defaults.set(uploadedCount, forKey: Keys.lastBgUploadedCount)
        if Thread.isMainThread {
            lastBackgroundRunEpochMs = nowMs
            lastBackgroundUploadedCount = uploadedCount
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.lastBackgroundRunEpochMs = nowMs
                self?.lastBackgroundUploadedCount = uploadedCount
            }
        }
    }

    public func setSmartSearchEnabled(_ enabled: Bool) {
        smartSearchEnabled = enabled
        defaults.set(enabled, forKey: Keys.smartSearchEnabled)
    }

    public func setSmartSearchWifiOnly(_ wifiOnly: Bool) {
        smartSearchWifiOnly = wifiOnly
        defaults.set(wifiOnly, forKey: Keys.smartSearchWifiOnly)
    }

    public func setSmartSearchLastSyncIso(_ iso: String) {
        smartSearchLastSyncIso = iso
        defaults.set(iso, forKey: Keys.smartSearchLastSyncIso)
    }

    public func setMaxSearchIndexSizeMb(_ mb: Int) {
        let clamped = max(0, mb)
        maxSearchIndexSizeMb = clamped
        defaults.set(clamped, forKey: Keys.maxSearchIndexSizeMb)
    }

    public func setFaceGroupingStrictness(_ strictness: FaceGroupingStrictness) {
        faceGroupingStrictness = strictness
        defaults.set(strictness.rawValue, forKey: Keys.faceGroupingStrictness)
    }

    public func setFaceMatchAccessories(_ enabled: Bool) {
        faceMatchAccessories = enabled
        defaults.set(enabled, forKey: Keys.faceMatchAccessories)
    }

    public func getLastAccountKey() -> String {
        defaults.string(forKey: Keys.lastAccountKey) ?? ""
    }

    public func setLastAccountKey(_ accountKey: String) {
        defaults.set(accountKey, forKey: Keys.lastAccountKey)
    }

    public func saveCachedUserProfile(_ profile: UserProfile?, serverUrl: String) {
        let normalized = Self.normalizeServerUrl(serverUrl)
        guard let profile, !normalized.isEmpty,
              let data = try? JSONEncoder().encode(profile) else {
            defaults.removeObject(forKey: Keys.cachedUserProfileJson)
            defaults.removeObject(forKey: Keys.cachedUserProfileServer)
            return
        }
        defaults.set(data, forKey: Keys.cachedUserProfileJson)
        defaults.set(normalized, forKey: Keys.cachedUserProfileServer)
    }

    public func loadCachedUserProfile(forServerUrl serverUrl: String) -> UserProfile? {
        let normalized = Self.normalizeServerUrl(serverUrl)
        guard !normalized.isEmpty,
              Self.normalizeServerUrl(defaults.string(forKey: Keys.cachedUserProfileServer) ?? "") == normalized,
              let data = defaults.data(forKey: Keys.cachedUserProfileJson) else {
            return nil
        }
        return try? JSONDecoder().decode(UserProfile.self, from: data)
    }

    public func hasCompletedOnboarding(accountKey: String) -> Bool {
        let normalizedKey = Self.normalizeAccountKey(accountKey)
        guard !normalizedKey.isEmpty else { return true }
        let list = Self.splitLines(defaults.string(forKey: Keys.onboardedAccounts))
        return list.contains { Self.normalizeAccountKey($0) == normalizedKey }
    }

    public func markOnboardingCompleted(accountKey: String) {
        let normalizedKey = Self.normalizeAccountKey(accountKey)
        guard !normalizedKey.isEmpty else { return }
        var set = Set(Self.splitLines(defaults.string(forKey: Keys.onboardedAccounts)).map { Self.normalizeAccountKey($0) })
        set.insert(normalizedKey)
        defaults.set(set.joined(separator: "\n"), forKey: Keys.onboardedAccounts)
    }

    public func recordRecentTags(_ newTags: [String]) {
        let cleaned = newTags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return }
        var seen = Set<String>()
        var merged: [String] = []
        for tag in cleaned + recentTags {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                merged.append(tag)
            }
        }
        recentTags = Array(merged.prefix(15))
        defaults.set(recentTags.joined(separator: "\n"), forKey: Keys.recentTags)
    }

    public func recordRecentSearch(_ query: String) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        let existing = recentSearches.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        recentSearches = Array(([clean] + existing).prefix(6))
        defaults.set(recentSearches.joined(separator: "\n"), forKey: Keys.recentSearches)
    }

    public func removeRecentSearch(_ query: String) {
        recentSearches = recentSearches.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        defaults.set(recentSearches.joined(separator: "\n"), forKey: Keys.recentSearches)
    }

    public func clearRecentSearches() {
        recentSearches = []
        defaults.removeObject(forKey: Keys.recentSearches)
    }

    public func setAlbumSortMode(_ mode: AlbumSortMode) {
        albumSortMode = mode
        defaults.set(mode.rawValue, forKey: Keys.albumSort)
    }

    public func saveCachedAlbumChoices(_ albums: [AlbumSummary]) {
        let pairs = albums.map { ($0.id, $0.name) }
        cachedAlbumChoices = pairs
        let encoded = pairs.map { "\($0.0)\t\($0.1)" }.joined(separator: "\n")
        defaults.set(encoded, forKey: Keys.cachedAlbums)
    }

    private static func decodeCachedAlbums(_ raw: String?) -> [(id: String, name: String)] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw.components(separatedBy: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
    }

    public static func normalizeAccentHex(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let withHash = trimmed.hasPrefix("#") ? trimmed : "#\(trimmed)"
        guard withHash.count == 7 else { return nil }
        let hexPart = withHash.dropFirst()
        let allowed = CharacterSet(charactersIn: "0123456789ABCDEFabcdef")
        guard hexPart.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return withHash.uppercased()
    }

    public static func normalizeServerUrl(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") {
            trimmed = "http://" + trimmed.dropFirst(7)
        } else if lower.hasPrefix("https://") {
            trimmed = "https://" + trimmed.dropFirst(8)
        } else {
            trimmed = "https://\(trimmed)"
        }
        if let schemeRange = trimmed.range(of: "://") {
            let hostStart = schemeRange.upperBound
            let rest = trimmed[hostStart...]
            if let pathStart = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
                trimmed = String(trimmed[..<hostStart]) + trimmed[hostStart..<pathStart].lowercased() + String(trimmed[pathStart...])
            } else {
                trimmed = String(trimmed[..<hostStart]) + rest.lowercased()
            }
        }
        return trimmed
    }

    public static func normalizeAccountKey(_ accountKey: String) -> String {
        let trimmed = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let sep = trimmed.lastIndex(of: "|"), sep > trimmed.startIndex else {
            return trimmed
        }
        let urlPart = normalizeServerUrl(String(trimmed[..<sep]))
        let userPart = String(trimmed[trimmed.index(after: sep)...])
        return "\(urlPart)|\(userPart)"
    }

    private static func splitLines(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        for line in raw.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && seen.insert(t).inserted {
                out.append(t)
            }
        }
        return out
    }

    private enum Keys {
        static let serverUrl = "server_url"
        static let lastAccountKey = "last_account_key"
        static let cachedUserProfileJson = "cached_user_profile_json"
        static let cachedUserProfileServer = "cached_user_profile_server"
        static let onboardedAccounts = "onboarded_accounts"
        static let themeMode = "theme_mode"
        static let mapTheme = "map_theme"
        static let gridDensity = "grid_density"
        static let albumGridColumns = "album_grid_columns"
        static let roundedGridCorners = "rounded_grid_corners"
        static let gridAspect = "grid_aspect"
        static let gridSpacing = "grid_spacing"
        static let autoBackupEnabled = "auto_backup_enabled"
        static let backupWifiOnly = "backup_wifi_only"
        static let backupChargingOnly = "backup_charging_only"
        static let backupBatteryNotLow = "backup_battery_not_low"
        static let backupIncludeVideos = "backup_include_videos"
        static let backupEncrypt = "backup_encrypt"
        static let backupAlwaysOnMonitor = "backup_always_on_monitor"
        static let uploadQuality = "upload_quality"
        static let storageSaverTarget = "storage_saver_target"
        static let backupAlbumId = "backup_album_id"
        static let lastScanMs = "last_scan_epoch_ms"
        static let maxCacheMb = "max_cache_size_mb"
        static let maxThumbCacheMb = "max_thumb_cache_size_mb"
        static let accentColorHex = "accent_color_hex"
        static let appLockEnabled = "app_lock_enabled"
        static let appLockBiometric = "app_lock_biometric"
        static let appLockLinkVault = "app_lock_link_vault"
        static let appLockTimeoutSec = "app_lock_timeout_sec"
        static let recentTags = "recent_tags"
        static let recentSearches = "recent_searches"
        static let albumSort = "album_sort"
        static let cachedAlbums = "cached_album_choices"
        static let lastBgRunMs = "last_bg_run_epoch_ms"
        static let lastBgUploadedCount = "last_bg_uploaded_count"
        static let smartSearchEnabled = "smart_search_enabled"
        static let smartSearchWifiOnly = "smart_search_wifi_only"
        static let smartSearchLastSyncIso = "smart_search_last_sync_iso"
        static let maxSearchIndexSizeMb = "max_search_index_size_mb"
        static let faceGroupingStrictness = "face_grouping_strictness"
        static let faceMatchAccessories = "face_match_accessories"
    }
}
