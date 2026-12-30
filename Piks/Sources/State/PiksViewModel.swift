import Foundation
import Observation
import Network
import SwiftUI
import UIKit
import Photos
import PiksCore

public enum NavSection: String, CaseIterable, Sendable {
    case photos
    case albums
    case library
    case recent
    case favorites
    case places
    case search
    case trash
    case settings
    case backup
    case admin
}

public enum TransfersTab: String, CaseIterable, Sendable {
    case uploads = "Uploads"
    case downloads = "Downloads"
}

public enum DownloadTaskStatus: String, Sendable, Equatable {
    case queued
    case downloading
    case decrypting
    case saving
    case completed
    case failed
    case cancelled

    public var isActive: Bool {
        self == .queued || self == .downloading || self == .decrypting || self == .saving
    }

    public var isFinished: Bool {
        self == .completed || self == .failed || self == .cancelled
    }
}

public struct DownloadTaskItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let item: MediaItem
    public let displayName: String
    public let fileSize: Int64
    public var status: DownloadTaskStatus
    public var stage: String
    public var progress: Int
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        item: MediaItem,
        displayName: String,
        fileSize: Int64,
        status: DownloadTaskStatus = .queued,
        stage: String = "Queued",
        progress: Int = 0,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.item = item
        self.displayName = displayName
        self.fileSize = fileSize
        self.status = status
        self.stage = stage
        self.progress = progress
        self.errorMessage = errorMessage
    }
}

public struct StagedShareOptions: Equatable, Sendable {
    public let encrypt: Bool
    public let uploadQuality: UploadQuality
    public let storageSaverTarget: StorageSaverTarget
    public let albumId: String
}

public struct DownloadProgressState: Equatable, Sendable {
    public let mediaId: String
    public let stage: String
    public let percent: Int?
}

public struct BulkTransferProgress: Equatable, Sendable {
    public let label: String
    public let processed: Int
    public let total: Int
    public let currentFileName: String?
    public let isShare: Bool

    public var progressPct: Int {
        total > 0 ? min(100, max(0, (processed * 100) / total)) : 0
    }
}

public struct PasswordPromptRequest: Identifiable {
    public let id = UUID()
    public let title: String
    public let description: String
    public let confirmLabel: String
    public let onVerify: (String) async throws -> Void
}

public enum PhotosSourceTab: String, Equatable, Hashable, Sendable {
    case piksCloud
    case onDevice
}

public enum SmartAlbumKind: String, Equatable, Hashable, Sendable {
    case recentlyUploaded
    case favorites
}

public struct InitialSetupConfig: Sendable {
    public let encryptByDefault: Bool
    public let autoBackupEnabled: Bool
    public let selectedBackupFolders: [DeviceMediaFolder]
    public let wifiOnly: Bool
    public let includeVideos: Bool
    public let encryptAutoBackup: Bool
    public let uploadQuality: UploadQuality
    public let storageSaverTarget: StorageSaverTarget
    public let maxCacheSizeMb: Int
    public let maxThumbCacheSizeMb: Int
    public let appLockEnabled: Bool
    public let appLockPin: String?
    public let biometricEnabled: Bool
    public let linkVaultUnlock: Bool
    public let biometricVaultUnlock: Bool
    public let smartSearchEnabled: Bool
    public let smartSearchWifiOnly: Bool

    public init(
        encryptByDefault: Bool,
        autoBackupEnabled: Bool,
        selectedBackupFolders: [DeviceMediaFolder],
        wifiOnly: Bool,
        includeVideos: Bool,
        encryptAutoBackup: Bool,
        uploadQuality: UploadQuality,
        storageSaverTarget: StorageSaverTarget,
        maxCacheSizeMb: Int,
        maxThumbCacheSizeMb: Int,
        appLockEnabled: Bool,
        appLockPin: String?,
        biometricEnabled: Bool,
        linkVaultUnlock: Bool,
        biometricVaultUnlock: Bool,
        smartSearchEnabled: Bool = false,
        smartSearchWifiOnly: Bool = true
    ) {
        self.encryptByDefault = encryptByDefault
        self.autoBackupEnabled = autoBackupEnabled
        self.selectedBackupFolders = selectedBackupFolders
        self.wifiOnly = wifiOnly
        self.includeVideos = includeVideos
        self.encryptAutoBackup = encryptAutoBackup
        self.uploadQuality = uploadQuality
        self.storageSaverTarget = storageSaverTarget
        self.maxCacheSizeMb = maxCacheSizeMb
        self.maxThumbCacheSizeMb = maxThumbCacheSizeMb
        self.appLockEnabled = appLockEnabled
        self.appLockPin = appLockPin
        self.biometricEnabled = biometricEnabled
        self.linkVaultUnlock = linkVaultUnlock
        self.biometricVaultUnlock = biometricVaultUnlock
        self.smartSearchEnabled = smartSearchEnabled
        self.smartSearchWifiOnly = smartSearchWifiOnly
    }
}

/// Shared album conversation shown as a full-screen page above the gallery and Lightbox.
public struct AlbumChatTarget: Identifiable, Equatable {
    public let album: AlbumSummary
    public let media: MediaItem?
    public var id: String { album.id }

    public static func == (lhs: AlbumChatTarget, rhs: AlbumChatTarget) -> Bool {
        lhs.album.id == rhs.album.id && lhs.media?.id == rhs.media?.id
    }
}

public struct CloudSubscriptionThankYouInfo: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let tier: String
    public let planName: String
    public let storageLabel: String
    public let priceLabel: String
    public let yearly: Bool
    public let accentHex: UInt32
}

public enum ActiveAppSheet: Identifiable {
    case upload
    case vaultSetup
    case vaultUnlock
    case rotatePassphrase
    case passwordConfirm(PasswordPromptRequest)
    case photoEditor(MediaItem)
    case shareAlbum(AlbumSummary)
    case albumPicker([String])

    public var id: String {
        switch self {
        case .upload: return "upload"
        case .vaultSetup: return "vaultSetup"
        case .vaultUnlock: return "vaultUnlock"
        case .rotatePassphrase: return "rotatePassphrase"
        case .passwordConfirm(let req): return "pw_\(req.id.uuidString)"
        case .photoEditor(let item): return "edit_\(item.id)"
        case .shareAlbum(let alb): return "share_\(alb.id)"
        case .albumPicker(let ids): return "albpick_\(ids.count)_\(ids.first ?? "")"
        }
    }
}

@Observable
@MainActor
public final class PiksViewModel {
    @ObservationIgnored public let container: AppContainer
    @ObservationIgnored public let billing = PiksBillingManager()

    // Boot & Auth
    public var booting = true
    public var recentSubscriptionThankYou: CloudSubscriptionThankYouInfo? = nil
    public var serverUrl = ""
    public var serverConnected = false
    public var serverConnecting = false
    public var serverError: String? = nil
    public var lastCheckedServerUrl = ""
    public var serverCheckLatencyMs: Int? = nil
    public var setupStatus: SetupStatusResponse? = nil
    @ObservationIgnored public let googleOAuth = GoogleOAuthSession()
    public var authSubmitting = false
    public var authError: String? = nil
    public var user: UserProfile? = nil
    public var showInitialSetupWizard = false

    // App Lock
    public var isAppLocked = false

    // Navigation & Filtering
    public var section: NavSection = .photos
    public var selectedAlbumId: String? = nil
    public var searchQuery: String = ""
    public var typeFilter: String = "all" // all | photo | video
    public var encFilter: String = "all"  // all | true | false
    public var dateFrom: String = ""
    public var dateTo: String = ""

    // Media & Albums
    public var items: [MediaItem] = []
    public var nextCursor: String? = nil
    public var totalCount: Int = 0

    // On-device Smart Search (MobileCLIP-S0 + Apple Vision OCR)
    public var smartSearchHits: [SmartSearchHit] = []
    @ObservationIgnored private var smartSearchItemCache: [String: MediaItem] = [:]
    @ObservationIgnored private var smartSearchTask: Task<Void, Never>? = nil
    public var loadingMedia = false
    public var refreshing = false
    public var albums: [AlbumSummary] = []
    public var sharedAlbums: [AlbumSummary] = []
    public var selectedIds: Set<String> = []
    public var deletingIds: Set<String> = []
    @ObservationIgnored private var mediaLoadGeneration: Int = 0

    // Modals & Overlays (single unified sheet avoids iOS multi-.sheet presentation conflicts;
    // Vault unlock uses a direct zIndex(90) modal overlay above Gallery/Lightbox/Drawer)
    public var activeSheet: ActiveAppSheet? = nil
    public var showVaultUnlockOverlay = false
    public var vaultUnlockSubmitting = false
    public var vaultUnlockStage: String? = nil
    public var vaultUnlockError: String? = nil
    @ObservationIgnored private var vaultUnlockGeneration: Int = 0

    public var lightboxIndex: Int? = nil
    public var customLightboxItems: [MediaItem]? = nil
    public var activeDownload: DownloadProgressState? = nil
    public var downloadQueue: [DownloadTaskItem] = []
    public var activeTransfersTab: TransfersTab = .uploads
    public var unreadAlbumCommentCounts: [String: Int] = [:]
    public var emptyTrashJob: EmptyTrashJobStatus? = nil

    @ObservationIgnored private var seenNotificationIds = Set<String>()
    @ObservationIgnored private var notificationPollTask: Task<Void, Never>? = nil
    @ObservationIgnored private var notificationsUnsupportedOnServer = false
    public var bulkTransferProgress: BulkTransferProgress? = nil
    public var activeToast: ToastBannerState? = nil
    public var isOnline = true
    public var serverUnreachable = false
    public var pendingSharedFileURLs: [URL] = []
    public var pendingSharedOptions: StagedShareOptions? = nil
    public var importingSharedInbox = false
    @ObservationIgnored private var sharedInboxImportTask: Task<Void, Never>? = nil

    @ObservationIgnored private var downloadTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let downloadSemaphore = AsyncSemaphore(value: 3)
    @ObservationIgnored private var downloadWaveSaved = 0
    @ObservationIgnored private var downloadWaveFailed = 0
    @ObservationIgnored private var downloadWaveLastSavedName: String? = nil

    public var activeDownloadCount: Int {
        downloadQueue.filter(\.status.isActive).count
    }

    public var overallDownloadProgressPct: Int {
        let active = downloadQueue.filter(\.status.isActive)
        guard !active.isEmpty else { return 0 }
        let sum = active.reduce(0) { $0 + $1.progress }
        return min(100, max(0, sum / active.count))
    }

    public func openDownloadsSheet() {
        activeTransfersTab = .downloads
        showUploadSheet = true
    }

    public func openUploadsSheet() {
        activeTransfersTab = .uploads
        showUploadSheet = true
    }

    public var chatTarget: AlbumChatTarget? = nil

    public func openAlbumChat(album: AlbumSummary, attachedMedia: MediaItem? = nil) {
        // The chat page sits below modal sheets, so close any open sheet first
        activeSheet = nil
        chatTarget = AlbumChatTarget(album: album, media: attachedMedia)
    }

    /// Last loaded conversation per album, so reopening a chat shows messages instantly.
    @ObservationIgnored public var chatCache: [String: AlbumCommentsResponse] = [:]

    public func closeAlbumChat() {
        chatTarget = nil
        pendingChatEvents.removeAll()
    }

