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
    private let onCheckNotifications: (@Sendable () async -> Void)?

    private let lock = NSLock()
    private var runningTask: Task<Void, Never>? = nil
    private var graceBackgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    private var isWifi: Bool = true
    private var isOnline: Bool = true
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "com.piks.ios.backup.net")

    public init(
        db: PiksDatabase,
        settings: SettingsStore,
        pipeline: UploadPipeline,
        onUploadedMedia: @escaping @Sendable () -> Void,
        onCheckNotifications: (@Sendable () async -> Void)? = nil
    ) {
        self.db = db
        self.settings = settings
        self.pipeline = pipeline
        self.onUploadedMedia = onUploadedMedia
        self.onCheckNotifications = onCheckNotifications

        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let nextOnline = (path.status == .satisfied)
            let nextWifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            let shouldResume: Bool = self.lock.withLock {
                let wasOnline = self.isOnline
                let wasWifi = self.isWifi
                self.isOnline = nextOnline
                self.isWifi = nextWifi
                return nextOnline && ((!wasOnline) || (!wasWifi && nextWifi))
            }
            if shouldResume && self.db.getPendingCount() > 0 {
                self.triggerQueueProcessing(force: false)
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    deinit {
        pathMonitor.cancel()
    }

    public func cancelActiveUploads() {
        let existing: Task<Void, Never>? = lock.withLock {
            let t = runningTask
            runningTask = nil
            return t
        }
        existing?.cancel()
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
        let pending = db.getPendingCount()
        if pending > 0 || cfg.autoBackupEnabled {
            let req = BGProcessingTaskRequest(identifier: Self.uploadTaskIdentifier)
            req.requiresNetworkConnectivity = true
            req.requiresExternalPower = cfg.chargingOnly
            req.earliestBeginDate = Date(timeIntervalSinceNow: pending > 0 ? 15 : 60)
            try? BGTaskScheduler.shared.submit(req)
        }
        if cfg.autoBackupEnabled || onCheckNotifications != nil {
            let scanReq = BGAppRefreshTaskRequest(identifier: Self.scanTaskIdentifier)
            scanReq.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
            try? BGTaskScheduler.shared.submit(scanReq)
        }
    }

    /// Requests a UIKit background execution grace window (~30–180s) when transitioning to background
    /// so in-flight uploads finish cleanly instead of being immediately suspended by iOS.
    public func extendExecutionOnAppBackground() {
        scheduleBackgroundTasks()
        let pending = db.getPendingCount()
        guard pending > 0 || settings.backupSettings.autoBackupEnabled else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let existingId = self.lock.withLock { () -> UIBackgroundTaskIdentifier in
                let prev = self.graceBackgroundTaskId
                self.graceBackgroundTaskId = .invalid
                return prev
            }
            if existingId != .invalid {
                UIApplication.shared.endBackgroundTask(existingId)
            }

            let newId = UIApplication.shared.beginBackgroundTask(withName: "com.piks.ios.upload.grace") { [weak self] in
                guard let self else { return }
                self.db.resetInterruptedTasksToQueued()
                self.scheduleBackgroundTasks()
                let idToEnd = self.lock.withLock { () -> UIBackgroundTaskIdentifier in
                    let cur = self.graceBackgroundTaskId
                    self.graceBackgroundTaskId = .invalid
                    return cur
                }
                if idToEnd != .invalid {
                    DispatchQueue.main.async {
                        UIApplication.shared.endBackgroundTask(idToEnd)
                    }
                }
            }
            guard newId != .invalid else { return }
            self.lock.withLock { self.graceBackgroundTaskId = newId }

            let isRunning = self.lock.withLock { self.runningTask != nil }
            if !isRunning {
                self.triggerQueueProcessing(force: false, isBackground: true)
            }
            let activeTask = self.lock.withLock { self.runningTask }
            if let activeTask {
                await activeTask.value
            }
            self.scheduleBackgroundTasks()
            let idToEnd = self.lock.withLock { () -> UIBackgroundTaskIdentifier in
                let cur = self.graceBackgroundTaskId
                self.graceBackgroundTaskId = .invalid
                return cur
            }
            if idToEnd != .invalid {
                UIApplication.shared.endBackgroundTask(idToEnd)
            }
        }
    }

    public func triggerQueueProcessing(force: Bool = false, isBackground: Bool = false) {
        let alreadyRunning = lock.withLock { runningTask != nil }
        if alreadyRunning { return }

        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.runningTask = nil } }
            await self.drainQueue(force: force, maxItems: nil, timeBudgetSec: nil, isBackground: isBackground)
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

        let cachedRequireEnc = settings.loadCachedUserProfile(forServerUrl: settings.serverUrl)?.requireEncryption ?? true
        let effectiveEncrypt = cachedRequireEnc || cfg.encryptAutoBackup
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
                encrypt: effectiveEncrypt,
                compress: cfg.shouldCompress(mediaType: asset.mediaType),
                albumId: cfg.targetAlbumId.isEmpty ? nil : cfg.targetAlbumId,
                origin: UploadOrigin.autoBackup
            ))
        }
        if !newTasks.isEmpty {
            db.insertTasks(newTasks)
            scheduleBackgroundTasks()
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

    public static let maxConcurrentUploads = 4
    public static let maxBackgroundConcurrentUploads = 2

    @discardableResult
    private func drainQueue(
        force: Bool,
        maxItems: Int? = nil,
        timeBudgetSec: TimeInterval? = nil,
        isBackground: Bool = false
    ) async -> Int {
        PiksNotificationManager.shared.requestAuthorizationIfNeeded()
        // Recover any tasks orphaned by an earlier iOS suspension (keeps serverUploadId & uploadedBytes to resume!)
        db.resetInterruptedTasksToQueued()

        let cfg = settings.backupSettings
        let (online, wifi) = lock.withLock { (isOnline, isWifi) }
        if !force && !online { return 0 }

        var autoBackupAllowed = force || !cfg.wifiOnly || wifi
        if autoBackupAllowed && !force && (cfg.chargingOnly || cfg.batteryNotLow) {
            let (charging, lowBattery) = await MainActor.run {
                UIDevice.current.isBatteryMonitoringEnabled = true
                let isCharging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
                let lvl = UIDevice.current.batteryLevel
                let isLow = lvl >= 0 && lvl < 0.15
                return (isCharging, isLow)
            }
            if cfg.chargingOnly && !charging { autoBackupAllowed = false }
            if cfg.batteryNotLow && lowBattery { autoBackupAllowed = false }
        }

        let initialEligible = db.getRunnableTasks().filter { task in
            let isManual = (task.origin == UploadOrigin.manual || task.origin == UploadOrigin.share)
            return force || isManual || autoBackupAllowed
        }
        guard !initialEligible.isEmpty else { return 0 }

        let startedAt = Date()
        let stateLock = NSLock()
        var inFlightIds = Set<Int64>()
        var processedCount = 0
        var uploadedCount = 0
        var duplicateCount = 0
        var failedCount = 0
        var lastUploadedName: String? = nil

        let concurrencyCap = isBackground ? Self.maxBackgroundConcurrentUploads : Self.maxConcurrentUploads
        let workerCount = min(concurrencyCap, max(1, initialEligible.count))
        let allowAuto = autoBackupAllowed

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workerCount {
                group.addTask { [weak self] in
                    guard let self else { return }
                    while !Task.isCancelled {
                        if let budget = timeBudgetSec, Date().timeIntervalSince(startedAt) >= budget {
                            break
                        }
                        let claimed: UploadTaskEntity? = stateLock.withLock {
                            if let cap = maxItems, processedCount >= cap { return nil }
                            let runnable = self.db.getRunnableTasks().filter { task in
                                let isManual = (task.origin == UploadOrigin.manual || task.origin == UploadOrigin.share)
                                return (force || isManual || allowAuto) && !inFlightIds.contains(task.id)
                            }
                            guard let next = runnable.first else { return nil }
                            inFlightIds.insert(next.id)
                            processedCount += 1
                            return next
                        }
                        guard let nextTask = claimed else { break }

                        let outcome = await self.pipeline.execute(task: nextTask, preferBackgroundSession: isBackground)
                        let shouldRefresh: Bool = stateLock.withLock {
                            inFlightIds.remove(nextTask.id)
                            switch outcome {
                            case .uploaded:
                                uploadedCount += 1
                                lastUploadedName = nextTask.displayName
                                return (uploadedCount % concurrencyCap == 0)
                            case .duplicate:
                                duplicateCount += 1
                                return false
                            case .vaultLocked:
                                return false
                            case .retryableError, .permanentError:
                                failedCount += 1
                                return false
                            }
                        }

                        if shouldRefresh {
                            self.onUploadedMedia()
                        }
                        if case .retryableError = outcome {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                        }
                    }
                }
            }
        }

        let (finalUploaded, finalDup, finalFailed, finalSingleName) = stateLock.withLock {
            (uploadedCount, duplicateCount, failedCount, lastUploadedName)
        }
        if finalUploaded > 0 {
            onUploadedMedia()
        }
        if finalUploaded > 0 || finalFailed > 0 {
            PiksNotificationManager.shared.notifyUploadComplete(
                uploaded: finalUploaded,
                skippedDuplicates: finalDup,
                failed: finalFailed,
                singleFilename: finalUploaded == 1 ? finalSingleName : nil
            )
        }
        return finalUploaded
    }

    private func handleUploadProcessingTask(_ task: BGProcessingTask) {
        scheduleBackgroundTasks()
        let work = Task { [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }
            _ = self.scanAndEnqueueAutoBackup(triggerUpload: false)
            let uploaded = await self.drainQueue(force: false, maxItems: nil, timeBudgetSec: nil, isBackground: true)
            self.settings.recordBackgroundRun(uploadedCount: uploaded)
            if self.db.getPendingCount() > 0 {
                self.scheduleBackgroundTasks()
            }
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { [weak self] in
            work.cancel()
            self?.db.resetInterruptedTasksToQueued()
            self?.scheduleBackgroundTasks()
        }
    }

    private func handleScanRefreshTask(_ task: BGAppRefreshTask) {
        scheduleBackgroundTasks()
        let work = Task { [weak self] in
            guard let self else {
                task.setTaskCompleted(success: false)
                return
            }
            if let checkNotifs = self.onCheckNotifications {
                await checkNotifs()
            }
            _ = self.scanAndEnqueueAutoBackup(triggerUpload: false)
            // Actively upload a quick batch inside BGAppRefreshTask (~20s budget) so new photos
            // back up throughout the day instead of waiting for overnight BGProcessingTask!
            let uploaded = await self.drainQueue(force: false, maxItems: 6, timeBudgetSec: 20, isBackground: true)
            self.settings.recordBackgroundRun(uploadedCount: uploaded)
            if self.db.getPendingCount() > 0 {
                self.scheduleBackgroundTasks()
            }
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { [weak self] in
            work.cancel()
            self?.db.resetInterruptedTasksToQueued()
            self?.scheduleBackgroundTasks()
        }
    }
}
