import Foundation
import PiksCore

/// Lightweight in-app ring-buffer diagnostics log for inspecting runtime state on physical iPhones.
public final class DiagnosticLogger: @unchecked Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id = UUID()
        public let timestamp: Date
        public let category: String
        public let message: String
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let maxEntries = 200

    public init() {}

    public func log(_ category: String, _ message: String) {
        lock.withLock {
            entries.append(Entry(timestamp: Date(), category: category, message: message))
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
        }
    }

    public func snapshot() -> [Entry] {
        lock.withLock { entries.reversed() }
    }

    public func clear() {
        lock.withLock { entries.removeAll() }
    }
}

/// Application dependency container mirroring Android's AppContainer.
public final class AppContainer: @unchecked Sendable {
    public let keychain: KeychainHelper
    public let cookieStore: SessionCookieStore
    public let settingsStore: SettingsStore
    public let database: PiksDatabase
    public let api: PiksApiClient
    public let mediaCache: PiksMediaCache
    public let vaultManager: VaultManager
    public let appLockManager: AppLockManager
    public let prefetcher: MediaPrefetcher
    public let downloader: MediaDownloader
    public let placeNameResolver: PlaceNameResolver
    public let uploadPipeline: UploadPipeline
    public let localSpaceCleaner: LocalSpaceCleaner
    public let smartSearch: SmartSearchEngine
    public let faceClustering: FaceClusteringEngine
    public let diagnostics: DiagnosticLogger
    public private(set) var backupCoordinator: BackgroundBackupCoordinator!
    public private(set) var mediaScanner: DeviceMediaScanner!

    public var onUploadCompletedRefresh: (@Sendable () -> Void)?

    public init() {
        self.diagnostics = DiagnosticLogger()
        self.keychain = KeychainHelper(service: "com.piks.ios.secure", accessGroup: nil, allowMemoryFallback: true)
        self.cookieStore = SessionCookieStore(keychain: keychain)
        self.settingsStore = SettingsStore(suiteName: PiksCoreInfo.resolveAppGroupIdentifier())

        let dbURL = PiksDatabase.defaultURL()
        do {
            self.database = try PiksDatabase(dbURL: dbURL)
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("piks_fallback.sqlite")
            self.database = try! PiksDatabase(dbURL: fallback)
        }

        let settingsRef = self.settingsStore
        self.api = PiksApiClient(cookieStore: cookieStore) {
            settingsRef.serverUrl
        }

        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let mediaCacheDir = cachesDir.appendingPathComponent("piks_media_cache", isDirectory: true)
        self.mediaCache = PiksMediaCache(
            rootDir: mediaCacheDir,
            maxBytesProvider: {
                Int64(settingsRef.maxCacheSizeMb) * 1024 * 1024
            },
            maxThumbBytesProvider: {
                Int64(settingsRef.maxThumbCacheSizeMb) * 1024 * 1024
            }
        )

        let cacheRef = self.mediaCache
        let diagRef = self.diagnostics
        var prefetcherBox: MediaPrefetcher? = nil
        self.vaultManager = VaultManager(
            api: api,
            keychain: keychain,
            onClearVaultDiskCache: {
                cacheRef.clearVault()
                prefetcherBox?.clearVaultMemoryCaches()
            },
            onLog: { msg in diagRef.log("Vault", msg) }
        )
        self.appLockManager = AppLockManager(keychain: keychain)
        self.prefetcher = MediaPrefetcher(api: api, vault: vaultManager, cache: mediaCache)
        self.prefetcher.onAvatarError = { msg in diagRef.log("Avatar", msg) }
        prefetcherBox = self.prefetcher
        self.downloader = MediaDownloader(api: api, vault: vaultManager)
        self.placeNameResolver = PlaceNameResolver(api: api)
        self.uploadPipeline = UploadPipeline(api: api, vault: vaultManager, db: database)
        self.localSpaceCleaner = LocalSpaceCleaner(db: database)
        self.smartSearch = SmartSearchEngine(
            api: api,
            vault: vaultManager,
            db: database,
            settings: settingsStore,
            prefetcher: prefetcher,
            diagnostics: diagnostics
        )
        self.faceClustering = FaceClusteringEngine(
            api: api,
            vault: vaultManager,
            prefetcher: prefetcher,
            smartSearch: smartSearch,
            settings: settingsStore
        )

        let apiRef = self.api
        let cookieRef = self.cookieStore
        let settingsForNotif = self.settingsStore
        self.backupCoordinator = BackgroundBackupCoordinator(
            db: database,
            settings: settingsStore,
            pipeline: uploadPipeline,
            onUploadedMedia: { [weak self] in
                self?.onUploadCompletedRefresh?()
            },
            onCheckNotifications: {
                guard cookieRef.hasSessionCookie(), !settingsForNotif.serverUrl.isEmpty else { return }
                let cachedUserId = settingsForNotif.loadCachedUserProfile(forServerUrl: settingsForNotif.serverUrl)?.id
                guard let resp = try? await apiRef.listNotifications(unreadOnly: true, limit: 30) else { return }
                for notif in resp.notifications where !notif.isRead {
                    guard notif.actorUserId != cachedUserId else { continue }
                    if !PiksNotificationManager.shared.hasSeen(notif.id) {
                        PiksNotificationManager.shared.notifyAlbumComment(
                            notificationId: notif.id,
                            albumId: notif.albumId,
                            albumName: notif.albumName,
                            senderName: notif.actorDisplayName,
                            messagePreview: notif.messagePreview,
                            isReply: notif.type == "album_reply" || notif.type == "reply"
                        )
                    }
                }
            }
        )
        self.mediaScanner = DeviceMediaScanner { [weak self] in
            guard let self else { return }
            if self.settingsStore.backupSettings.autoBackupEnabled {
                _ = self.backupCoordinator.scanAndEnqueueAutoBackup(triggerUpload: true)
            }
        }

        diagnostics.log("Boot", "AppContainer initialized (db: \(dbURL.lastPathComponent))")
    }
}
