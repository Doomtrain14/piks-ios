import Foundation
import BackgroundTasks
import Network
import Photos
import UIKit
import PiksCore

public struct BackupDiagnosticBanner: Equatable, Sendable {
    public enum Severity: Equatable, Sendable { case info, warning, error }
    public let title: String
    public let detail: String
    public let severity: Severity
}

/// Coordinates foreground queue execution, PhotoKit auto-backup scans,
/// and iOS BGProcessingTask / BGAppRefreshTask background scheduling.
public final class BackgroundBackupCoordinator: @unchecked Sendable {
    public static let uploadTaskIdentifier = "com.piks.ios.backup.upload"
    public static let scanTaskIdentifier = "com.piks.ios.backup.scan"

    private let db: PiksDatabase
    private let settings: SettingsStore
    private let pipeline: UploadPipeline
    private let onUploadedMedia: @Sendable () -> Void

    private let lock = NSLock()
    private var runningTask: Task<Void, Never>? = nil
    private var isWifi: Bool = true
    private var isOnline: Bool = true
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.piks.ios.backup.net")

    public init(
        db: PiksDatabase,
        settings: SettingsStore,
        pipeline: UploadPipeline,
        onUploadedMedia: @escaping @Sendable () -> Void
    ) {
        self.db = db
        self.settings = settings
        self.pipeline = pipeline
        self.onUploadedMedia = onUploadedMedia

        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock {
                self.isOnline = (path.status == .satisfied)
                self.isWifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    deinit {
        pathMonitor.cancel()
    }

    public func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.uploadTaskIdentifier, using: nil) { [weak self] task in
            guard let processing = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleUploadProcessingTask(processing)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.scanTaskIdentifier, using: nil) { [weak self] task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleScanRefreshTask(refresh)
        }
    }

    public func scheduleBackgroundTasks() {
        let cfg = settings.backupSettings
        if db.getPendingCount() > 0 || cfg.autoBackupEnabled {
            let req = BGProcessingTaskRequest(identifier: Self.uploadTaskIdentifier)
            req.requiresNetworkConnectivity = true
            req.requiresExternalPower = cfg.chargingOnly
            req.earliestBeginDate = Date(timeIntervalSinceNow: 60)
            try? BGTaskScheduler.shared.submit(req)
        }
        if cfg.autoBackupEnabled {
            let scanReq = BGAppRefreshTaskRequest(identifier: Self.scanTaskIdentifier)
            scanReq.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
            try? BGTaskScheduler.shared.submit(scanReq)
        }
    }