    public func openMediaFromChat(album: AlbumSummary, mediaId: String) {
        if selectedAlbumId == album.id, let idx = displayedItems.firstIndex(where: { $0.id == mediaId }) {
            customLightboxItems = nil
            lightboxIndex = idx
            return
        }
        openAlbum(album)
        Task {
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if let idx = displayedItems.firstIndex(where: { $0.id == mediaId }) {
                    customLightboxItems = nil
                    lightboxIndex = idx
                    return
                }
            }
        }
    }

    public func openAlbumChatById(_ albumId: String) {
        if let existing = albums.first(where: { $0.id == albumId }) ?? sharedAlbums.first(where: { $0.id == albumId }) {
            openAlbum(existing)
            openAlbumChat(album: existing)
            return
        }
        Task {
            await loadAlbums()
            if let found = albums.first(where: { $0.id == albumId }) ?? sharedAlbums.first(where: { $0.id == albumId }) {
                openAlbum(found)
                openAlbumChat(album: found)
            }
        }
    }

    // Real-time SSE event broadcast for open AlbumChatSheet + live notifications
    public var realtimeEventSequence: Int = 0
    public var latestRealtimeEvent: RealtimeServerEvent? = nil
    public var sseConnected: Bool = false
    @ObservationIgnored private var pendingChatEvents: [RealtimeServerEvent] = []

    /// Returns (and clears) chat events received since the last call.
    public func drainChatEvents() -> [RealtimeServerEvent] {
        let events = pendingChatEvents
        pendingChatEvents.removeAll()
        return events
    }

    public func sendTyping(albumId: String, typing: Bool) {
        Task { try? await container.api.sendTyping(albumId: albumId, typing: typing) }
    }
    @ObservationIgnored private var realtimeStreamTask: Task<Void, Never>? = nil
    @ObservationIgnored private var realtimeStreamGeneration: Int = 0
    @ObservationIgnored private var isAppActive: Bool = true
    @ObservationIgnored private var backgroundStreamTaskId: UIBackgroundTaskIdentifier = .invalid

    public func startRealtimeStream() {
        guard realtimeStreamTask == nil else { return }
        realtimeStreamGeneration &+= 1
        let generation = realtimeStreamGeneration
        realtimeStreamTask = Task { [weak self] in
            var backoffSec: UInt64 = 2
            while !Task.isCancelled {
                guard let self else { return }
                guard self.user != nil else { break }
                do {
                    self.container.diagnostics.log("SSE", "Connecting to /api/events/stream")
                    try await self.container.api.streamRealtimeEvents { [weak self] evt in
                        await MainActor.run { [weak self] in
                            self?.handleRealtimeEvent(evt)
                        }
                    }
                    if Task.isCancelled { break }
                    self.sseConnected = false
                    self.container.diagnostics.log("SSE", "Stream closed by server, reconnecting")
                    backoffSec = 2
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                } catch let err as ApiException where err.status == 404 || err.status == 401 {
                    self.sseConnected = false
                    self.container.diagnostics.log("SSE", "Stream stopped (HTTP \(err.status))")
                    break
                } catch {
                    if Task.isCancelled { break }
                    self.sseConnected = false
                    self.container.diagnostics.log("SSE", "Disconnected (\(error.localizedDescription)), retrying in \(backoffSec)s")
                    try? await Task.sleep(nanoseconds: backoffSec * 1_000_000_000)
                    backoffSec = min(backoffSec * 2, 30)
                }
            }
            // A newer stream may have been started after this one was cancelled; leave its state alone
            guard let self, self.realtimeStreamGeneration == generation else { return }
            self.sseConnected = false
            self.realtimeStreamTask = nil
        }
    }

    public func stopRealtimeStream() {
        realtimeStreamTask?.cancel()
        realtimeStreamTask = nil
        sseConnected = false
    }

    /// iOS suspends apps seconds after they leave the screen, and only Apple Push can wake them again.
    /// Keep the live connection for the short grace period iOS grants, so a reply arriving right after
    /// leaving Piks still produces a notification.
    private func keepRealtimeStreamBriefly() {
        endBackgroundStreamTask()
        guard realtimeStreamTask != nil else { return }
        backgroundStreamTaskId = UIApplication.shared.beginBackgroundTask(withName: "PiksLiveMessages") { [weak self] in
            MainActor.assumeIsolated {
                self?.stopRealtimeStream()
                self?.endBackgroundStreamTask()
            }
        }
        if backgroundStreamTaskId == .invalid {
            stopRealtimeStream()
        }
    }

    private func endBackgroundStreamTask() {
        guard backgroundStreamTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundStreamTaskId)
        backgroundStreamTaskId = .invalid
    }

    private func handleRealtimeEvent(_ event: RealtimeServerEvent) {
        switch event.type {
        case "connected":
            sseConnected = true
            container.diagnostics.log("SSE", "Connected live")
        case "comment_created", "comment_updated", "comment_deleted", "typing", "chat_receipt":
            sseConnected = true
            // Queue (not just "latest") so bursts of events are never coalesced away before the chat reads them
            if chatTarget != nil {
                pendingChatEvents.append(event)
                if pendingChatEvents.count > 200 { pendingChatEvents.removeFirst(pendingChatEvents.count - 200) }
            }
            latestRealtimeEvent = event
            realtimeEventSequence &+= 1
        case "notification":
            sseConnected = true
            if let notif = event.notification {
                if notif.type == "system_test" {
                    if PiksNotificationManager.shared.markSeenIfNew(notif.id) {
                        PiksNotificationManager.shared.notifyTest(message: notif.messagePreview)
                    }
                } else {
                    dispatchNotificationIfNeeded(notif)
                }
            }
        default:
            break
        }
    }

    /// True when the chat for this album is on screen right now (its messages need no banner).
    private func isViewingChat(albumId: String) -> Bool {
        guard isAppActive, let chat = chatTarget else { return false }
        return chat.album.id == albumId
    }

    private func dispatchNotificationIfNeeded(_ notif: AlbumActivityNotification) {
        guard let currentUser = user, !notif.isRead else { return }
        let viewingSameChat = isViewingChat(albumId: notif.albumId)
        if !viewingSameChat {
            unreadAlbumCommentCounts[notif.albumId, default: 0] += 1
        }
        guard !viewingSameChat, notif.actorUserId != currentUser.id else { return }
        guard !seenNotificationIds.contains(notif.id), !PiksNotificationManager.shared.hasSeen(notif.id) else { return }
        seenNotificationIds.insert(notif.id)
        PiksNotificationManager.shared.notifyAlbumComment(
            notificationId: notif.id,
            albumId: notif.albumId,
            albumName: notif.albumName,
            senderName: notif.actorDisplayName,
            messagePreview: notif.messagePreview,
            isReply: notif.type == "album_reply" || notif.type == "reply"
        ) { [weak self] delivered in
            if !delivered {
                Task { @MainActor [weak self] in
                    self?.seenNotificationIds.remove(notif.id)
                    self?.container.diagnostics.log("Notif", "OS notification blocked or not authorized")
                }
            }
        }
    }

    /// Settings → Message Notifications → Send test. Pushes a notification through the server's live
    /// connection; falls back to a local notification so permission problems are still visible.
    public func sendTestNotification() async -> String {
        let status = await PiksNotificationManager.shared.authorizationStatus()
        if status == .denied {
            return "Notifications are turned off for Piks. Turn them on in iOS Settings → Piks → Notifications."
        }
        do {
            let res = try await container.api.sendTestNotification()
            if sseConnected && res.liveConnections > 0 {
                return "Sent through the live connection — a Piks banner should appear within a second."
            }
            PiksNotificationManager.shared.notifyTest(
                message: "Local test only — this iPhone is not connected live to your server right now."
            )
            return "This iPhone is not connected live to the server, so messages may be delayed. "
                + "Check your connection and try again."
        } catch let err as ApiException where err.status == 404 {
            PiksNotificationManager.shared.notifyTest(message: "Local test notification from Piks")
            return "Your server is older than v0.1.11. Update it to test live delivery (a local test notification was shown)."
        } catch {
            PiksNotificationManager.shared.notifyTest(message: "Local test notification from Piks")
            return "Couldn't reach the server (\(error.localizedDescription)). A local test notification was shown."
        }
    }

    public func startNotificationPolling() {
        notificationsUnsupportedOnServer = false
        startRealtimeStream()
        guard notificationPollTask == nil else { return }
        notificationPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.user != nil && !self.notificationsUnsupportedOnServer {
                    await self.pollNotificationsOnce()
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    public func pollNotificationsOnce() async {
        guard let currentUser = user, !notificationsUnsupportedOnServer else { return }
        do {
            let resp = try await container.api.listNotifications(unreadOnly: true, limit: 30)
            var counts: [String: Int] = [:]
            for notif in resp.notifications where !notif.isRead {
                counts[notif.albumId, default: 0] += 1
                let viewingSameChat = isViewingChat(albumId: notif.albumId)
                if !viewingSameChat && notif.actorUserId != currentUser.id
                    && !seenNotificationIds.contains(notif.id)
                    && !PiksNotificationManager.shared.hasSeen(notif.id) {
                    seenNotificationIds.insert(notif.id)
                    PiksNotificationManager.shared.notifyAlbumComment(
                        notificationId: notif.id,
                        albumId: notif.albumId,
                        albumName: notif.albumName,
                        senderName: notif.actorDisplayName,
                        messagePreview: notif.messagePreview,
                        isReply: notif.type == "album_reply" || notif.type == "reply"
                    ) { [weak self] delivered in
                        if !delivered {
                            Task { @MainActor [weak self] in
                                self?.seenNotificationIds.remove(notif.id)
                            }
                        }
                    }
                }
            }
            unreadAlbumCommentCounts = counts
        } catch let err as ApiException where err.status == 404 {
            notificationsUnsupportedOnServer = true
        } catch {
            // Silent retry on next poll
        }
    }

    public func markAlbumCommentsRead(albumId: String) async {
        unreadAlbumCommentCounts.removeValue(forKey: albumId)
        guard !notificationsUnsupportedOnServer else { return }
        try? await container.api.markNotificationsRead(albumId: albumId)
    }

    public var pendingRecoveryKey: String? = nil
    private var pendingLegacyMigrationPassword: String? = nil

    public var isMandatoryVaultSetupActive: Bool {
        if pendingRecoveryKey != nil { return true }
        guard let u = user, u.requireEncryption else { return false }
        return vault.status == .notSetup
    }

    public func dismissPendingRecoveryKey() {
        pendingRecoveryKey = nil
    }

    // Convenience bridges backed by activeSheet
    public var showUploadSheet: Bool {
        get { if case .upload = activeSheet { return true }; return false }
        set { if newValue { activeSheet = .upload } else if showUploadSheet { activeSheet = nil } }
    }
    public var showVaultSetup: Bool {
        get { if case .vaultSetup = activeSheet { return true }; return false }
        set { if newValue { activeSheet = .vaultSetup } else if showVaultSetup { activeSheet = nil } }
    }
    public var showVaultUnlock: Bool {
        get { showVaultUnlockOverlay }
        set {
            if newValue {
                vaultUnlockError = nil
                vaultUnlockSubmitting = false
                vaultUnlockStage = nil
                showVaultUnlockOverlay = true
            } else {
                showVaultUnlockOverlay = false
            }
        }
    }
    public var showRotatePassphrase: Bool {
        get { if case .rotatePassphrase = activeSheet { return true }; return false }
        set { if newValue { activeSheet = .rotatePassphrase } else if showRotatePassphrase { activeSheet = nil } }
    }
    public var editingMedia: MediaItem? {
        get { if case .photoEditor(let item) = activeSheet { return item }; return nil }
        set { if let item = newValue { activeSheet = .photoEditor(item) } else if editingMedia != nil { activeSheet = nil } }
    }
    public var shareAlbumTarget: AlbumSummary? {
        get { if case .shareAlbum(let alb) = activeSheet { return alb }; return nil }
        set { if let alb = newValue { activeSheet = .shareAlbum(alb) } else if shareAlbumTarget != nil { activeSheet = nil } }
    }
    public var albumPickerTargetIds: [String]? {
        get { if case .albumPicker(let ids) = activeSheet { return ids }; return nil }
        set { if let ids = newValue { activeSheet = .albumPicker(ids) } else if albumPickerTargetIds != nil { activeSheet = nil } }
    }
    public var passwordPrompt: PasswordPromptRequest? {
        get { if case .passwordConfirm(let req) = activeSheet { return req }; return nil }
        set { if let req = newValue { activeSheet = .passwordConfirm(req) } else if passwordPrompt != nil { activeSheet = nil } }
    }

    /// Dismisses the currently presented sheet (if any) and presents `next` cleanly in `onDismiss`
    /// so SwiftUI/UIKit never drops the replacement sheet during a same-tick transition.
    public func presentSheetAfterDismiss(_ next: ActiveAppSheet) {
        if activeSheet == nil {
            activeSheet = next
        } else {
            pendingSheetAfterDismiss = next
            activeSheet = nil
        }
    }

    public func flushPendingSheetAfterDismiss() {
        guard activeSheet == nil, let next = pendingSheetAfterDismiss else { return }
        pendingSheetAfterDismiss = nil
        activeSheet = next
    }

    // Memories & Places
    public var memories: [MemoryYearGroup] = []
    public var placesItems: [MediaItem] = []
    public var placesLoading = false

    // Password Confirmation
    public var passwordPromptError: String? = nil
    public var passwordPromptSubmitting = false

    // Upload Queue, Smart Albums, On Device folder albums & Backup
    public var photosTab: PhotosSourceTab = .piksCloud
    public var activeSmartAlbum: SmartAlbumKind? = nil
    public var recentlyUploadedCover: MediaItem? = nil
    public var recentlyUploadedCount: Int = 0
    public var favoritesCover: MediaItem? = nil
    public var favoritesCount: Int = 0
    public var uploadQueue: [UploadTaskEntity] = []
    public var pendingUploadCount: Int = 0
    public var backedUpCount: Int = 0
    public var backedUpLocalIds: Set<String> = []
    public var activeUploadLocalIds: Set<String> = []
    public var savedBackupFolders: [BackupFolderEntity] = []
    public var deviceFolders: [DeviceMediaFolder] = []
    public var onDeviceFolderAssetIds: [String: Set<String>] = [:]
    public var selectedOnDeviceFolder: DeviceMediaFolder? = nil
    public var onDeviceFolderItems: [ScannedDeviceAsset] = []
    public var loadingOnDeviceFolderItems = false
    public var loadingFolders = false
    public var localCleanupScan = LocalCleanupScanResult()
    public var scanningLocalCleanup = false
    public var localCleanupProgress: LocalCleanupProgress? = nil
    public var localCleanupSummary: LocalCleanupSummary? = nil
    public var uploadingAvatar = false
    public var cacheStats = MediaCacheStats()

    // Admin
    public var adminOverview: AdminOverview? = nil
    public var adminUsers: [AdminUserSummary] = []
    public var adminStorage: StorageHealthInfo? = nil
    public var adminSettings: SystemSettings? = nil
    public var adminLoading = false

    // Cross-tab Settings modal trigger (e.g., Library -> People -> Tune grouping)
    public var openSettingsNonce: Int = 0
    public var pendingOpenSmartSearchSheet: Bool = false

    public func requestOpenPeopleGroupingSettings() {
        pendingOpenSmartSearchSheet = true
        openSettingsNonce += 1
    }

    public func regroupPeopleNow(preserveNamed: Bool = true) {
        var seen = Set<String>()
        var all: [MediaItem] = []
        for item in items + placesItems {
            if seen.insert(item.id).inserted { all.append(item) }
        }
        guard !all.isEmpty else {
            showToast("Open Photos first so your library is loaded")
            return
        }
        container.faceClustering.scanLibrary(items: all, forceRescan: true, preserveNamed: preserveNamed)
        showToast(
            preserveNamed
                ? "Re-grouping unnamed faces while keeping your named people…"
                : "Starting fresh and re-detecting all faces…"
        )
    }

    public var namedPeople: [PersonCluster] {
        container.faceClustering.people.filter { !$0.name.isEmpty }
    }

    public var matchingPeople: [PersonCluster] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return namedPeople.filter { $0.name.lowercased().contains(q) }
    }

    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let monitorQueue = DispatchQueue(label: "com.piks.ios.vm.net")
    @ObservationIgnored private var emptyTrashPollTask: Task<Void, Never>? = nil
    @ObservationIgnored private var searchDebounceTask: Task<Void, Never>? = nil
    @ObservationIgnored private var toastSeq: Int64 = 0
    @ObservationIgnored private var pendingSheetAfterDismiss: ActiveAppSheet? = nil
    @ObservationIgnored public var pendingEnableBiometricVault = false
    @ObservationIgnored public var pendingEnableAppLockVaultLink = false

    public var settings: SettingsStore { container.settingsStore }
    public var vault: VaultManager { container.vaultManager }

    public var activeFilterCount: Int {
        (typeFilter != "all" ? 1 : 0) +
        (encFilter != "all" ? 1 : 0) +
        (!dateFrom.isEmpty || !dateTo.isEmpty ? 1 : 0)
    }

    public var matchingAlbums: [AlbumSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty, selectedAlbumId == nil else { return [] }
        return (albums + sharedAlbums).filter {
            $0.name.lowercased().contains(q) || $0.description.lowercased().contains(q)
        }
    }

    /// Applies client-side filtering across unlocked encrypted items (filenames, cameras, lenses, tags, places)
    /// and merges on-device Smart Search (MobileCLIP-S0 + Apple Vision OCR) hits when a search query is active.
    public var displayedItems: [MediaItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        // Reference metaVersion so SwiftUI re-evaluates when batch decryption completes
        _ = vault.metaVersion

        let hitScoreById = Dictionary(uniqueKeysWithValues: smartSearchHits.map { ($0.mediaId, $0.score) })
        let matchedPersonMediaIds = Set(matchingPeople.flatMap(\.mediaIds))

        let standardMatches: [MediaItem] = items.filter { item in
            if matchedPersonMediaIds.contains(item.id) { return true }
            if hitScoreById[item.id] != nil { return true }
            if !item.isEncrypted { return true }
            guard vault.isUnlocked(), let meta = vault.getCachedMetadata(mediaId: item.id) else {
                return !vault.isUnlocked()
            }
            if meta.filename.lowercased().contains(q) { return true }
            if meta.tags.contains(where: { $0.lowercased().contains(q) }) { return true }
            if let desc = meta.description, desc.lowercased().contains(q) { return true }
            if let exif = meta.exif {
                if exif.cameraMake?.lowercased().contains(q) == true { return true }
                if exif.cameraModel?.lowercased().contains(q) == true { return true }
                if exif.lensModel?.lowercased().contains(q) == true { return true }
                if let place = container.placeNameResolver.cachedLabel(lat: exif.latitude, lng: exif.longitude),
                   place.lowercased().contains(q) { return true }
            }
            if let aids = item.albumIds {
                let allAlbs = albums + sharedAlbums
                if aids.contains(where: { aid in allAlbs.first(where: { $0.id == aid })?.name.lowercased().contains(q) == true }) {
                    return true
                }
            }
            return false
        }

        guard !smartSearchHits.isEmpty || !matchedPersonMediaIds.isEmpty else { return standardMatches }

        var merged: [MediaItem] = []
        var seen = Set<String>()
        var pool: [String: MediaItem] = [:]
        for p in placesItems { pool[p.id] = p }
        for it in items { pool[it.id] = it }

        // Named People matches first so searching a person's name always surfaces all their photos
        if !matchedPersonMediaIds.isEmpty {
            for person in matchingPeople {
                for mid in person.mediaIds {
                    if let found = pool[mid] ?? smartSearchItemCache[mid],
                       seen.insert(found.id).inserted,
                       matchesActiveSectionAndFilters(found) {
                        merged.append(found)
                    }
                }
            }
        }

        // Smart Search hits ranked by similarity/OCR relevance next
        for hit in smartSearchHits {
            if let found = pool[hit.mediaId] ?? smartSearchItemCache[hit.mediaId],
               seen.insert(found.id).inserted {
                if matchesActiveSectionAndFilters(found) {
                    merged.append(found)
                }
            }
        }
        // Append any traditional filename/tag/EXIF matches not already included
        for item in standardMatches where seen.insert(item.id).inserted {
            merged.append(item)
        }
        return merged
    }

    private func matchesActiveSectionAndFilters(_ item: MediaItem) -> Bool {
        if typeFilter == "photo" && item.isVideo { return false }
        if typeFilter == "video" && !item.isVideo { return false }
        if encFilter == "true" && !item.isEncrypted { return false }
        if encFilter == "false" && item.isEncrypted { return false }
        if section == .favorites || (section == .albums && activeSmartAlbum == .favorites) {
            if !item.isFavorite { return false }
        }
        if section == .albums, activeSmartAlbum == nil, let aid = selectedAlbumId {
            if item.albumIds?.contains(aid) != true { return false }
        }
        return true
    }

    public var offlineBannerState: String {
        if !isOnline { return "offline" }
        if serverUnreachable { return "unreachable" }
        return "online"
    }

    public var selectedAlbum: AlbumSummary? {
        guard let aid = selectedAlbumId else { return nil }
        return albums.first(where: { $0.id == aid }) ?? sharedAlbums.first(where: { $0.id == aid })
    }

    public var topTags: [String] {
        var counts: [String: Int] = [:]
        for item in items {
            let itemTags = item.isEncrypted ? (vault.getCachedMetadata(mediaId: item.id)?.tags ?? item.tags) : item.tags
            for t in itemTags where !t.isEmpty {
                counts[t, default: 0] += 1
            }
        }
        return counts.sorted { $0.value > $1.value }.prefix(12).map(\.key)
    }

    public var sortedAlbums: [AlbumSummary] {
        sortAlbums(albums)
    }

    public var sortedSharedAlbums: [AlbumSummary] {
        sortAlbums(sharedAlbums)
    }

    public var backupDiagnosticBanner: BackupDiagnosticBanner? {
        let pausedVault = uploadQueue.filter { $0.status == UploadTaskStatus.pausedVaultLocked }.count
        let failed = uploadQueue.filter { $0.status == UploadTaskStatus.failed }.count
        let enabledFolders = savedBackupFolders.filter(\.enabled).count
        return container.backupCoordinator.evaluateDiagnosticBanner(
            pendingCount: pendingUploadCount,
            pausedVaultCount: pausedVault,
            failedCount: failed,
            enabledFolderCount: enabledFolders
        )
    }

    public init(container: AppContainer) {
        self.container = container
        self.serverUrl = container.settingsStore.serverUrl
        self.isAppLocked = container.settingsStore.appLockSettings.enabled && container.appLockManager.hasPin()

        container.database.onChange = { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshLocalDbSnapshots()
            }
        }
        container.onUploadCompletedRefresh = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshMediaAndProfileAfterUpload()
            }
        }
        container.smartSearch.onModelReady = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.settings.smartSearchEnabled, self.user != nil else { return }
                self.indexSmartSearchNow(showToastMessage: false)
            }
        }
        billing.onVerifiedJWS = { [weak self] jws in
            guard let self else { return }
            let resp = try await self.container.api.verifyApplePurchase(signedTransaction: jws)
            await MainActor.run {
                if let updatedUser = resp.user {
                    self.user = updatedUser
                    self.settings.saveCachedUserProfile(updatedUser, serverUrl: self.settings.serverUrl)
                }
            }
        }

        startConnectivityMonitoring()
        refreshLocalDbSnapshots()
        refreshCacheStats()
    }

    // MARK: - Boot & Lifecycle

    public func boot() async {
        booting = true
        defer { booting = false }

        let savedUrl = settings.serverUrl
        serverUrl = savedUrl
        if savedUrl.isEmpty {
            serverConnected = false
            return
        }

        let hasCookie = container.cookieStore.hasSessionCookie()

        do {
            _ = try await container.api.getHealth(overrideBaseUrl: savedUrl)
            serverConnected = true
            serverUnreachable = false
            setupStatus = try? await container.api.getSetupStatus(overrideBaseUrl: savedUrl)
            if hasCookie {
                let me = try await container.api.me()
                await onAuthenticated(me)
            }
        } catch let err as ApiException where err.status == 401 {
            serverConnected = true
            container.cookieStore.clear()
            settings.saveCachedUserProfile(nil, serverUrl: savedUrl)
            user = nil
        } catch {
            // Cold-starting offline with a valid saved session cookie: restore the cached user profile
            // so the user enters the app shell with the offline banner instead of being kicked to AuthScreen.
            if hasCookie, let cachedUser = settings.loadCachedUserProfile(forServerUrl: savedUrl) {
                serverConnected = true
                serverUnreachable = true
                applyOfflineSession(cachedUser)
                container.diagnostics.log("Boot", "Offline cold start — restored cached profile for @\(cachedUser.username)")
            } else {
                serverConnected = false
                serverError = error.localizedDescription
                container.diagnostics.log("Boot", "Server connect error: \(error.localizedDescription)")
            }
        }
    }

    private func applyOfflineSession(_ cachedUser: UserProfile) {
        user = cachedUser
        showInitialSetupWizard = false
        vault.applyOfflineFallback(hasVault: cachedUser.hasVault, autoLockMins: cachedUser.autoLockMinutes)
        if settings.backupSettings.autoBackupEnabled {
            container.mediaScanner.startObserving()
        }
        checkIncomingSharedInbox()
    }

    public func onAppForegrounded() {
        isAppActive = true
        endBackgroundStreamTask()
        let lockCfg = settings.appLockSettings
        let appLockActive = lockCfg.enabled && container.appLockManager.hasPin()
        // App Lock is strictly governed by the user's configured App Lock timer (never by legacy Vault auto-lock)
        if appLockActive && !isAppLocked && container.appLockManager.shouldLockOnForeground(timeoutSeconds: lockCfg.timeoutSeconds) {
            vault.lockVault()
            isAppLocked = true
        }
        if !appLockActive && vault.checkAutoLockExpiration() {
            refreshCacheStats()
            if vault.hasPersistedDeviceVaultKey() {
                if vault.unlockFromAppLockLink() {
                    onVaultUnlocked()
                }
            } else {
                showToast("Vault auto-locked")
            }
        }
        if settings.backupSettings.autoBackupEnabled && user != nil {
            container.mediaScanner.startObserving()
            Task.detached(priority: .utility) { [container] in
                _ = container.backupCoordinator.scanAndEnqueueAutoBackup(triggerUpload: true)
            }
        }
        refreshLocalDbSnapshots()
        checkIncomingSharedInbox()
        if user != nil {
            if container.database.getPendingCount() > 0 {
                container.backupCoordinator.triggerQueueProcessing(force: true)
            }
            Task { await checkActiveEmptyTrashJob() }
            startNotificationPolling()
            Task { await pollNotificationsOnce() }
        }
    }

    public func onAppBackgrounded() {
        isAppActive = false
        keepRealtimeStreamBriefly()
        // Never stamp a background timer if the app is already locked (or while a biometric prompt is open)
        if !isAppLocked {
            container.appLockManager.onAppBackgrounded()
        }
        container.backupCoordinator.extendExecutionOnAppBackground()
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == PiksCoreInfo.urlScheme else { return }
        switch url.host?.lowercased() {
        case "upload-queue", "share", "share-pasteboard":
            refreshLocalDbSnapshots()
            checkIncomingSharedInbox()
            if user != nil && container.database.getPendingCount() > 0 {
                container.backupCoordinator.triggerQueueProcessing(force: true)
            }
            if user != nil && !showInitialSetupWizard {
                activeTransfersTab = .uploads
                showUploadSheet = true
            }
        case "downloads":
            if user != nil && !showInitialSetupWizard {
                activeTransfersTab = .downloads
                showUploadSheet = true
            }
        case "vault-unlock":
            if user != nil {
                showVaultUnlock = true
            }
        default:
            break
        }
    }

    private func localFallbackSharedInboxDir() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("PiksLocalSharedInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func localFallbackSharedQueuedDir() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = caches.appendingPathComponent("PiksLocalSharedQueued", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Consumes local-only pasteboard handoff staged by the Share Extension when
    /// no App Group entitlement is available (e.g. sideloaded / free Apple ID builds).
    /// Supports both streaming 4 MiB chunked multi-video transfers and small atomic envelopes.
    private nonisolated static func importPasteboardSharedItems(into inboxDir: URL) -> Bool {
        let pb = UIPasteboard.general
        var importedAny = false

        if pb.contains(pasteboardTypes: [PiksCoreInfo.sharedPasteboardChunkManifestType]),
           let manifestData = pb.data(forPasteboardType: PiksCoreInfo.sharedPasteboardChunkManifestType),
           let manifest = try? JSONDecoder().decode(SharedPasteboardChunkManifest.self, from: manifestData) {
            let itemCount = pb.numberOfItems
            let decoder = JSONDecoder()
            var indexLookup: [String: Int] = [:]
            for idx in 0..<itemCount {
                autoreleasepool {
                    let set = IndexSet(integer: idx)
                    guard let metaData = pb.data(forPasteboardType: PiksCoreInfo.sharedPasteboardChunkMetaType, inItemSet: set)?.first,
                          let meta = try? decoder.decode(SharedPasteboardChunkMeta.self, from: metaData),
                          meta.transferId == manifest.transferId else {
                        return
                    }
                    indexLookup["\(meta.fileIndex):\(meta.chunkIndex)"] = idx
                }
            }
            let written = SharedPasteboardChunker.reassembleToDirectory(
                manifest: manifest,
                inboxDir: inboxDir
            ) { fileIndex, chunkIndex in
                guard let pbIdx = indexLookup["\(fileIndex):\(chunkIndex)"] else { return nil }
                return pb.data(
                    forPasteboardType: PiksCoreInfo.sharedPasteboardChunkDataType,
                    inItemSet: IndexSet(integer: pbIdx)
                )?.first
            }
            if !written.isEmpty {
                importedAny = true
            }
        } else if pb.contains(pasteboardTypes: [PiksCoreInfo.sharedPasteboardBundleType]),
                  let raw = pb.data(forPasteboardType: PiksCoreInfo.sharedPasteboardBundleType),
                  let envelope = try? PropertyListDecoder().decode(SharedPasteboardEnvelope.self, from: raw) {
            for f in envelope.files where !f.data.isEmpty {
                let fallbackExt = (f.mediaType == "video") ? "mp4" : "jpg"
                let cleanName = f.filename.trimmingCharacters(in: .whitespacesAndNewlines)
                let baseName = cleanName.isEmpty ? "shared_\(Int(Date().timeIntervalSince1970)).\(fallbackExt)" : cleanName
                var dest = inboxDir.appendingPathComponent(baseName)
                if FileManager.default.fileExists(atPath: dest.path) {
                    let ext = dest.pathExtension.isEmpty ? fallbackExt : dest.pathExtension
                    let stem = (baseName as NSString).deletingPathExtension
                    dest = inboxDir.appendingPathComponent("\(stem)_\(UUID().uuidString.prefix(6)).\(ext)")
                }
                if (try? f.data.write(to: dest, options: .atomic)) != nil {
                    importedAny = true
                }
            }
        } else if pb.contains(pasteboardTypes: [PiksCoreInfo.sharedPasteboardMetaType]) {
            let count = pb.numberOfItems
            for idx in 0..<count {
                autoreleasepool {
                    let set = IndexSet(integer: idx)
                    guard let metaData = pb.data(forPasteboardType: PiksCoreInfo.sharedPasteboardMetaType, inItemSet: set)?.first,
                          let blobData = pb.data(forPasteboardType: PiksCoreInfo.sharedPasteboardBlobType, inItemSet: set)?.first,
                          let meta = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any] else {
                        return
                    }
                    let rawName = (meta["filename"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fallbackExt = ((meta["mediaType"] as? String) == "video") ? "mp4" : "jpg"
                    let baseName = (rawName?.isEmpty == false ? rawName! : "shared_\(Int(Date().timeIntervalSince1970)).\(fallbackExt)")
                    var dest = inboxDir.appendingPathComponent(baseName)
                    if FileManager.default.fileExists(atPath: dest.path) {
                        let ext = dest.pathExtension.isEmpty ? fallbackExt : dest.pathExtension
                        let stem = (baseName as NSString).deletingPathExtension
                        dest = inboxDir.appendingPathComponent("\(stem)_\(UUID().uuidString.prefix(6)).\(ext)")
                    }
                    if (try? blobData.write(to: dest, options: .atomic)) != nil {
                        importedAny = true
                    }
                }
            }
        }

        if importedAny {
            pb.items = []
        }
        return importedAny
    }

    public func checkIncomingSharedInbox() {
        let pb = UIPasteboard.general
        let hasPasteboardPayload = pb.contains(pasteboardTypes: [
            PiksCoreInfo.sharedPasteboardChunkManifestType,
            PiksCoreInfo.sharedPasteboardBundleType,
            PiksCoreInfo.sharedPasteboardMetaType,
        ])

        if hasPasteboardPayload && sharedInboxImportTask == nil {
            let inboxDir = localFallbackSharedInboxDir()
            importingSharedInbox = true
            sharedInboxImportTask = Task { [weak self] in
                _ = await Task.detached(priority: .userInitiated) {
                    Self.importPasteboardSharedItems(into: inboxDir)
                }.value
                guard let self else { return }
                self.importingSharedInbox = false
                self.sharedInboxImportTask = nil
                self.scanSharedInboxDirectories()
            }
        }
        scanSharedInboxDirectories()
    }

    private func scanSharedInboxDirectories() {
        var inboxDirs: [URL] = []
        if let groupURL = PiksCoreInfo.resolveSharedContainerURL() {
            inboxDirs.append(groupURL.appendingPathComponent("SharedInbox", isDirectory: true))
        }
        inboxDirs.append(localFallbackSharedInboxDir())

        var foundFiles: [URL] = []
        var parsedOpts: StagedShareOptions? = nil
        let trackedPaths = container.database.getTrackedLocalFilePaths()

        for inbox in inboxDirs {
            guard let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil), !files.isEmpty else {
                continue
            }
            let prefsURL = inbox.appendingPathComponent("piks_share_prefs.json")
            if parsedOpts == nil,
               let data = try? Data(contentsOf: prefsURL),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                parsedOpts = StagedShareOptions(
                    encrypt: (dict["encrypt"] as? Bool) ?? false,
                    uploadQuality: UploadQuality(rawValue: (dict["uploadQuality"] as? String) ?? "") ?? settings.backupSettings.uploadQuality,
                    storageSaverTarget: StorageSaverTarget(rawValue: (dict["storageSaverTarget"] as? String) ?? "") ?? settings.backupSettings.storageSaverTarget,
                    albumId: (dict["albumId"] as? String) ?? ""
                )
            }

            let mediaFiles = files.filter { url in
                let name = url.lastPathComponent
                guard !name.hasPrefix("."), !name.hasSuffix(".part"), name != "piks_share_prefs.json" else { return false }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return false }
                let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
                return !trackedPaths.contains(canonical)
            }
            foundFiles.append(contentsOf: mediaFiles)
        }

        pendingSharedOptions = parsedOpts
        pendingSharedFileURLs = foundFiles.sorted { $0.lastPathComponent < $1.lastPathComponent }

        if (!pendingSharedFileURLs.isEmpty || importingSharedInbox) && user != nil && !showInitialSetupWizard {
            activeTransfersTab = .uploads
            showUploadSheet = true
        }
    }

    public func confirmSharedInboxUpload(
        encrypt: Bool,
        uploadQuality: UploadQuality,
        storageSaverTarget: StorageSaverTarget,
        albumId: String?
    ) {
        let files = pendingSharedFileURLs
        guard !files.isEmpty else { return }

        // Move confirmed files out of SharedInbox (App Group or local fallback) into SharedQueued
        let queuedDir: URL = {
            if let groupURL = PiksCoreInfo.resolveSharedContainerURL() {
                let d = groupURL.appendingPathComponent("SharedQueued", isDirectory: true)
                try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                return d
            }
            return localFallbackSharedQueuedDir()
        }()

        var queuedURLs: [URL] = []
        for src in files {
            var dest = queuedDir.appendingPathComponent(src.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                let ext = src.pathExtension
                let base = (src.lastPathComponent as NSString).deletingPathExtension
                dest = queuedDir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
            }
            if (try? FileManager.default.moveItem(at: src, to: dest)) != nil {
                queuedURLs.append(dest)
            } else {
                queuedURLs.append(src)
            }
        }
        if let groupURL = PiksCoreInfo.resolveSharedContainerURL() {
            try? FileManager.default.removeItem(
                at: groupURL.appendingPathComponent("SharedInbox", isDirectory: true).appendingPathComponent("piks_share_prefs.json")
            )
        }
        try? FileManager.default.removeItem(
            at: localFallbackSharedInboxDir().appendingPathComponent("piks_share_prefs.json")
        )

        pendingSharedFileURLs = []
        pendingSharedOptions = nil
        PiksNotificationManager.shared.requestAuthorizationIfNeeded()
        enqueueLocalFiles(
            urls: queuedURLs,
            encrypt: encrypt,
            uploadQuality: uploadQuality,
            storageSaverTarget: storageSaverTarget,
            albumId: albumId,
            origin: UploadOrigin.share
        )
    }

    public func discardIncomingSharedFiles() {
        let trackedPaths = container.database.getTrackedLocalFilePaths()
        for url in pendingSharedFileURLs {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL.path
            if !trackedPaths.contains(canonical) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let groupURL = PiksCoreInfo.resolveSharedContainerURL() {
            try? FileManager.default.removeItem(
                at: groupURL.appendingPathComponent("SharedInbox", isDirectory: true).appendingPathComponent("piks_share_prefs.json")
            )
        }
        try? FileManager.default.removeItem(
            at: localFallbackSharedInboxDir().appendingPathComponent("piks_share_prefs.json")
        )
        pendingSharedFileURLs = []
        pendingSharedOptions = nil
    }

    // MARK: - Auth & Server Connection

    public func connectServer(_ rawUrl: String) async {
        let normalized = SettingsStore.normalizeServerUrl(rawUrl)
        guard !normalized.isEmpty else {
            serverConnected = false
            lastCheckedServerUrl = ""
            serverCheckLatencyMs = nil
            serverError = "Enter a valid server URL (e.g. https://photos.example.com)"
            return
        }
        serverConnecting = true
        serverError = nil
        serverCheckLatencyMs = nil
        defer { serverConnecting = false }

        let startTime = ContinuousClock.now
        do {
            _ = try await container.api.getHealth(overrideBaseUrl: normalized)
            let status = try await container.api.getSetupStatus(overrideBaseUrl: normalized)
            let elapsed = startTime.duration(to: ContinuousClock.now)
            let ms = max(1, Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
            settings.setServerUrl(normalized)
            serverUrl = normalized
            serverConnected = true
            serverUnreachable = false
            lastCheckedServerUrl = normalized
            serverCheckLatencyMs = ms
            setupStatus = status
            container.diagnostics.log("Auth", "Connected to \(PiksCoreInfo.displayServerLabel(for: normalized)) in \(ms)ms")
        } catch {
            serverConnected = false
            lastCheckedServerUrl = normalized
            serverCheckLatencyMs = nil
            if PiksCoreInfo.isCloudServerURL(normalized) {
                serverError = "Couldn't reach Piks Cloud right now. Check your connection and try again."
            } else {
                let nsErr = error as NSError
                if nsErr.domain == NSURLErrorDomain {
                    switch nsErr.code {
                    case NSURLErrorTimedOut:
                        serverError = "Connection timed out reaching \(normalized). Check the URL, port, and firewall."
                    case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                        serverError = "Could not find host for \(normalized). Check the domain name or IP address."
                    case NSURLErrorCannotConnectToHost:
                        serverError = "Connection refused by \(normalized). Make sure your Piks server is running."
                    case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate:
                        serverError = "SSL/TLS error connecting to \(normalized). Check your HTTPS certificate or try http:// on LAN."
                    default:
                        serverError = "Could not reach \(normalized): \(error.localizedDescription)"
                    }
                } else {
                    serverError = "Could not reach Piks server: \(error.localizedDescription)"
                }
            }
        }
    }

    public func signInWithGoogle(serverUrl rawUrl: String? = nil) async {
        authSubmitting = true
        authError = nil
        defer { authSubmitting = false }
        let targetUrl = SettingsStore.normalizeServerUrl(rawUrl ?? PiksCoreInfo.defaultCloudURL)
        guard !targetUrl.isEmpty else {
            authError = "Enter a valid server URL first."
            return
        }
        let clientID = await MainActor.run {
            GoogleOAuthSession.resolveIOSClientID(serverProvided: setupStatus?.googleIosClientId)
        }
        guard !clientID.isEmpty else {
            authError = "Google Sign-In is not configured on this server yet (missing GOOGLE_IOS_CLIENT_ID)."
            return
        }
        container.appLockManager.suppressNextLockOnce()
        do {
            let idToken = try await googleOAuth.signIn(clientID: clientID)
            if targetUrl != serverUrl || !serverConnected {
                settings.setServerUrl(targetUrl)
                serverUrl = targetUrl
            }
            let resp = try await container.api.oauthGoogle(idToken: idToken, displayName: nil)
            serverConnected = true
            await onAuthenticated(resp.user)
        } catch let oauthErr as PiksOAuthError {
            if case .cancelled = oauthErr { return }
            authError = oauthErr.localizedDescription
        } catch {
            authError = error.localizedDescription
        }
    }

    public func signInWithApple(
        serverUrl rawUrl: String? = nil,
        idToken: String,
        nonce: String?,
        displayName: String?
    ) async {
        authSubmitting = true
        authError = nil
        defer { authSubmitting = false }
        let targetUrl = SettingsStore.normalizeServerUrl(rawUrl ?? PiksCoreInfo.defaultCloudURL)
        guard !targetUrl.isEmpty else {
            authError = "Unable to resolve Piks Cloud endpoint"
            return
        }
        if targetUrl != serverUrl || !serverConnected {
            settings.setServerUrl(targetUrl)
            serverUrl = targetUrl
        }
        do {
            let resp = try await container.api.oauthApple(
                idToken: idToken,
                nonce: nonce,
                displayName: displayName
            )
            serverConnected = true
            await onAuthenticated(resp.user)
        } catch {
            authError = error.localizedDescription
        }
    }

    public func disconnectServer() {
        serverConnected = false
        setupStatus = nil
        authError = nil
        serverError = nil
    }

    public func login(serverUrl rawUrl: String? = nil, username: String, password: String) async {
        authSubmitting = true
        authError = nil
        defer { authSubmitting = false }
        if let rawUrl {
            let normalized = SettingsStore.normalizeServerUrl(rawUrl)
            guard !normalized.isEmpty else {
                authError = "Enter your Piks server URL"
                return
            }
            if normalized != serverUrl || !serverConnected {
                settings.setServerUrl(normalized)
                serverUrl = normalized
            }
        }
        do {
            let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
            let params = try? await container.api.getLoginParams(username: cleanUsername)

            if let params, params.authKeyVersion == 1, let saltB64 = params.authKdfSaltB64, !saltB64.isEmpty {
                let salt = try PiksCryptoEngine.fromBase64(saltB64)
                var derived = try await Task.detached(priority: .userInitiated) {
                    try PiksCryptoEngine.deriveSplitKeys(password: password, salt: salt, params: params.kdfParams)
                }.value
                defer { derived.wipe() }

                let profile = try await container.api.login(username: cleanUsername, password: derived.authKeyB64)
                if let bundle = try? await container.api.getVaultKeyBundle() {
                    let kek = derived.vaultKek
                    let unwrappedMk = try? await Task.detached(priority: .userInitiated) {
                        try PiksCryptoEngine.unwrapMasterKeyWithKek(bundle: bundle, vaultKek: kek)
                    }.value
                    if let mk = unwrappedMk {
                        await vault.unlockWithDerivedMasterKey(mk, bundle: bundle)
                    }
                }
                serverConnected = true
                await onAuthenticated(profile)
            } else {
                // Legacy v0 login -> seamless auto-migration to Split-Key v1
                var profile = try await container.api.login(username: cleanUsername, password: password)
                pendingLegacyMigrationPassword = nil

                if profile.hasPassword && profile.authKeyVersion == 0 {
                    if !profile.hasVault {
                        do {
                            let newSalt = PiksCryptoEngine.randomBytes(16)
                            var derived = try await Task.detached(priority: .userInitiated) {
                                try PiksCryptoEngine.deriveSplitKeys(password: password, salt: newSalt)
                            }.value
                            defer { derived.wipe() }
                            let kek = derived.vaultKek
                            let created = try await Task.detached(priority: .userInitiated) {
                                try PiksCryptoEngine.createVaultBundleWithKek(vaultKek: kek, kdfSalt: newSalt)
                            }.value
                            profile = try await container.api.migrateSplitKey(
                                currentPassword: password,
                                newPassword: derived.authKeyB64,
                                authKdfSaltB64: PiksCryptoEngine.toBase64(newSalt),
                                vaultSetup: created.setupPayload
                            )
                            await vault.unlockWithDerivedMasterKey(created.masterKey)
                            pendingRecoveryKey = created.recoveryKeyText
                        } catch {
                            // Non-fatal: login still succeeds and retries next login
                        }
                    } else if let bundle = try? await container.api.getVaultKeyBundle() {
                        let unwrappedMk = try? await Task.detached(priority: .userInitiated) {
                            try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: bundle, passphrase: password)
                        }.value
                        if let mk = unwrappedMk {
                            do {
                                let newSalt = PiksCryptoEngine.randomBytes(16)
                                var derived = try await Task.detached(priority: .userInitiated) {
                                    try PiksCryptoEngine.deriveSplitKeys(password: password, salt: newSalt)
                                }.value
                                defer { derived.wipe() }
                                let kek = derived.vaultKek
                                let rotate = try await Task.detached(priority: .userInitiated) {
                                    try PiksCryptoEngine.rewrapMasterKeyWithKek(masterKey: mk, vaultKek: kek, kdfSalt: newSalt)
                                }.value
                                profile = try await container.api.migrateSplitKey(
                                    currentPassword: password,
                                    newPassword: derived.authKeyB64,
                                    authKdfSaltB64: PiksCryptoEngine.toBase64(newSalt),
                                    vaultRotate: rotate
                                )
                                await vault.unlockWithDerivedMasterKey(mk)
                            } catch {
                                // Non-fatal
                            }
                        } else {
                            // Existing Vault used a separate passphrase: finish migration once unlocked
                            pendingLegacyMigrationPassword = password
                        }
                    }
                }

                serverConnected = true
                await onAuthenticated(profile)
            }
        } catch {
            authError = error.localizedDescription
        }
    }

    public func register(serverUrl rawUrl: String? = nil, username: String, displayName: String, password: String) async {
        authSubmitting = true
        authError = nil
        defer { authSubmitting = false }
        if let rawUrl {
            let normalized = SettingsStore.normalizeServerUrl(rawUrl)
            guard !normalized.isEmpty else {
                authError = "Enter your Piks server URL"
                return
            }
            if normalized != serverUrl || !serverConnected {
                settings.setServerUrl(normalized)
                serverUrl = normalized
            }
        }
        do {
            let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let salt = PiksCryptoEngine.randomBytes(16)
            var derived = try await Task.detached(priority: .userInitiated) {
                try PiksCryptoEngine.deriveSplitKeys(password: password, salt: salt)
            }.value
            defer { derived.wipe() }
            let kek = derived.vaultKek
            let created = try await Task.detached(priority: .userInitiated) {
                try PiksCryptoEngine.createVaultBundleWithKek(vaultKek: kek, kdfSalt: salt)
            }.value

            let profile = try await container.api.register(
                username: cleanUsername,
                displayName: cleanDisplayName,
                password: derived.authKeyB64,
                authKeyVersion: 1,
                authKdfSaltB64: PiksCryptoEngine.toBase64(salt),
                vaultSetup: created.setupPayload
            )
            await vault.unlockWithDerivedMasterKey(created.masterKey)
            pendingRecoveryKey = created.recoveryKeyText
            serverConnected = true
            await onAuthenticated(profile)
        } catch {
            authError = error.localizedDescription
        }
    }

    public func logout() async {
        try? await container.api.logout()
        container.cookieStore.clear()
        settings.saveCachedUserProfile(nil, serverUrl: settings.serverUrl)
        container.vaultManager.resetOnLogout()
        container.backupCoordinator.cancelActiveUploads()
        container.smartSearch.stopIndexing()
        container.faceClustering.clearAll(alsoClearServer: false)
        container.database.clearSearchIndex()
        settings.setSmartSearchLastSyncIso("")
        smartSearchHits = []
        smartSearchItemCache = [:]
        container.database.clearAllTasks()
        container.prefetcher.clearMemoryCaches()
        container.mediaCache.clearAll()
        container.mediaScanner.stopObserving()
        emptyTrashPollTask?.cancel()
        refreshLocalDbSnapshots()
        refreshCacheStats()

        user = nil
        items = []
        albums = []
        sharedAlbums = []
        selectedIds = []
        memories = []
        placesItems = []
        pendingSharedFileURLs = []
        lightboxIndex = nil
        customLightboxItems = nil
        selectedAlbumId = nil
        section = .photos
        showInitialSetupWizard = false
        pendingRecoveryKey = nil
        pendingLegacyMigrationPassword = nil
        isAppLocked = false
        stopRealtimeStream()
        notificationPollTask?.cancel()
        notificationPollTask = nil
        seenNotificationIds.removeAll()
        unreadAlbumCommentCounts = [:]
        chatTarget = nil
        chatCache.removeAll()
        PiksNotificationManager.shared.clearSeenNotifications()
        showToast("Signed out")
    }

    private func onAuthenticated(_ profile: UserProfile) async {
        container.diagnostics.log(
            "Avatar",
            "Signed in as @\(profile.username) (\(profile.role)); profile photo on server: \(profile.hasAvatar ? "yes" : "no")"
        )
        let accountKey = SettingsStore.normalizeAccountKey("\(settings.serverUrl)|\(profile.id)")
        let prevKey = SettingsStore.normalizeAccountKey(settings.getLastAccountKey())
        if !prevKey.isEmpty && prevKey != accountKey {
            container.backupCoordinator.cancelActiveUploads()
            container.database.clearAllOnAccountSwitch()
            container.mediaCache.clearAll()
            container.prefetcher.clearMemoryCaches()
            settings.saveCachedAlbumChoices([])
            settings.updateBackupSettings {
                $0.autoBackupEnabled = false
                $0.targetAlbumId = ""
                $0.lastScanEpochMs = 0
            }
            refreshLocalDbSnapshots()
            refreshCacheStats()
        }
        settings.setLastAccountKey(accountKey)

        // Apply server-synced appearance & grid preferences
        settings.setThemeMode(ThemeMode.fromKey(profile.themePreference))
        settings.setAccentColorHex(profile.accentColor)
        settings.setGridDensity(GridDensity.fromKey(profile.gridDensity))
        settings.setAlbumGridColumns(profile.albumGridColumns)
        settings.setGridAspect(GridAspect.fromKey(profile.gridAspect))
        settings.setGridSpacing(GridSpacing.fromKey(profile.gridSpacing))
        settings.setRoundedGridCorners(profile.roundedGridCorners)
        settings.setMapTheme(ThemeMode.fromKey(profile.mapTheme))

        user = profile
        settings.saveCachedUserProfile(profile, serverUrl: settings.serverUrl)
        serverUnreachable = false

        // Guided Initial Setup Wizard check (synced with server setupWizardCompleted)
        if let serverCompleted = profile.setupWizardCompleted {
            showInitialSetupWizard = !serverCompleted
        } else {
            showInitialSetupWizard = !settings.hasCompletedOnboarding(accountKey: accountKey)
        }

        await vault.refreshFromServer(autoLockMins: profile.autoLockMinutes)
        // Unified App & Vault Lock: when App Lock isn't currently locking the UI,
        // silently restore the Keychain-wrapped Vault key so there is no redundant Vault Unlock prompt.
        if !isAppLocked && vault.status == .locked && vault.hasPersistedDeviceVaultKey() {
            if vault.unlockFromAppLockLink() {
                onVaultUnlocked()
            }
        }
        if pendingRecoveryKey != nil || (profile.requireEncryption && vault.status == .notSetup && !showInitialSetupWizard) {
            showVaultSetup = true
        }
        await loadAlbums()
        await loadMedia(reset: true)
        await loadMemories()
        await checkActiveEmptyTrashJob()

        PiksNotificationManager.shared.requestAuthorizationIfNeeded()
        startNotificationPolling()
        Task { await pollNotificationsOnce() }

        if settings.backupSettings.autoBackupEnabled {
            container.mediaScanner.startObserving()
            container.backupCoordinator.triggerQueueProcessing()
        }
        checkIncomingSharedInbox()
    }

    // MARK: - Initial Setup Wizard

    public func completeInitialSetup(_ config: InitialSetupConfig) async {
        settings.updateBackupSettings { b in
            b.autoBackupEnabled = config.autoBackupEnabled
            b.wifiOnly = config.wifiOnly
            b.includeVideos = config.includeVideos
            b.encryptAutoBackup = config.encryptAutoBackup
            b.uploadQuality = config.uploadQuality
            b.storageSaverTarget = config.storageSaverTarget
        }
        settings.setMaxCacheSizeMb(config.maxCacheSizeMb)
        settings.setMaxThumbCacheSizeMb(config.maxThumbCacheSizeMb)
        Task.detached(priority: .utility) { [container] in
            container.mediaCache.trimToMaxBytes()
            container.mediaCache.trimThumbToMaxBytes()
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
            }
        }

        let alreadyHasActivePin = settings.appLockSettings.enabled && container.appLockManager.hasPin()
        if alreadyHasActivePin {
            settings.updateAppLockSettings { a in
                a.biometricEnabled = config.biometricEnabled
                a.linkVaultUnlock = config.linkVaultUnlock
            }
            if config.linkVaultUnlock {
                vault.enableAppLockVaultLink()
            } else {
                vault.disableAppLockVaultLink()
            }
        } else if config.appLockEnabled, let pin = config.appLockPin, PinHasher.isValidPin(pin) {
            try? container.appLockManager.setPin(pin)
            settings.updateAppLockSettings { a in
                a.enabled = true
                a.biometricEnabled = config.biometricEnabled
                a.linkVaultUnlock = config.linkVaultUnlock
            }
            if config.linkVaultUnlock { vault.enableAppLockVaultLink() }
        }
        if config.biometricVaultUnlock {
            vault.enableBiometricVaultUnlock()
        }
        if config.encryptAutoBackup {
            vault.enableBackgroundKeyPersistence()
        }

        settings.setSmartSearchWifiOnly(config.smartSearchWifiOnly)
        settings.setSmartSearchEnabled(config.smartSearchEnabled)
        if config.smartSearchEnabled {
            container.smartSearch.startModelDownloadIfNeeded()
        }

        if let u = user {
            let accountKey = "\(settings.serverUrl)|\(u.id)"
            settings.markOnboardingCompleted(accountKey: accountKey)
            if let updated = try? await container.api.updateProfile(
                encryptByDefault: config.encryptByDefault,
                setupWizardCompleted: true
            ) {
                user = updated
            }
        }
        showInitialSetupWizard = false
        if config.autoBackupEnabled {
            container.database.clearBackupFolders()
            for folder in config.selectedBackupFolders {
                container.database.upsertBackupFolder(BackupFolderEntity(
                    bucketId: folder.bucketId,
                    displayName: folder.displayName,
                    relativePath: folder.relativePath,
                    enabled: true
                ))
            }
            refreshLocalDbSnapshots()
            container.mediaScanner.startObserving()
            _ = container.backupCoordinator.scanAndEnqueueAutoBackup(triggerUpload: true)
        } else {
            container.mediaScanner.stopObserving()
        }
        showToast("Setup complete")
    }

    public func skipInitialSetup() async {
        if let u = user {
            settings.markOnboardingCompleted(accountKey: "\(settings.serverUrl)|\(u.id)")
            if let updated = try? await container.api.updateProfile(setupWizardCompleted: true) {
                user = updated
            }
        }
        showInitialSetupWizard = false
    }

    // MARK: - Navigation & Media Loading

    public var navTransitionDirection: Int = 1
    public var navTransitionIsSubPage: Bool = false

    private static let navTabOrder: [NavSection] = [
        .photos, .albums, .library, .search, .recent, .favorites, .places, .trash, .settings, .backup, .admin
    ]

    private func updateNavTransition(fromSection: NavSection, toSection: NavSection, fromAlbumId: String?, toAlbumId: String?) {
        let isSubPush = (fromSection == .settings && toSection == .backup) || (fromAlbumId == nil && toAlbumId != nil)
        let isSubPop = (fromSection == .backup && toSection == .settings) || (fromAlbumId != nil && toAlbumId == nil)
        if isSubPush {
            navTransitionDirection = 1
            navTransitionIsSubPage = true
        } else if isSubPop {
            navTransitionDirection = -1
            navTransitionIsSubPage = true
        } else {
            let fromIdx = Self.navTabOrder.firstIndex(of: fromSection) ?? 0
            let toIdx = Self.navTabOrder.firstIndex(of: toSection) ?? 0
            navTransitionDirection = toIdx >= fromIdx ? 1 : -1
            navTransitionIsSubPage = false
        }
    }

    public func navigate(to target: NavSection) {
        let prevSection = section
        let prevAlbumId = selectedAlbumId
        let nextAlbumId = (section != target && target != .albums) ? nil : selectedAlbumId
        let sectionChanged = section != target
        updateNavTransition(fromSection: prevSection, toSection: target, fromAlbumId: prevAlbumId, toAlbumId: nextAlbumId)
        if sectionChanged {
            selectedIds = []
            deletingIds = []
            if prevSection == .search && target != .search {
                searchQuery = ""
                smartSearchHits = []
                typeFilter = "all"
                encFilter = "all"
            }
            if target != .albums {
                selectedAlbumId = nil
                activeSmartAlbum = nil
                selectedOnDeviceFolder = nil
            }
            if target == .photos || target == .favorites || target == .trash || target == .albums {
                mediaLoadGeneration += 1
                items = []
                nextCursor = nil
                totalCount = 0
                loadingMedia = (target != .albums || selectedAlbumId != nil || activeSmartAlbum != nil)
            }
        }
        section = target
        switch target {
        case .photos, .recent, .favorites, .trash:
            Task { await loadMedia(reset: true) }
        case .library:
            Task {
                await loadPlaces()
                await loadDeviceFolders()
            }
        case .search:
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                triggerImmediateSmartSearch()
                Task { await loadMedia(reset: true) }
            }
        case .albums:
            Task {
                await loadAlbums()
                await loadDeviceFolders()
                if selectedAlbumId != nil || activeSmartAlbum != nil {
                    await loadMedia(reset: true)
                }
            }
        case .places:
            Task { await loadPlaces() }
        case .backup:
            Task { await loadDeviceFolders() }
        case .settings:
            refreshCacheStats()
        case .admin:
            Task { await loadAdminDashboard() }
        }
    }

    public func openAlbum(_ album: AlbumSummary) {
        updateNavTransition(fromSection: section, toSection: .albums, fromAlbumId: selectedAlbumId, toAlbumId: album.id)
        mediaLoadGeneration += 1
        selectedAlbumId = album.id
        activeSmartAlbum = nil
        selectedOnDeviceFolder = nil
        section = .albums
        selectedIds = []
        deletingIds = []
        items = []
        nextCursor = nil
        totalCount = 0
        loadingMedia = true
        let expectedAlbumId = album.id
        Task {
            if album.isShared || album.isSharedWithMe {
                _ = await vault.resolveAlbumShareKey(album: album)
            }
            guard selectedAlbumId == expectedAlbumId else { return }
            await loadMedia(reset: true)
        }
    }

    public func openSmartAlbum(_ kind: SmartAlbumKind) {
        mediaLoadGeneration += 1
        selectedAlbumId = nil
        selectedOnDeviceFolder = nil
        activeSmartAlbum = kind
        section = .albums
        selectedIds = []
        deletingIds = []
        items = []
        nextCursor = nil
        totalCount = 0
        loadingMedia = true
        Task { await loadMedia(reset: true) }
    }

    public func closeAlbumDetail() {
        updateNavTransition(fromSection: section, toSection: section, fromAlbumId: selectedAlbumId, toAlbumId: nil)
        mediaLoadGeneration += 1
        selectedAlbumId = nil
        activeSmartAlbum = nil
        selectedOnDeviceFolder = nil
        selectedIds = []
        deletingIds = []
        items = []
        nextCursor = nil
        totalCount = 0
        loadingMedia = false
        Task { await loadAlbums() }
    }

    public func setSearchQuery(_ q: String) {
        searchQuery = q
        searchDebounceTask?.cancel()
        smartSearchTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            smartSearchHits = []
        }
        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled, let self else { return }
            if !trimmed.isEmpty {
                self.settings.recordRecentSearch(trimmed)
                if self.settings.smartSearchEnabled {
                    self.runOnDeviceSmartSearch(query: trimmed)
                }
            }
            await self.loadMedia(reset: true)
        }
    }

    private func runOnDeviceSmartSearch(query: String) {
        smartSearchTask?.cancel()
        smartSearchTask = Task { [weak self] in
            guard let self else { return }
            let hits = await self.container.smartSearch.search(query: query)
            guard !Task.isCancelled else { return }
            // Fetch metadata for any top smart-search matches not yet in our local item cache
            let knownIds = Set(self.items.map(\.id)).union(self.smartSearchItemCache.keys)
            let missing = hits.map(\.mediaId).filter { !knownIds.contains($0) }.prefix(24)
            for mid in missing {
                if Task.isCancelled { return }
                if let fetched = try? await self.container.api.getMedia(id: mid) {
                    self.smartSearchItemCache[fetched.id] = fetched
                    if self.vault.isUnlocked() && fetched.isEncrypted {
                        self.vault.warmDecryptedMetadata(for: [fetched])
                    }
                }
            }
            guard !Task.isCancelled else { return }
            self.smartSearchHits = hits
        }
    }

    public func triggerImmediateSmartSearch() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, settings.smartSearchEnabled else { return }
        runOnDeviceSmartSearch(query: trimmed)
    }

    public func loadLargestFiles() async -> [MediaItem] {
        do {
            let resp = try await container.api.listMedia(limit: 20, sort: "largest")
            if vault.isUnlocked() {
                vault.warmDecryptedMetadata(for: resp.items)
            }
            return resp.items
        } catch {
            showToast("Failed to load largest files")
            return []
        }
    }

    public func trashMediaIdsFromLibrary(_ ids: [String]) async -> Bool {
        guard !ids.isEmpty else { return false }
        do {
            _ = try await container.api.bulkMediaAction(
                ids: ids,
                action: "trash",
                vaultUnlocked: vault.isUnlocked()
            )
            let idSet = Set(ids)
            items.removeAll { idSet.contains($0.id) }
            placesItems.removeAll { idSet.contains($0.id) }
            showToast("Moved \(ids.count) \(ids.count == 1 ? "item" : "items") to Trash")
            if let fresh = try? await container.api.me() {
                user = fresh
            }
            return true
        } catch {
            showToast(error.localizedDescription)
            return false
        }
    }

    public func toggleSmartSearch(_ enabled: Bool) {
        settings.setSmartSearchEnabled(enabled)
        if enabled {
            if container.smartSearch.areCompiledModelsPresent() {
                indexSmartSearchNow(showToastMessage: false)
            } else {
                container.smartSearch.startModelDownloadIfNeeded()
            }
            showToast("Smart Private Search enabled")
        } else {
            container.smartSearch.stopIndexing()
            smartSearchHits = []
            showToast("Smart Private Search paused")
        }
    }

    public func downloadSmartSearchModel(forceOnCellular: Bool = false) {
        if !settings.smartSearchEnabled {
            settings.setSmartSearchEnabled(true)
        }
        container.smartSearch.startModelDownloadIfNeeded(forceOnCellular: forceOnCellular)
    }

    public func indexSmartSearchNow(showToastMessage: Bool = true) {
        Task {
            if !settings.smartSearchEnabled {
                settings.setSmartSearchEnabled(true)
            }
            if !container.smartSearch.areCompiledModelsPresent() {
                container.smartSearch.startModelDownloadIfNeeded()
                if showToastMessage { showToast("Downloading AI model first…") }
                return
            }
            if showToastMessage { showToast("Scanning full library for indexing…") }
            // Paginate the ENTIRE cloud library (photos AND videos via poster thumbnails) so older items are all indexed!
            var allItems: [MediaItem] = []
            var seenIds = Set<String>()
            var cursor: String? = nil
            var pages = 0
            while pages < 40 {
                pages += 1
                guard let resp = try? await container.api.listMedia(cursor: cursor, limit: 250) else { break }
                for it in resp.items {
                    smartSearchItemCache[it.id] = it
                    if seenIds.insert(it.id).inserted {
                        allItems.append(it)
                    }
                }
                if let next = resp.nextCursor, !next.isEmpty, !resp.items.isEmpty {
                    cursor = next
                } else {
                    break
                }
            }
            if allItems.isEmpty {
                allItems = Array(smartSearchItemCache.values)
            }
            container.smartSearch.indexLibrary(items: allItems)
        }
    }

    public func setMaxSearchIndexSizeMb(_ mb: Int) {
        settings.setMaxSearchIndexSizeMb(mb)
        Task.detached(priority: .utility) { [container] in
            container.smartSearch.enforceIndexStorageLimit()
        }
    }

    public func rebuildSmartSearchIndex() {
        container.smartSearch.clearLocalIndexOnly()
        indexSmartSearchNow(showToastMessage: true)
    }

    public func deleteSmartSearchModelAndIndex() async {
        settings.setSmartSearchEnabled(false)
        smartSearchHits = []
        await container.smartSearch.deleteModelAndIndex(alsoClearServer: true)
        showToast("Smart Search model and index deleted")
    }

    public func applyQuickSearchFilter(_ token: String) {
        switch token {
        case "photo":
            typeFilter = (typeFilter == "photo") ? "all" : "photo"
        case "video":
            typeFilter = (typeFilter == "video") ? "all" : "video"
        case "favorite":
            navigate(to: .favorites)
            return
        case "encrypted":
            encFilter = (encFilter == "true") ? "all" : "true"
        default:
            break
        }
        if section != .photos && section != .favorites && section != .albums {
            section = .photos
        }
        Task { await loadMedia(reset: true) }
    }

    public func resetFilters() {
        typeFilter = "all"
        encFilter = "all"
        dateFrom = ""
        dateTo = ""
        Task { await loadMedia(reset: true) }
    }

    public func setDateRange(from: String, to: String) {
        dateFrom = from
        dateTo = to
        Task { await loadMedia(reset: true) }
    }

    public func setTypeFilter(_ type: String) {
        typeFilter = type
        Task { await loadMedia(reset: true) }
    }

    public func setEncFilter(_ enc: String) {
        encFilter = enc
        Task { await loadMedia(reset: true) }
    }

    public func loadMedia(reset: Bool = false) async {
        guard user != nil else { return }
        if loadingMedia && !reset { return }
        let cursor = reset ? nil : nextCursor
        if !reset && cursor == nil { return }

        if reset {
            mediaLoadGeneration += 1
        }
        let gen = mediaLoadGeneration
        let targetSection = section
        let targetAlbumId = selectedAlbumId
        let targetSmartAlbum = activeSmartAlbum

        loadingMedia = true
        defer {
            if mediaLoadGeneration == gen {
                loadingMedia = false
                refreshing = false
            }
        }

        do {
            let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let isFavQuery = targetSection == .favorites || (targetSection == .albums && targetSmartAlbum == .favorites)
            let isRecentQuery = targetSection == .recent || (targetSection == .albums && targetSmartAlbum == .recentlyUploaded)
            // When searching with an unlocked vault, avoid sending `q` only if server drops encrypted items;
            // send server query as normal (Piks server returns matching unencrypted + encrypted candidates)
            let resp = try await container.api.listMedia(
                cursor: cursor,
                limit: 120,
                type: typeFilter == "all" ? nil : typeFilter,
                encrypted: encFilter == "all" ? nil : encFilter,
                favorite: isFavQuery,
                trash: targetSection == .trash,
                albumId: (targetSection == .albums && targetSmartAlbum == nil) ? targetAlbumId : nil,
                query: trimmedQuery.isEmpty ? nil : trimmedQuery,
                from: DateRangeFilterFormatter.isoStartOfDay(dateFrom),
                to: DateRangeFilterFormatter.isoEndOfDay(dateTo),
                sort: isRecentQuery ? "uploaded" : nil
            )
            // Drop stale responses if user navigated to another album or tab while in flight
            guard mediaLoadGeneration == gen else { return }
            serverUnreachable = false
            if reset {
                items = resp.items
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
            }
            nextCursor = resp.nextCursor
            totalCount = resp.totalCount

            // Batch-decrypt metadata on background GCD queue (1 MainActor notification at end)
            if vault.isUnlocked() {
                vault.warmDecryptedMetadata(for: resp.items)
            }
            for it in resp.items {
                smartSearchItemCache[it.id] = it
            }
            if reset && trimmedQuery.isEmpty && settings.smartSearchEnabled && targetSection != .trash {
                if container.smartSearch.areCompiledModelsPresent() {
                    container.smartSearch.indexLibrary(items: resp.items)
                } else {
                    container.smartSearch.startModelDownloadIfNeeded()
                }
            }
        } catch let err as ApiException where err.status == 401 {
            guard mediaLoadGeneration == gen else { return }
            await logout()
        } catch {
            guard mediaLoadGeneration == gen else { return }
            serverUnreachable = true
            container.diagnostics.log("Media", "Load failed: \(error.localizedDescription)")
        }
    }

    public func retryConnection() async {
        serverUnreachable = false
        do {
            let refreshed = try await container.api.me()
            user = refreshed
            settings.saveCachedUserProfile(refreshed, serverUrl: settings.serverUrl)
            if vault.bundle == nil && refreshed.hasVault {
                await vault.refreshFromServer(autoLockMins: refreshed.autoLockMinutes)
            }
        } catch let err as ApiException where err.status == 401 {
            await logout()
            return
        } catch {
            serverUnreachable = true
            return
        }
        await loadMedia(reset: true)
        await loadAlbums()
        await loadMemories()
        await checkActiveEmptyTrashJob()
    }

    // MARK: - Selection & Media Actions

    public func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    public func toggleSelectDay(itemIds: [String]) {
        let allSelected = !itemIds.isEmpty && itemIds.allSatisfy { selectedIds.contains($0) }
        if allSelected {
            for id in itemIds { selectedIds.remove(id) }
        } else {
            for id in itemIds { selectedIds.insert(id) }
        }
    }

    public func clearSelection() {
        selectedIds = []
    }

    public func toggleFavorite(_ item: MediaItem) async {
        let nextFav = !item.isFavorite
        do {
            let updated = try await container.api.updateMedia(id: item.id, isFavorite: nextFav)
            replaceMediaItem(updated)
            showToast(nextFav ? "Added to Favorites" : "Removed from Favorites")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func bulkFavoriteSelected() async {
        let ids = Array(selectedIds)
        guard !ids.isEmpty else { return }
        let selectedItems = items.filter { selectedIds.contains($0.id) }
        let shouldUnfavorite = !selectedItems.isEmpty && selectedItems.allSatisfy(\.isFavorite)
        let action = shouldUnfavorite ? "unfavorite" : "favorite"
        do {
            _ = try await container.api.bulkMediaAction(ids: ids, action: action)
            selectedIds = []
            await loadMedia(reset: true)
            showToast(shouldUnfavorite
                ? "Removed \(ids.count) item\(ids.count == 1 ? "" : "s") from Favorites"
                : "Added \(ids.count) item\(ids.count == 1 ? "" : "s") to Favorites")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func saveTags(for item: MediaItem, newTags: [String]) async {
        settings.recordRecentTags(newTags)
        do {
            let updated: MediaItem
            if item.isEncrypted, var fek = vault.unwrapItemFileKey(item) {
                defer { fek.zeroOut() }
                let existing = await vault.getDecryptedMetadata(for: item) ?? EncryptedMediaMetadata(
                    filename: item.filename ?? "Encrypted",
                    mimeType: item.mimeType ?? (item.isVideo ? "video/mp4" : "image/jpeg"),
                    originalSize: item.sizeBytes
                )
                let nextMeta = EncryptedMediaMetadata(
                    filename: existing.filename,
                    mimeType: existing.mimeType,
                    originalSize: existing.originalSize,
                    durationSec: existing.durationSec,
                    exif: existing.exif,
                    tags: newTags,
                    description: existing.description,
                    uploadQuality: existing.uploadQuality,
                    savedBytes: existing.savedBytes
                )
                let (encB64, ivB64) = try PiksCryptoEngine.encryptMetadata(fileKey: fek, metadata: nextMeta)
                updated = try await container.api.updateMedia(
                    id: item.id,
                    encryptedMetadataB64: encB64,
                    metadataIvB64: ivB64
                )
                vault.putCachedMetadata(mediaId: item.id, meta: nextMeta)
            } else {
                updated = try await container.api.updateMedia(id: item.id, tags: newTags)
            }
            replaceMediaItem(updated)
            showToast("Tags saved")
        } catch {
            showToast("Failed to save tags: \(error.localizedDescription)")
        }
    }

    public func bulkAddTags(ids: [String], newTags: [String]) async {
        guard !ids.isEmpty else { return }
        settings.recordRecentTags(newTags)
        for id in ids {
            if let item = items.first(where: { $0.id == id }) {
                let current = item.isEncrypted ? (vault.getCachedMetadata(mediaId: item.id)?.tags ?? item.tags) : item.tags
                var merged = current
                for t in newTags where !merged.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                    merged.append(t)
                }
                await saveTags(for: item, newTags: merged)
            }
        }
        selectedIds = []
        showToast("Updated tags for \(ids.count) item\(ids.count == 1 ? "" : "s")")
    }

    public func moveToTrash(ids: [String]) async {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let knownItems = items + (customLightboxItems ?? []) + placesItems + memories.flatMap(\.items)
        var encryptedIds = Set<String>()
        for item in knownItems where idSet.contains(item.id) && item.isEncrypted {
            encryptedIds.insert(item.id)
        }
        let encryptedCount = encryptedIds.count
        let unlocked = vault.isUnlocked()

        if encryptedCount > 0 && !unlocked {
            passwordPromptError = nil
            let title = ids.count == 1 ? "Move encrypted item to Trash?" : "Move \(ids.count) items to Trash?"
            let description = ids.count == 1
                ? "This item is protected by zero-knowledge encryption. Enter your account password to move it to Trash."
                : "\(encryptedCount) encrypted item\(encryptedCount == 1 ? "" : "s") included. Enter your account password to move to Trash."
            passwordPrompt = PasswordPromptRequest(
                title: title,
                description: description,
                confirmLabel: "Move to Trash"
            ) { [weak self] password in
                guard let self else { return }
                if ids.count == 1 {
                    _ = try await self.container.api.deleteMedia(
                        id: ids[0],
                        permanent: false,
                        password: password
                    )
                } else {
                    _ = try await self.container.api.bulkMediaAction(
                        ids: ids,
                        action: "trash",
                        password: password
                    )
                }
                await self.applyMovedToTrash(ids: ids)
            }
            return
        }

        do {
            if ids.count == 1 {
                _ = try await container.api.deleteMedia(
                    id: ids[0],
                    permanent: false,
                    vaultUnlocked: unlocked
                )
            } else {
                _ = try await container.api.bulkMediaAction(
                    ids: ids,
                    action: "trash",
                    vaultUnlocked: unlocked
                )
            }
            await applyMovedToTrash(ids: ids)
        } catch {
            showToast("Delete failed: \(error.localizedDescription)")
        }
    }

    private func applyMovedToTrash(ids: [String]) async {
        container.database.deleteBackedUp(serverMediaIds: ids)
        refreshLocalDbSnapshots()
        await animateRemovalFromLocalState(ids: ids)
        await refreshUserProfile()
        await loadAlbums()
        showToast(
            "Moved \(ids.count) item\(ids.count == 1 ? "" : "s") to Trash",
            undoLabel: "Undo",
            durationMs: 5000
        ) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.restoreFromTrash(ids: ids)
            }
        }
    }

    private func animateRemovalFromLocalState(ids: [String]) async {
        let idSet = Set(ids)
        let visibleToAnimate = idSet.intersection(Set(items.map(\.id)))
        if !visibleToAnimate.isEmpty {
            deletingIds.formUnion(visibleToAnimate)
            selectedIds.subtract(idSet)
            try? await Task.sleep(nanoseconds: 215_000_000)
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            removeItemsFromLocalState(ids: ids)
        }
        deletingIds.subtract(idSet)
    }

    private func removeItemsFromLocalState(ids: [String]) {
        let idSet = Set(ids)
        items.removeAll { idSet.contains($0.id) }
        if let custom = customLightboxItems {
            let filtered = custom.filter { !idSet.contains($0.id) }
            customLightboxItems = filtered.isEmpty ? nil : filtered
        }
        placesItems.removeAll { idSet.contains($0.id) }
        memories = memories.compactMap { group in
            let filtered = group.items.filter { !idSet.contains($0.id) }
            return filtered.isEmpty ? nil : MemoryYearGroup(year: group.year, yearsAgo: group.yearsAgo, items: filtered)
        }
        selectedIds.subtract(idSet)
        let activeList = customLightboxItems ?? items
        if activeList.isEmpty {
            lightboxIndex = nil
            customLightboxItems = nil
        } else if let idx = lightboxIndex, idx >= activeList.count {
            lightboxIndex = activeList.count - 1
        }
    }

    public func restoreFromTrash(ids: [String]) async {
        guard !ids.isEmpty else { return }
        do {
            _ = try await container.api.bulkMediaAction(ids: ids, action: "restore")
            if section == .trash {
                await animateRemovalFromLocalState(ids: ids)
            }
            selectedIds = []
            await loadMedia(reset: true)
            await refreshUserProfile()
            await loadAlbums()
            showToast("Restored \(ids.count) item\(ids.count == 1 ? "" : "s")")
        } catch {
            showToast("Restore failed: \(error.localizedDescription)")
        }
    }

    public func requestPermanentDelete(ids: [String]) {
        guard !ids.isEmpty else { return }
        passwordPromptError = nil
        passwordPrompt = PasswordPromptRequest(
            title: "Delete forever?",
            description: "Permanently delete \(ids.count) item\(ids.count == 1 ? "" : "s")? This cannot be undone.",
            confirmLabel: "Delete Forever"
        ) { [weak self] password in
            guard let self else { return }
            if ids.count == 1 {
                _ = try await self.container.api.deleteMedia(
                    id: ids[0],
                    permanent: true,
                    password: password,
                    vaultUnlocked: self.vault.isUnlocked()
                )
            } else {
                _ = try await self.container.api.bulkMediaAction(
                    ids: ids,
                    action: "delete_permanent",
                    password: password,
                    vaultUnlocked: self.vault.isUnlocked()
                )
            }
            self.container.database.deleteBackedUp(serverMediaIds: ids)
            self.refreshLocalDbSnapshots()
            await self.animateRemovalFromLocalState(ids: ids)
            await self.loadMedia(reset: true)
            await self.refreshUserProfile()
            await self.loadAlbums()
            self.showToast("Permanently deleted \(ids.count) item\(ids.count == 1 ? "" : "s")")
        }
    }

    public func requestEmptyTrash() {
        passwordPromptError = nil
        passwordPrompt = PasswordPromptRequest(
            title: "Empty Trash?",
            description: "Permanently purge all items in Trash. Enter your account password to confirm.",
            confirmLabel: "Empty Trash"
        ) { [weak self] password in
            guard let self else { return }
            let job = try await self.container.api.startEmptyTrash(
                password: password,
                vaultUnlocked: self.vault.isUnlocked()
            )
            self.emptyTrashJob = job
            if self.section == .trash && !self.items.isEmpty {
                await self.animateRemovalFromLocalState(ids: self.items.map(\.id))
            }
            self.startEmptyTrashPolling()
        }
    }

    public func checkActiveEmptyTrashJob() async {
        if let job = try? await container.api.getEmptyTrashStatus(), job.isRunning {
            emptyTrashJob = job
            startEmptyTrashPolling()
        }
    }

    private func startEmptyTrashPolling() {
        emptyTrashPollTask?.cancel()
        emptyTrashPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let status = try await self.container.api.getEmptyTrashStatus()
                    self.emptyTrashJob = status
                    if status == nil || status?.isRunning == false {
                        await self.refreshUserProfile()
                        if self.section == .trash { await self.loadMedia(reset: true) }
                        if let st = status, st.status == "completed" {
                            self.showToast("Trash emptied (\(st.deleted) deleted, \(FormatUtils.formatBytes(st.freedBytes)) freed)")
                        }
                        break
                    }
                } catch {
                    break
                }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
    }

    // MARK: - Concurrent Downloads Queue & Multi-Share

    public func downloadSingle(_ item: MediaItem) async {
        enqueueDownloads([item])
    }

    public func enqueueDownloads(_ targetItems: [MediaItem]) {
        guard !targetItems.isEmpty else { return }
        let unlocked = vault.isUnlocked()
        let downloadable = targetItems.filter { !$0.isEncrypted || unlocked || vault.unwrapItemFileKey($0) != nil }
        let skippedLocked = targetItems.count - downloadable.count
        guard !downloadable.isEmpty else {
            showToast("Unlock your Vault to download encrypted items")
            showVaultUnlock = true
            return
        }

        PiksNotificationManager.shared.requestAuthorizationIfNeeded()

        if activeDownloadCount == 0 {
            downloadWaveSaved = 0
            downloadWaveFailed = 0
            downloadWaveLastSavedName = nil
        }

        var created: [DownloadTaskItem] = []
        for item in downloadable {
            let displayName = item.isEncrypted
                ? (vault.getCachedMetadata(mediaId: item.id)?.filename ?? "Encrypted \(item.isVideo ? "video" : "photo")")
                : (item.filename ?? "piks_\(item.id.prefix(8))")
            let entry = DownloadTaskItem(
                item: item,
                displayName: displayName,
                fileSize: item.sizeBytes
            )
            created.append(entry)
        }
        // Insert newest active downloads at the top so live progress is immediately visible
        downloadQueue.insert(contentsOf: created, at: 0)

        if created.count == 1 {
            showToast("Downloading \(created[0].displayName)…")
        } else {
            let extra = skippedLocked > 0 ? " (\(skippedLocked) locked skipped)" : ""
            showToast("Queued \(created.count) downloads\(extra)")
        }

        for entry in created {
            launchDownloadWorker(taskId: entry.id, item: entry.item, displayName: entry.displayName)
        }
    }

    private func launchDownloadWorker(taskId: String, item: MediaItem, displayName: String) {
        downloadTasks[taskId]?.cancel()
        downloadTasks[taskId] = Task { [weak self] in
            guard let self else { return }
            await self.downloadSemaphore.wait()
            defer {
                Task { await self.downloadSemaphore.signal() }
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                self.updateDownloadTask(id: taskId, status: .downloading, stage: "Starting…", progress: 0)
            }

            do {
                try await self.container.downloader.saveToPhotoLibrary(item: item) { [weak self] stage, pct in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let lower = stage.lowercased()
                        let nextStatus: DownloadTaskStatus = {
                            if lower.contains("saving") { return .saving }
                            if lower.contains("decrypt") { return .decrypting }
                            return .downloading
                        }()
                        let clampedPct = pct.map { min(99, max(0, $0)) }
                        self.updateDownloadTask(id: taskId, status: nextStatus, stage: stage, progress: clampedPct)
                        self.activeDownload = DownloadProgressState(mediaId: item.id, stage: stage, percent: pct)
                    }
                }
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.updateDownloadTask(id: taskId, status: .completed, stage: "Saved to Photos", progress: 100)
                    self.downloadWaveSaved += 1
                    self.downloadWaveLastSavedName = displayName
                    self.finishDownloadWorkerCleanup(taskId: taskId, mediaId: item.id)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.updateDownloadTask(id: taskId, status: .cancelled, stage: "Cancelled", progress: nil)
                    self.finishDownloadWorkerCleanup(taskId: taskId, mediaId: item.id)
                }
            } catch {
                await MainActor.run {
                    self.updateDownloadTask(
                        id: taskId,
                        status: .failed,
                        stage: "Failed",
                        progress: nil,
                        errorMessage: error.localizedDescription
                    )
                    self.downloadWaveFailed += 1
                    self.finishDownloadWorkerCleanup(taskId: taskId, mediaId: item.id)
                }
            }
        }
    }

    private func updateDownloadTask(
        id: String,
        status: DownloadTaskStatus,
        stage: String,
        progress: Int?,
        errorMessage: String? = nil
    ) {
        guard let idx = downloadQueue.firstIndex(where: { $0.id == id }) else { return }
        if downloadQueue[idx].status == .cancelled && status != .queued { return }
        let nextProg = progress ?? downloadQueue[idx].progress
        if downloadQueue[idx].status == status &&
            downloadQueue[idx].stage == stage &&
            abs(downloadQueue[idx].progress - nextProg) < 2 &&
            nextProg < 100 &&
            errorMessage == nil {
            return
        }
        downloadQueue[idx].status = status
        downloadQueue[idx].stage = stage
        downloadQueue[idx].progress = nextProg
        downloadQueue[idx].errorMessage = errorMessage
    }

    private func finishDownloadWorkerCleanup(taskId: String, mediaId: String) {
        downloadTasks.removeValue(forKey: taskId)
        if activeDownload?.mediaId == mediaId {
            activeDownload = nil
        }
        if activeDownloadCount == 0 {
            let saved = downloadWaveSaved
            let failed = downloadWaveFailed
            let singleName = (saved == 1 && failed == 0) ? downloadWaveLastSavedName : nil
            downloadWaveSaved = 0
            downloadWaveFailed = 0
            downloadWaveLastSavedName = nil

            if saved > 0 || failed > 0 {
                PiksNotificationManager.shared.notifyDownloadComplete(
                    saved: saved,
                    failed: failed,
                    singleFilename: singleName
                )
                if saved > 0 && failed > 0 {
                    showToast("Saved \(saved) to Photos (\(failed) failed)")
                } else if saved == 1, let singleName {
                    showToast("Saved \(singleName) to Photos")
                } else if saved > 0 {
                    showToast("Saved \(saved) items to Photos")
                } else {
                    showToast("\(failed) download\(failed == 1 ? "" : "s") failed")
                }
            }
        }
    }

    public func cancelDownload(id: String) {
        downloadTasks[id]?.cancel()
        downloadTasks.removeValue(forKey: id)
        updateDownloadTask(id: id, status: .cancelled, stage: "Cancelled", progress: nil)
    }

    public func retryDownload(id: String) {
        guard let idx = downloadQueue.firstIndex(where: { $0.id == id }) else { return }
        let entry = downloadQueue[idx]
        downloadQueue[idx].status = .queued
        downloadQueue[idx].stage = "Queued"
        downloadQueue[idx].progress = 0
        downloadQueue[idx].errorMessage = nil
        launchDownloadWorker(taskId: entry.id, item: entry.item, displayName: entry.displayName)
    }

    public func retryFailedDownloads() {
        let failedIds = downloadQueue.filter { $0.status == .failed || $0.status == .cancelled }.map(\.id)
        for id in failedIds {
            retryDownload(id: id)
        }
    }

    public func clearCompletedDownloads() {
        downloadQueue.removeAll { $0.status.isFinished }
    }

    public func shareItems(_ targetItems: [MediaItem]) async {
        guard !targetItems.isEmpty, bulkTransferProgress == nil else { return }
        let unlocked = vault.isUnlocked()
        let shareable = targetItems.filter { !$0.isEncrypted || unlocked }
        let skippedLocked = targetItems.count - shareable.count
        if shareable.isEmpty {
            showToast("Unlock your Vault to share encrypted items")
            showVaultUnlock = true
            return
        }

        bulkTransferProgress = BulkTransferProgress(
            label: "Preparing share",
            processed: 0,
            total: shareable.count,
            currentFileName: shareable.first?.filename,
            isShare: true
        )
        var urls: [URL] = []
        var lastErr: String? = nil
        for (idx, item) in shareable.enumerated() {
            let labelName = item.isEncrypted
                ? (vault.getCachedMetadata(mediaId: item.id)?.filename ?? "Encrypted media \(idx + 1)")
                : (item.filename ?? "Media \(idx + 1)")
            bulkTransferProgress = BulkTransferProgress(
                label: "Preparing share",
                processed: idx,
                total: shareable.count,
                currentFileName: labelName,
                isShare: true
            )
            do {
                let prepared = try await container.downloader.prepareLocalFile(for: item)
                urls.append(prepared.url)
            } catch {
                lastErr = error.localizedDescription
                container.diagnostics.log("Share", "Failed preparing \(item.id): \(error.localizedDescription)")
            }
        }
        bulkTransferProgress = nil
        if !urls.isEmpty {
            selectedIds = []
            if skippedLocked > 0 {
                showToast("Skipped \(skippedLocked) locked item\(skippedLocked == 1 ? "" : "s")")
            }
            container.appLockManager.suppressNextLockOnce()
            PiksSharePresenter.present(items: urls)
        } else {
            showToast(lastErr ?? "Could not prepare media for sharing")
        }
    }

    public func bulkSaveSelected() async {
        let targets = items.filter { selectedIds.contains($0.id) }
        guard !targets.isEmpty else { return }
        selectedIds = []
        enqueueDownloads(targets)
    }

    // MARK: - Albums & E2EE Sharing

    public func loadAlbums() async {
        guard user != nil else { return }
        do {
            let resp = try await container.api.listAlbumsWithShared()
            albums = resp.albums
            sharedAlbums = resp.sharedAlbums
            settings.saveCachedAlbumChoices(resp.albums)
            if let recent = try? await container.api.listMedia(limit: 1, sort: "uploaded") {
                recentlyUploadedCover = recent.items.first ?? recentlyUploadedCover
                recentlyUploadedCount = recent.totalCount
            }
            if let favs = try? await container.api.listMedia(limit: 1, favorite: true) {
                favoritesCover = favs.items.first
                favoritesCount = favs.totalCount
            }
            if vault.isUnlocked() {
                let allAlbums = resp.albums + resp.sharedAlbums
                let withAsk = allAlbums.filter {
                    ($0.ownerWrappedAskB64 != nil && !$0.ownerWrappedAskB64!.isEmpty) || $0.recipientWrappedAsk != nil
                }
                if !withAsk.isEmpty {
                    Task.detached(priority: .utility) { [vault] in
                        for album in withAsk {
                            _ = await vault.resolveAlbumShareKey(album: album)
                        }
                    }
                }
            }
        } catch {
            container.diagnostics.log("Albums", "Load failed: \(error.localizedDescription)")
        }
    }

    public func createAlbum(name: String, description: String = "", mediaIds: [String] = []) async -> AlbumSummary? {
        do {
            let created = try await container.api.createAlbum(name: name, description: description, mediaIds: mediaIds)
            await loadAlbums()
            showToast("Created album \"\(created.name)\"")
            return created
        } catch {
            showToast("Failed: \(error.localizedDescription)")
            return nil
        }
    }

    public func renameAlbum(id: String, name: String, description: String) async {
        do {
            _ = try await container.api.updateAlbum(id: id, name: name, description: description)
            await loadAlbums()
            showToast("Album updated")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func setAlbumCover(albumId: String, mediaId: String?, clear: Bool = false) async {
        do {
            _ = try await container.api.updateAlbum(id: albumId, coverMediaId: mediaId, clearCover: clear)
            await loadAlbums()
            showToast(clear ? "Album cover reset" : "Album cover updated")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func deleteAlbum(id: String) async {
        do {
            try await container.api.deleteAlbum(id: id)
            if selectedAlbumId == id { selectedAlbumId = nil }
            await loadAlbums()
            showToast("Album deleted")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func leaveSharedAlbum(id: String) async {
        do {
            try await container.api.leaveSharedAlbum(albumId: id)
            if selectedAlbumId == id { selectedAlbumId = nil }
            await loadAlbums()
            showToast("Left shared album")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func addItemsToAlbum(albumId: String, mediaIds: [String]) async {
        var seen = Set<String>()
        let uniqueIds = mediaIds.filter { seen.insert($0).inserted }
        guard !uniqueIds.isEmpty else { return }
        do {
            var sharedKeys: [(String, String, String)] = []
            let targetAlbum = albums.first(where: { $0.id == albumId }) ?? sharedAlbums.first(where: { $0.id == albumId })
            let itemById: [String: MediaItem] = {
                var map: [String: MediaItem] = [:]
                for m in items { map[m.id] = m }
                if let custom = customLightboxItems {
                    for m in custom where map[m.id] == nil { map[m.id] = m }
                }
                return map
            }()
            let selectedMeta: [AlbumAddFeedbackFormatter.SelectedItem] = uniqueIds.compactMap { mid in
                guard let m = itemById[mid] else { return nil }
                return AlbumAddFeedbackFormatter.SelectedItem(
                    id: m.id,
                    mediaType: m.mediaType,
                    alreadyInAlbumLocally: m.albumIds?.contains(albumId) == true
                )
            }

            if let targetAlbum, let ask = await vault.resolveAlbumShareKey(album: targetAlbum) {
                for mid in uniqueIds {
                    if let item = itemById[mid], item.isEncrypted,
                       var fek = vault.unwrapItemFileKey(item) {
                        defer { fek.zeroOut() }
                        let (wf, wiv) = try PiksCryptoEngine.wrapFileKeyForAlbum(albumShareKey: ask, fileKey: fek)
                        sharedKeys.append((mid, wf, wiv))
                    }
                }
            }
            let resp = try await container.api.addAlbumItems(albumId: albumId, mediaIds: uniqueIds, sharedKeys: sharedKeys)
            let idSet = Set(uniqueIds)
            items = items.map { idSet.contains($0.id) ? $0.addingAlbumId(albumId) : $0 }
            if let custom = customLightboxItems {
                customLightboxItems = custom.map { idSet.contains($0.id) ? $0.addingAlbumId(albumId) : $0 }
            }
            selectedIds = []
            albumPickerTargetIds = nil
            await loadAlbums()
            let msg = AlbumAddFeedbackFormatter.format(
                albumName: resp.album.name.isEmpty ? targetAlbum?.name : resp.album.name,
                selectedItems: selectedMeta,
                totalRequested: uniqueIds.count,
                serverAdded: resp.added,
                serverAddedIds: resp.addedIds
            )
            showToast(msg)
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func removeItemsFromCurrentAlbum(mediaIds: [String]) async {
        guard let aid = selectedAlbumId, !mediaIds.isEmpty else { return }
        do {
            _ = try await container.api.removeAlbumItems(albumId: aid, mediaIds: mediaIds)
            let idSet = Set(mediaIds)
            items.removeAll { idSet.contains($0.id) }
            selectedIds.subtract(idSet)
            await loadAlbums()
            showToast("Removed from album")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Memories & Places

    public func loadMemories() async {
        guard user != nil else { return }
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return }
        if let resp = try? await container.api.getMemories(month: m, day: d, year: y) {
            memories = resp.years
            if vault.isUnlocked() {
                let allMemItems = resp.years.flatMap(\.items)
                if !allMemItems.isEmpty {
                    vault.warmDecryptedMetadata(for: allMemItems)
                }
            }
        }
    }

    public func loadPlaces() async {
        guard user != nil else { return }
        placesLoading = true
        defer { placesLoading = false }
        if let fetched = try? await container.api.getPlacesMedia() {
            placesItems = fetched
            if vault.isUnlocked() {
                vault.warmDecryptedMetadata(for: fetched)
            }
        }
    }

    public func resolvedGeotaggedMedia() -> [GeotaggedMedia] {
        var result: [GeotaggedMedia] = []
        var seen = Set<String>()
        for item in placesItems + items {
            guard seen.insert(item.id).inserted else { continue }
            let exif = item.isEncrypted ? (vault.getCachedMetadata(mediaId: item.id)?.exif ?? item.exif) : item.exif
            if let lat = exif?.latitude, let lng = exif?.longitude, PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) {
                result.append(GeotaggedMedia(item: item, latitude: lat, longitude: lng))
            }
        }
        return result
    }

    // MARK: - Uploads, Backup & Local Cleanup

    public func enqueueLocalFiles(
        urls: [URL],
        encrypt: Bool,
        uploadQuality: UploadQuality,
        storageSaverTarget: StorageSaverTarget,
        albumId: String?,
        origin: String = UploadOrigin.manual
    ) {
        let tempCfg = BackupSettings(uploadQuality: uploadQuality, storageSaverTarget: storageSaverTarget)
        var tasks: [UploadTaskEntity] = []
        for url in urls {
            let resolved = MediaMimeResolver.resolve(url: url)
            let mediaType = resolved.mediaType
            let mime = resolved.mimeType
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            tasks.append(UploadTaskEntity(
                uriString: url.absoluteString,
                displayName: url.lastPathComponent,
                mimeType: mime,
                mediaType: mediaType,
                fileSize: max(1, size),
                encrypt: encrypt,
                compress: tempCfg.shouldCompress(mediaType: mediaType),
                albumId: albumId?.isEmpty == true ? nil : albumId,
                origin: origin,
                isLocalCacheCopy: true
            ))
        }
        if !tasks.isEmpty {
            container.database.insertTasks(tasks)
            refreshLocalDbSnapshots()
            container.backupCoordinator.triggerQueueProcessing(force: true)
            showToast("Queued \(tasks.count) upload\(tasks.count == 1 ? "" : "s")")
        }
    }

    private func reconcileBackedUpMediaWithServer() async {
        let allEntries = container.database.getAllBackedUpEntries()
        let withServerId = allEntries.filter { !($0.serverMediaId ?? "").isEmpty }
        guard !withServerId.isEmpty else { return }

        do {
            var staleLocalIds: [String] = []
            var offset = 0
            while offset < withServerId.count {
                let end = min(offset + 500, withServerId.count)
                let slice = Array(withServerId[offset..<end])
                let ids = Array(Set(slice.compactMap(\.serverMediaId)))
                let active = try await container.api.checkMediaExists(ids: ids)
                for row in slice {
                    if let sid = row.serverMediaId, !active.contains(sid) {
                        staleLocalIds.append(row.assetLocalId)
                    }
                }
                offset = end
            }
            if !staleLocalIds.isEmpty {
                var delOffset = 0
                while delOffset < staleLocalIds.count {
                    let end = min(delOffset + 400, staleLocalIds.count)
                    container.database.deleteBackedUp(assetLocalIds: Array(staleLocalIds[delOffset..<end]))
                    delOffset = end
                }
                refreshLocalDbSnapshots()
            }
        } catch {
            // Offline or older server without /api/media/check-exists — keep local cache untouched
        }
    }

    public func loadDeviceFolders() async {
        loadingFolders = true
        defer { loadingFolders = false }
        await reconcileBackedUpMediaWithServer()
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            container.appLockManager.suppressNextLockOnce()
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        let (discovered, idsByFolder) = await Task.detached(priority: .userInitiated) {
            let folders = DeviceMediaScanner.discoverFolders()
            let ids = DeviceMediaScanner.listAssetIdsByFolder(bucketIds: folders.map(\.bucketId))
            return (folders, ids)
        }.value
        deviceFolders = discovered
        onDeviceFolderAssetIds = idsByFolder
        refreshLocalDbSnapshots()
    }

    public func selectPhotosTab(_ tab: PhotosSourceTab) {
        photosTab = tab
        if tab == .onDevice {
            Task {
                await loadDeviceFolders()
                if let selected = selectedOnDeviceFolder {
                    await openOnDeviceFolder(selected)
                }
            }
        }
    }

    public func openOnDeviceFolder(_ folder: DeviceMediaFolder) async {
        selectedOnDeviceFolder = folder
        loadingOnDeviceFolderItems = true
        await reconcileBackedUpMediaWithServer()
        let entries = await Task.detached(priority: .userInitiated) {
            DeviceMediaScanner.listAssetsInFolder(bucketId: folder.bucketId, includeVideos: true)
        }.value
        selectedOnDeviceFolder = DeviceMediaFolder(
            bucketId: folder.bucketId,
            displayName: folder.displayName,
            relativePath: folder.relativePath,
            itemCount: entries.count,
            coverAssetLocalId: entries.first?.localIdentifier ?? folder.coverAssetLocalId
        )
        onDeviceFolderItems = entries
        loadingOnDeviceFolderItems = false
        refreshLocalDbSnapshots()
    }

    public func closeOnDeviceFolder() {
        selectedOnDeviceFolder = nil
        onDeviceFolderItems = []
        Task { await loadDeviceFolders() }
    }

    public func setOnDeviceFolderAutoSync(_ folder: DeviceMediaFolder, enabled: Bool) {
        toggleBackupFolder(folder, enabled: enabled)
        if enabled {
            if !settings.backupSettings.autoBackupEnabled {
                settings.updateBackupSettings {
                    $0.autoBackupEnabled = true
                    $0.encryptAutoBackup = true
                }
            }
            container.mediaScanner.startObserving()
            triggerManualBackupScan()
            showToast("Syncing \"\(folder.displayName)\" to Piks")
        } else {
            showToast("Stopped auto-sync for \"\(folder.displayName)\"")
        }
    }

    public func syncOnDeviceFolderToPiks(_ folder: DeviceMediaFolder) {
        Task {
            let entries = await Task.detached(priority: .userInitiated) {
                DeviceMediaScanner.listAssetsInFolder(bucketId: folder.bucketId, includeVideos: true)
            }.value
            syncOnDeviceAssetsToPiks(entries, label: folder.displayName)
        }
    }

    public func syncOnDeviceAssetsToPiks(_ assets: [ScannedDeviceAsset], label: String? = nil) {
        guard !assets.isEmpty else { return }
        let shouldEncrypt = (user?.requireEncryption ?? true) || (user?.encryptByDefault ?? true) || settings.backupSettings.encryptAutoBackup
        if shouldEncrypt && !vault.isUnlocked() {
            if !vault.unlockFromAppLockLink() {
                showVaultUnlock = true
                showToast("Unlock your Vault to sync encrypted media to Piks")
                return
            }
        }
        let cfg = settings.backupSettings
        Task { [weak self] in
            guard let self else { return }
            await self.reconcileBackedUpMediaWithServer()
            let added = await Task.detached(priority: .userInitiated) { [container = self.container] () -> Int in
                let backedUp = container.database.getAllBackedUpIds()
                var newTasks: [UploadTaskEntity] = []
                for asset in assets {
                    if backedUp.contains(asset.localIdentifier) { continue }
                    if container.database.isAssetQueued(asset.localIdentifier) { continue }
                    newTasks.append(UploadTaskEntity(
                        uriString: "phasset://\(asset.localIdentifier)",
                        displayName: asset.displayName,
                        mimeType: asset.mimeType,
                        mediaType: asset.mediaType,
                        fileSize: asset.fileSize,
                        assetLocalId: asset.localIdentifier,
                        dateModifiedSec: asset.dateModifiedSec,
                        encrypt: shouldEncrypt,
                        compress: cfg.shouldCompress(mediaType: asset.mediaType),
                        albumId: nil,
                        origin: UploadOrigin.manual
                    ))
                }
                if !newTasks.isEmpty {
                    container.database.insertTasks(newTasks)
                    container.backupCoordinator.triggerQueueProcessing(force: true)
                }
                return newTasks.count
            }.value
            self.refreshLocalDbSnapshots()
            if added == 0 {
                self.showToast(label != nil ? "\"\(label!)\" is already synced to Piks" : "Already synced to Piks")
            } else {
                self.showToast("Syncing \(added) item\(added == 1 ? "" : "s") to Piks…")
            }
        }
    }

    public func requestPhotosPermissionAndEnableDefaultFolders() async {
        container.appLockManager.suppressNextLockOnce()
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await loadDeviceFolders()
        container.mediaScanner.startObserving()
        _ = container.backupCoordinator.scanAndEnqueueAutoBackup(triggerUpload: true)
    }

    public func toggleBackupFolder(_ folder: DeviceMediaFolder, enabled: Bool) {
        container.database.upsertBackupFolder(BackupFolderEntity(
            bucketId: folder.bucketId,
            displayName: folder.displayName,
            relativePath: folder.relativePath,
            enabled: enabled
        ))
        refreshLocalDbSnapshots()
    }

    public func triggerManualBackupScan() {
        Task.detached(priority: .userInitiated) { [container] in
            let added = container.backupCoordinator.scanAndEnqueueAutoBackup(triggerUpload: true)
            await MainActor.run { [weak self] in
                self?.showToast(added > 0 ? "Queued \(added) new item\(added == 1 ? "" : "s")" : "Everything is backed up")
            }
        }
    }

    public func scanLocalCleanup(clearSummary: Bool = true) async {
        scanningLocalCleanup = true
        if clearSummary {
            localCleanupSummary = nil
        }
        defer { scanningLocalCleanup = false }
        localCleanupScan = await Task.detached(priority: .userInitiated) { [container] in
            await container.localSpaceCleaner.scanReclaimable()
        }.value
    }

    public func runLocalCleanup() async {
        let targets = localCleanupScan.items
        guard !targets.isEmpty else { return }
        container.appLockManager.suppressNextLockOnce()
        localCleanupProgress = LocalCleanupProgress(processed: 0, total: targets.count, freedBytes: 0)
        let summary = await container.localSpaceCleaner.deleteItems(targets) { [weak self] prog in
            Task { @MainActor [weak self] in
                self?.localCleanupProgress = prog
            }
        }
        localCleanupProgress = nil
        localCleanupSummary = summary
        await scanLocalCleanup(clearSummary: false)
        showToast("Freed \(FormatUtils.formatBytes(summary.freedBytes))")
    }

    // MARK: - Profile, Appearance & Vault

    public func syncProfilePreferences() async {
        guard user != nil else { return }
        if let updated = try? await container.api.updateProfile(
            themePreference: settings.themeMode.rawValue,
            accentColor: settings.accentColorHex,
            gridDensity: settings.gridDensity.rawValue,
            albumGridColumns: settings.albumGridColumns,
            gridAspect: settings.gridAspect.rawValue,
            gridSpacing: settings.gridSpacing.rawValue,
            roundedGridCorners: settings.roundedGridCorners,
            mapTheme: settings.mapTheme.rawValue
        ) {
            user = updated
        }
    }

    public func toggleLightDarkTheme() {
        let next: ThemeMode = (settings.themeMode == .dark) ? .light : .dark
        settings.setThemeMode(next)
        Task { await syncProfilePreferences() }
    }

    public func updateDisplayName(_ name: String) async {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            user = try await container.api.updateProfile(displayName: clean)
            showToast("Display name updated")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func updateEncryptByDefault(_ enabled: Bool) async {
        do {
            user = try await container.api.updateProfile(encryptByDefault: enabled)
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func updateAutoLockMinutes(_ minutes: Int) async {
        do {
            user = try await container.api.updateProfile(autoLockMinutes: minutes)
            vault.updateAutoLockMinutes(minutes)
            showToast("Vault auto-lock updated")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func uploadAvatar(jpegData: Data) async {
        uploadingAvatar = true
        defer { uploadingAvatar = false }
        do {
            user = try await container.api.uploadAvatar(bytes: jpegData)
            showToast("Profile avatar updated")
        } catch {
            showToast("Avatar upload failed: \(error.localizedDescription)")
        }
    }

    public func deleteAvatar() async {
        do {
            user = try await container.api.deleteAvatar()
            showToast("Profile avatar removed")
        } catch {
            showToast("Failed: \(error.localizedDescription)")
        }
    }

    public func changePassword(current: String, newPassword: String) async -> String? {
        do {
            if let currentUser = user, currentUser.authKeyVersion == 1,
               let currentSaltB64 = currentUser.authKdfSaltB64, !currentSaltB64.isEmpty {
                let currentSalt = try PiksCryptoEngine.fromBase64(currentSaltB64)
                var currentDerived = try await Task.detached(priority: .userInitiated) {
                    try PiksCryptoEngine.deriveSplitKeys(password: current, salt: currentSalt)
                }.value
                defer { currentDerived.wipe() }

                let newSalt = PiksCryptoEngine.randomBytes(16)
                var nextDerived = try await Task.detached(priority: .userInitiated) {
                    try PiksCryptoEngine.deriveSplitKeys(password: newPassword, salt: newSalt)
                }.value
                defer { nextDerived.wipe() }

                var mk = vault.getMasterKeyCopy()
                if mk == nil {
                    let currentBundle: VaultKeyBundle?
                    if let cached = vault.bundle {
                        currentBundle = cached
                    } else {
                        currentBundle = try await container.api.getVaultKeyBundle()
                    }
                    if let bundle = currentBundle {
                        let curKek = currentDerived.vaultKek
                        mk = try await Task.detached(priority: .userInitiated) {
                            try PiksCryptoEngine.unwrapMasterKeyWithKek(bundle: bundle, vaultKek: curKek)
                        }.value
                    }
                }
                let vaultRotate: VaultRotatePassphrasePayload?
                if let masterKey = mk {
                    let nextKek = nextDerived.vaultKek
                    vaultRotate = try await Task.detached(priority: .userInitiated) {
                        try PiksCryptoEngine.rewrapMasterKeyWithKek(masterKey: masterKey, vaultKek: nextKek, kdfSalt: newSalt)
                    }.value
                } else {
                    vaultRotate = nil
                }

                if let updated = try await container.api.changePassword(
                    currentPassword: currentDerived.authKeyB64,
                    newPassword: nextDerived.authKeyB64,
                    authKeyVersion: 1,
                    authKdfSaltB64: PiksCryptoEngine.toBase64(newSalt),
                    vaultRotate: vaultRotate
                ) {
                    user = updated
                    await vault.refreshFromServer(autoLockMins: updated.autoLockMinutes)
                }
            } else if let masterKey = vault.getMasterKeyCopy() {
                let newSalt = PiksCryptoEngine.randomBytes(16)
                var nextDerived = try await Task.detached(priority: .userInitiated) {
                    try PiksCryptoEngine.deriveSplitKeys(password: newPassword, salt: newSalt)
                }.value
                defer { nextDerived.wipe() }
                let nextKek = nextDerived.vaultKek
                let vaultRotate = try await Task.detached(priority: .userInitiated) {
                    try PiksCryptoEngine.rewrapMasterKeyWithKek(masterKey: masterKey, vaultKek: nextKek, kdfSalt: newSalt)
                }.value
                if let updated = try await container.api.changePassword(
                    currentPassword: current,
                    newPassword: nextDerived.authKeyB64,
                    authKeyVersion: 1,
                    authKdfSaltB64: PiksCryptoEngine.toBase64(newSalt),
                    vaultRotate: vaultRotate
                ) {
                    user = updated
                    await vault.refreshFromServer(autoLockMins: updated.autoLockMinutes)
                }
            } else {
                try await container.api.changePassword(currentPassword: current, newPassword: newPassword)
            }
            showToast("Password & Vault key updated")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func lockVault() {
        vault.lockVault()
        refreshCacheStats()
        showToast("Vault locked")
    }

    public func handleVaultAction() {
        let hasAppLock = settings.appLockSettings.enabled && container.appLockManager.hasPin()
        switch vault.status {
        case .notSetup: showVaultSetup = true
        case .locked:
            if hasAppLock && vault.hasPersistedDeviceVaultKey() {
                isAppLocked = true
            } else {
                showVaultUnlock = true
            }
        case .unlocked:
            if hasAppLock {
                lockAppNow()
            } else {
                lockVault()
            }
        case .loading: break
        }
    }

    public func resetAccentColor() {
        settings.setAccentColorHex(SettingsStore.defaultAccentColorHex)
        Task { await syncProfilePreferences() }
        showToast("Accent color reset")
    }

    public func lockAppNow() {
        if settings.appLockSettings.enabled && container.appLockManager.hasPin() {
            vault.lockVault()
            refreshCacheStats()
            isAppLocked = true
        }
    }

    public func requestEnableBiometricVaultUnlock(_ enable: Bool) {
        if enable {
            if vault.isUnlocked() {
                if vault.enableBiometricVaultUnlock() {
                    showToast("\(container.appLockManager.biometryDisplayName()) Vault unlock enabled")
                }
            } else {
                pendingEnableBiometricVault = true
                showVaultUnlock = true
                showToast("Unlock your Vault once to enable \(container.appLockManager.biometryDisplayName())")
            }
        } else {
            pendingEnableBiometricVault = false
            vault.disableBiometricVaultUnlock()
            showToast("\(container.appLockManager.biometryDisplayName()) Vault unlock disabled")
        }
    }

    public func requestLinkVaultToAppLock(_ enable: Bool) {
        if enable {
            if vault.isUnlocked() {
                if vault.enableAppLockVaultLink() {
                    settings.updateAppLockSettings { $0.linkVaultUnlock = true }
                    showToast("Vault linked to App Lock")
                }
            } else {
                pendingEnableAppLockVaultLink = true
                showVaultUnlock = true
                showToast("Unlock your Vault once to link it with App Lock")
            }
        } else {
            pendingEnableAppLockVaultLink = false
            vault.disableAppLockVaultLink()
            settings.updateAppLockSettings { $0.linkVaultUnlock = false }
            showToast("Vault unlinked from App Lock")
        }
    }

    public func cancelVaultUnlock() {
        vaultUnlockGeneration += 1
        vaultUnlockSubmitting = false
        vaultUnlockStage = nil
        vaultUnlockError = nil
        showVaultUnlockOverlay = false
    }

    public func submitVaultUnlock(
        useRecoveryKey: Bool,
        passphrase: String,
        recoveryKey: String,
        enableBiometricsAfter: Bool
    ) {
        guard !vaultUnlockSubmitting else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        vaultUnlockGeneration += 1
        let gen = vaultUnlockGeneration
        vaultUnlockSubmitting = true
        vaultUnlockError = nil
        vaultUnlockStage = "Checking vault…"
        container.diagnostics.log("Vault", "Unlock requested (recovery=\(useRecoveryKey), section=\(section.rawValue))")

        // 15-second safety watchdog so unlock can never spin indefinitely
        DispatchQueue.main.asyncAfter(deadline: .now() + 15.0) { [weak self] in
            guard let self, self.vaultUnlockGeneration == gen, self.vaultUnlockSubmitting else { return }
            self.vaultUnlockGeneration += 1
            self.vaultUnlockSubmitting = false
            self.vaultUnlockStage = nil
            self.vaultUnlockError = "Unlock timed out. Check connection and try again."
            self.container.diagnostics.log("Vault", "Unlock timed out after 15s")
        }

        let deriveAndUnlock: (VaultKeyBundle) -> Void = { [weak self] bundle in
            guard let self, self.vaultUnlockGeneration == gen else { return }
            self.vaultUnlockStage = "Deriving key…"
            let kp = bundle.kdfParams
            self.container.diagnostics.log("Vault", "GCD Argon2id start (m=\(kp.memoryKiB)KiB, t=\(kp.timeCost), p=\(kp.parallelism))")

            DispatchQueue.global(qos: .userInitiated).async {
                let t0 = Date()
                do {
                    let mk: Data
                    if useRecoveryKey {
                        mk = try PiksCryptoEngine.unwrapMasterKeyWithRecovery(bundle: bundle, recoveryKeyText: recoveryKey)
                    } else {
                        mk = try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: bundle, passphrase: passphrase)
                    }
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    self.vault.installUnlockedMasterKey(mk, bundle: bundle)
                    DispatchQueue.main.async {
                        guard self.vaultUnlockGeneration == gen else { return }
                        self.container.diagnostics.log("Vault", "Unlocked in \(ms)ms from \(self.section.rawValue)")
                        self.vaultUnlockSubmitting = false
                        self.vaultUnlockStage = nil
                        self.showVaultUnlockOverlay = false

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            self.vault.commitUnlockedState()
                            self.onVaultUnlocked(enableBiometrics: !useRecoveryKey && enableBiometricsAfter)
                            self.showToast("Vault unlocked")
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard self.vaultUnlockGeneration == gen else { return }
                        self.vaultUnlockSubmitting = false
                        self.vaultUnlockStage = nil
                        self.vaultUnlockError = error.localizedDescription
                        self.container.diagnostics.log("Vault", "Unlock failed: \(error.localizedDescription)")
                    }
                }
            }
        }

        if let cached = vault.bundle {
            deriveAndUnlock(cached)
            return
        }

        // Fetch bundle directly via URLSession callback (independent of Swift cooperative pool) with 12s timeout
        vaultUnlockStage = "Fetching vault key…"
        let root = container.api.baseUrl()
        guard let url = URL(string: "\(root)/api/vault/key-bundle") else {
            vaultUnlockSubmitting = false
            vaultUnlockStage = nil
            vaultUnlockError = "Server URL is not configured"
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "GET"
        if let cookie = container.cookieStore.cookieHeader(for: url) {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        container.api.session.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, self.vaultUnlockGeneration == gen else { return }
                if let error {
                    self.vaultUnlockSubmitting = false
                    self.vaultUnlockStage = nil
                    self.vaultUnlockError = error.localizedDescription
                    return
                }
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let data,
                      let decoded = try? JSONDecoder().decode(VaultBundleResponse.self, from: data),
                      let fetched = decoded.bundle else {
                    self.vaultUnlockSubmitting = false
                    self.vaultUnlockStage = nil
                    self.vaultUnlockError = "Vault key bundle not available from server"
                    return
                }
                self.vault.setBundle(fetched)
                deriveAndUnlock(fetched)
            }
        }.resume()
    }

    public func submitVaultBiometricUnlock() {
        guard !vaultUnlockSubmitting else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let authed = await self.container.appLockManager.authenticateBiometrics(reason: "Unlock Piks Vault")
            guard authed else { return }
            let ok = await self.vault.unlockFromBiometricVault()
            if ok {
                self.container.appLockManager.playUnlockChime()
                self.showVaultUnlockOverlay = false
                self.onVaultUnlocked()
                self.showToast("Vault unlocked")
            } else {
                self.vaultUnlockError = "Biometric Vault key unavailable. Enter passphrase."
            }
        }
    }

    public func onVaultUnlocked(enableBiometrics: Bool = false) {
        // Finish deferred v0 -> v1 Split-Key migration if legacy account had a separate Vault passphrase
        if let legacyPw = pendingLegacyMigrationPassword,
           let currentUser = user,
           currentUser.hasPassword,
           currentUser.authKeyVersion == 0,
           let mk = vault.getMasterKeyCopy() {
            pendingLegacyMigrationPassword = nil
            Task { [weak self] in
                guard let self else { return }
                do {
                    let newSalt = PiksCryptoEngine.randomBytes(16)
                    var derived = try await Task.detached(priority: .userInitiated) {
                        try PiksCryptoEngine.deriveSplitKeys(password: legacyPw, salt: newSalt)
                    }.value
                    defer { derived.wipe() }
                    let kek = derived.vaultKek
                    let rotate = try await Task.detached(priority: .userInitiated) {
                        try PiksCryptoEngine.rewrapMasterKeyWithKek(masterKey: mk, vaultKek: kek, kdfSalt: newSalt)
                    }.value
                    let updated = try await self.container.api.migrateSplitKey(
                        currentPassword: legacyPw,
                        newPassword: derived.authKeyB64,
                        authKdfSaltB64: PiksCryptoEngine.toBase64(newSalt),
                        vaultRotate: rotate
                    )
                    self.user = updated
                    await self.vault.refreshFromServer(autoLockMins: updated.autoLockMinutes)
                } catch {
                    // Non-fatal; retries next login
                }
            }
        }

        if enableBiometrics || pendingEnableBiometricVault {
            pendingEnableBiometricVault = false
            _ = vault.enableBiometricVaultUnlock()
        }
        if pendingEnableAppLockVaultLink {
            pendingEnableAppLockVaultLink = false
            if vault.enableAppLockVaultLink() {
                settings.updateAppLockSettings { $0.linkVaultUnlock = true }
            }
        }

        // Warm metadata for already-loaded encrypted items on background GCD queue
        vault.warmDecryptedMetadata(for: items)

        let currentAlbums = albums + sharedAlbums
        let currentSection = section
        Task.detached(priority: .utility) { [container, vault] in
            let resumed = container.database.resumeVaultPaused()
            if resumed > 0 {
                container.backupCoordinator.triggerQueueProcessing(force: true)
            }
            for alb in currentAlbums where alb.isShared || alb.isSharedWithMe {
                _ = await vault.resolveAlbumShareKey(album: alb)
            }
            if currentSection == .places {
                await MainActor.run { [weak self] in
                    Task { await self?.loadPlaces() }
                }
            }
        }
    }

    public func unlockAppLockSuccess(playChime: Bool = true) {
        container.appLockManager.markUnlockedNow()
        if playChime {
            container.appLockManager.playUnlockChime()
        }
        isAppLocked = false
        // Unified unlock: unlocking App Lock always restores the Keychain-wrapped Vault key in one step
        if !vault.isUnlocked() && vault.hasPersistedDeviceVaultKey() {
            if vault.unlockFromAppLockLink() {
                onVaultUnlocked()
            }
        }
    }

    // MARK: - Admin

    public func loadAdminDashboard() async {
        guard user?.isAdmin == true else { return }
        adminLoading = true
        defer { adminLoading = false }
        async let ov = try? container.api.adminGetOverview()
        async let us = try? container.api.adminListUsers()
        async let st = try? container.api.adminGetStorage()
        async let cfg = try? container.api.adminGetSettings()
        adminOverview = await ov
        if let list = await us { adminUsers = list }
        adminStorage = await st
        adminSettings = await cfg
    }

    public func adminRetryStorageSync() async {
        do {
            let queued = try await container.api.adminRetrySync()
            showToast("Queued \(queued) sync job\(queued == 1 ? "" : "s")")
            await loadAdminDashboard()
        } catch {
            showToast("Retry sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    public func refreshCacheStats() {
        Task.detached(priority: .utility) { [container] in
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
            }
        }
    }

    public func setMaxCacheSizeMb(_ sizeMb: Int) {
        settings.setMaxCacheSizeMb(sizeMb)
        Task.detached(priority: .utility) { [container] in
            container.mediaCache.trimToMaxBytes()
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
                self?.showToast(sizeMb == 0 ? "Media disk cache turned off" : "Media cache limit updated")
            }
        }
    }

    public func setMaxThumbCacheSizeMb(_ sizeMb: Int) {
        settings.setMaxThumbCacheSizeMb(sizeMb)
        Task.detached(priority: .utility) { [container] in
            container.mediaCache.trimThumbToMaxBytes()
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
                self?.showToast(sizeMb == 0 ? "Thumbnail cache turned off" : "Thumbnail cache limit updated")
            }
        }
    }

    public func clearMediaCache() {
        container.prefetcher.clearFullMemoryCaches()
        Task.detached(priority: .utility) { [container] in
            container.mediaCache.clearMediaOnly()
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
                self?.showToast("Media cache cleared")
            }
        }
    }

    public func clearThumbCache() {
        container.prefetcher.clearThumbnailMemoryCaches()
        Task.detached(priority: .utility) { [container] in
            container.mediaCache.clearThumbCache()
            let nextStats = container.mediaCache.stats()
            await MainActor.run { [weak self] in
                self?.cacheStats = nextStats
                self?.showToast("Thumbnail cache cleared")
            }
        }
    }

    public func purchaseCloudPlan(tier: String, yearly: Bool) async {
        guard let pid = PiksCloudProductID.productId(tier: tier, yearly: yearly) else { return }
        container.appLockManager.suppressNextLockOnce()
        let ok = await billing.purchase(productId: pid, userUUIDString: user?.id)
        if ok {
            PiksHaptics.success()
            let (planName, storageLabel, fallbackMo, fallbackYr, accentHex): (String, String, String, String, UInt32) = {
                switch tier.lowercased() {
                case "starter": return ("Piks Cloud Starter", "50 GB", "$1.99", "$19.90", 0x0E7490)
                case "plus":    return ("Piks Cloud Plus", "100 GB", "$2.99", "$29.90", 0x2979FF)
                case "pro":     return ("Piks Cloud Pro", "250 GB", "$5.49", "$54.90", 0x6366F1)
                case "proplus": return ("Piks Cloud Pro+", "500 GB", "$7.99", "$79.90", 0x059669)
                case "max":     return ("Piks Cloud Max", "1 TB", "$10.99", "$109.90", 0xF59E0B)
                default:        return ("Piks Cloud", "Encrypted", "", "", 0x448AFF)
                }
            }()
            let storePrice = billing.product(for: pid)?.displayPrice ?? (yearly ? fallbackYr : fallbackMo)
            let cadence = yearly ? "year" : "month"
            recentSubscriptionThankYou = CloudSubscriptionThankYouInfo(
                tier: tier.lowercased(),
                planName: planName,
                storageLabel: storageLabel,
                priceLabel: storePrice.isEmpty ? "" : "\(storePrice) / \(cadence)",
                yearly: yearly,
                accentHex: accentHex
            )
            // Refresh profile to reflect updated server quota right away
            if let refreshed = try? await container.api.me() {
                user = refreshed
            }
        } else if let err = billing.lastError, !err.isEmpty {
            PiksHaptics.error()
        }
    }

    public func restoreCloudPurchases() async {
        let ok = await billing.restorePurchases()
        if ok {
            PiksHaptics.success()
            showToast("Purchases restored")
        }
    }

    public func showToast(
        _ message: String,
        undoLabel: String? = nil,
        durationMs: Int64 = 3400,
        onUndo: (() -> Void)? = nil
    ) {
        toastSeq += 1
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        activeToast = ToastBannerState(
            id: toastSeq,
            message: message,
            undoLabel: undoLabel,
            durationMs: durationMs,
            expiresAtMs: now + durationMs,
            onUndo: onUndo
        )
    }

    public func refreshLocalDbSnapshots() {
        let tasks = container.database.getAllTasks()
        uploadQueue = tasks
        pendingUploadCount = container.database.getPendingCount()
        let backedIds = container.database.getAllBackedUpIds()
        backedUpLocalIds = backedIds
        backedUpCount = backedIds.count
        activeUploadLocalIds = Set(tasks.compactMap { task in
            guard !UploadTaskStatus.isFinished(task.status) else { return nil }
            return task.assetLocalId
        })
        savedBackupFolders = container.database.getAllBackupFolders()
    }

    private func refreshUserProfile() async {
        if let me = try? await container.api.me() {
            user = me
            settings.saveCachedUserProfile(me, serverUrl: settings.serverUrl)
        }
    }

    private func refreshMediaAndProfileAfterUpload() async {
        await refreshUserProfile()
        if section == .photos || section == .albums {
            await loadMedia(reset: true)
        }
    }

    private func replaceMediaItem(_ updated: MediaItem) {
        if let idx = items.firstIndex(where: { $0.id == updated.id }) {
            items[idx] = updated
        }
        if section == .favorites && !updated.isFavorite {
            items.removeAll { $0.id == updated.id }
        }
        if var custom = customLightboxItems {
            if let idx = custom.firstIndex(where: { $0.id == updated.id }) {
                custom[idx] = updated
                customLightboxItems = custom
            }
        }
        if let idx = placesItems.firstIndex(where: { $0.id == updated.id }) {
            placesItems[idx] = updated
        }
        memories = memories.map { group in
            guard group.items.contains(where: { $0.id == updated.id }) else { return group }
            let nextItems = group.items.map { $0.id == updated.id ? updated : $0 }
            return MemoryYearGroup(year: group.year, yearsAgo: group.yearsAgo, items: nextItems)
        }
        let activeList = customLightboxItems ?? items
        if activeList.isEmpty {
            lightboxIndex = nil
            customLightboxItems = nil
        } else if let idx = lightboxIndex, idx >= activeList.count {
            lightboxIndex = activeList.count - 1
        }
    }

    private func sortAlbums(_ list: [AlbumSummary]) -> [AlbumSummary] {
        switch settings.albumSortMode {
        case .recent:
            return list.sorted { $0.updatedAt > $1.updatedAt }
        case .nameAsc:
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .mostItems:
            return list.sorted { $0.itemCount > $1.itemCount }
        }
    }

    private func startConnectivityMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if online && (wasOffline || self.serverUnreachable) && self.user != nil {
                    await self.retryConnection()
                }
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }
}