    public func triggerQueueProcessing(force: Bool = false) {
        let alreadyRunning = lock.withLock { runningTask != nil }
        if alreadyRunning { return }

        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.runningTask = nil } }
            await self.drainQueue(force: force)
        }
        lock.withLock { runningTask = task }
    }

    @discardableResult
    public func scanAndEnqueueAutoBackup(triggerUpload: Bool = true) -> Int {
        let cfg = settings.backupSettings
        guard cfg.autoBackupEnabled else { return 0 }
        let enabledBuckets = db.getEnabledBackupBucketIds()
        guard !enabledBuckets.isEmpty else { return 0 }

        let alreadyBackedUp = db.getAllBackedUpIds()
        let candidates = DeviceMediaScanner.scanUnbackedUpAssets(
            enabledBucketIds: enabledBuckets,
            includeVideos: cfg.includeVideos,
            alreadyBackedUpIds: alreadyBackedUp
        )

        var newTasks: [UploadTaskEntity] = []
        for asset in candidates {
            if db.isAssetQueued(asset.localIdentifier) { continue }
            newTasks.append(UploadTaskEntity(
                uriString: "phasset://\(asset.localIdentifier)",
                displayName: asset.displayName,
                mimeType: asset.mimeType,
                mediaType: asset.mediaType,
                fileSize: asset.fileSize,
                assetLocalId: asset.localIdentifier,
                dateModifiedSec: asset.dateModifiedSec,
                encrypt: cfg.encryptAutoBackup,
                compress: cfg.shouldCompress(mediaType: asset.mediaType),
                albumId: cfg.targetAlbumId.isEmpty ? nil : cfg.targetAlbumId,
                origin: UploadOrigin.autoBackup
            ))
        }
        if !newTasks.isEmpty {
            db.insertTasks(newTasks)
        }
        settings.setLastScanEpochMs(Int64(Date().timeIntervalSince1970 * 1000))
        if triggerUpload && (!newTasks.isEmpty || db.getPendingCount() > 0) {
            triggerQueueProcessing(force: false)
        }
        return newTasks.count
    }

    public func evaluateDiagnosticBanner(
        pendingCount: Int,
        pausedVaultCount: Int,
        failedCount: Int,
        enabledFolderCount: Int
    ) -> BackupDiagnosticBanner? {
        let cfg = settings.backupSettings
        let photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

        if pausedVaultCount > 0 {
            return BackupDiagnosticBanner(
                title: "\(pausedVaultCount) encrypted upload\(pausedVaultCount == 1 ? "" : "s") paused",
                detail: "Unlock your Vault or enable Background Keychain Persistence in Backup settings.",
                severity: .warning
            )
        }
        if failedCount > 0 {
            return BackupDiagnosticBanner(
                title: "\(failedCount) upload\(failedCount == 1 ? "" : "s") failed",
                detail: "Check your server connection and tap Retry Failed.",
                severity: .error
            )
        }
        if cfg.autoBackupEnabled && photoStatus != .authorized && photoStatus != .limited {
            return BackupDiagnosticBanner(
                title: "Photo Library permission required",
                detail: "Grant Photos access in iOS Settings so Auto Backup can scan new photos and videos.",
                severity: .warning
            )
        }
        if cfg.autoBackupEnabled && enabledFolderCount == 0 {
            return BackupDiagnosticBanner(
                title: "No backup albums selected",
                detail: "Enable at least one iOS album (e.g. Recents) in Auto Backup settings.",
                severity: .info
            )
        }
        let (online, wifi) = lock.withLock { (isOnline, isWifi) }
        if pendingCount > 0 && !online {
            return BackupDiagnosticBanner(
                title: "Waiting for network",
                detail: "\(pendingCount) item\(pendingCount == 1 ? "" : "s") queued — uploads resume automatically when online.",
                severity: .info
            )
        }
        if pendingCount > 0 && cfg.wifiOnly && !wifi {
            return BackupDiagnosticBanner(
                title: "Waiting for Wi-Fi",
                detail: "\(pendingCount) item\(pendingCount == 1 ? "" : "s") waiting because Wi-Fi Only is enabled.",
                severity: .info
            )
        }
        return nil
    }

    private func drainQueue(force: Bool) async {
        let cfg = settings.backupSettings
        var uploadedAny = false

        while !Task.isCancelled {
            let tasks = db.getRunnableTasks()
            guard !tasks.isEmpty else { break }

            let nextTask = tasks[0]
            let isManual = (nextTask.origin == UploadOrigin.manual || nextTask.origin == UploadOrigin.share)

            if !force && !isManual {
                let (online, wifi) = lock.withLock { (isOnline, isWifi) }
                if !online { break }
                if cfg.wifiOnly && !wifi { break }
                if cfg.chargingOnly {
                    let charging = await MainActor.run {
                        UIDevice.current.isBatteryMonitoringEnabled = true
                        return UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
                    }
                    if !charging { break }
                }
                if cfg.batteryNotLow {
                    let low = await MainActor.run {
                        UIDevice.current.isBatteryMonitoringEnabled = true
                        let lvl = UIDevice.current.batteryLevel
                        return lvl >= 0 && lvl < 0.15
                    }
                    if low { break }
                }
            }

            let outcome = await pipeline.execute(task: nextTask)
            switch outcome {
            case .uploaded:
                uploadedAny = true
            case .duplicate:
                break
            case .vaultLocked:
                // Pause remaining encrypted tasks gracefully
                continue
            case .retryableError:
                // Avoid tight retry loop
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                break
            case .permanentError:
                break
            }
        }

        if uploadedAny {
            onUploadedMedia()
        }
    }

    private func handleUploadProcessingTask(_ task: BGProcessingTask) {
        scheduleBackgroundTasks()
        let work = Task { [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }
            _ = self.scanAndEnqueueAutoBackup(triggerUpload: false)
            await self.drainQueue(force: false)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    private func handleScanRefreshTask(_ task: BGAppRefreshTask) {
        scheduleBackgroundTasks()
        let work = Task { [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }
            let added = self.scanAndEnqueueAutoBackup(triggerUpload: false)
            if added > 0 {
                self.scheduleBackgroundTasks()
            }
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}
