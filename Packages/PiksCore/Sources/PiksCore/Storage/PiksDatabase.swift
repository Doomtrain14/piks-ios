import Foundation
import SQLite3

public enum UploadTaskStatus {
    public static let queued = "QUEUED"
    public static let hashing = "HASHING"
    public static let compressing = "COMPRESSING"
    public static let encrypting = "ENCRYPTING"
    public static let uploading = "UPLOADING"
    public static let pausedVaultLocked = "PAUSED_VAULT_LOCKED"
    public static let done = "DONE"
    public static let duplicate = "DUPLICATE"
    public static let failed = "FAILED"
    public static let cancelled = "CANCELLED"

    public static func isFinished(_ status: String) -> Bool {
        status == done || status == duplicate || status == cancelled
    }
}

public enum UploadOrigin {
    public static let manual = "MANUAL"
    public static let autoBackup = "AUTO_BACKUP"
    public static let share = "SHARE"
}

public struct UploadTaskEntity: Equatable, Identifiable, Sendable {
    public var id: Int64
    public var uriString: String
    public var displayName: String
    public var mimeType: String
    public var mediaType: String // "photo" | "video"
    public var fileSize: Int64
    public var assetLocalId: String?
    public var dateModifiedSec: Int64
    public var encrypt: Bool
    public var compress: Bool
    public var albumId: String?
    public var origin: String
    public var status: String
    public var progress: Int
    public var serverUploadId: String?
    public var uploadedBytes: Int64
    public var totalBytes: Int64
    public var contentHash: String?
    public var errorMessage: String?
    public var retryCount: Int
    public var isLocalCacheCopy: Bool
    public var createdAtMs: Int64
    public var updatedAtMs: Int64

    public init(
        id: Int64 = 0,
        uriString: String,
        displayName: String,
        mimeType: String,
        mediaType: String,
        fileSize: Int64,
        assetLocalId: String? = nil,
        dateModifiedSec: Int64 = 0,
        encrypt: Bool = false,
        compress: Bool = false,
        albumId: String? = nil,
        origin: String = UploadOrigin.manual,
        status: String = UploadTaskStatus.queued,
        progress: Int = 0,
        serverUploadId: String? = nil,
        uploadedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        contentHash: String? = nil,
        errorMessage: String? = nil,
        retryCount: Int = 0,
        isLocalCacheCopy: Bool = false,
        createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.uriString = uriString
        self.displayName = displayName
        self.mimeType = mimeType
        self.mediaType = mediaType
        self.fileSize = fileSize
        self.assetLocalId = assetLocalId
        self.dateModifiedSec = dateModifiedSec
        self.encrypt = encrypt
        self.compress = compress
        self.albumId = albumId
        self.origin = origin
        self.status = status
        self.progress = progress
        self.serverUploadId = serverUploadId
        self.uploadedBytes = uploadedBytes
        self.totalBytes = totalBytes
        self.contentHash = contentHash
        self.errorMessage = errorMessage
        self.retryCount = retryCount
        self.isLocalCacheCopy = isLocalCacheCopy
        self.createdAtMs = createdAtMs
        self.updatedAtMs = updatedAtMs
    }
}

public enum UploadQueueOrdering {
    public static func sortForDisplay(_ tasks: [UploadTaskEntity]) -> [UploadTaskEntity] {
        var active: [UploadTaskEntity] = []
        var finished: [UploadTaskEntity] = []
        for t in tasks {
            if UploadTaskStatus.isFinished(t.status) {
                finished.append(t)
            } else {
                active.append(t)
            }
        }
        return active + finished
    }
}

public struct BackedUpMediaEntity: Equatable, Sendable {
    public let assetLocalId: String
    public let contentHash: String
    public let serverMediaId: String?
    public let fileSize: Int64
    public let dateModifiedSec: Int64
    public let backedUpAtMs: Int64

    public init(
        assetLocalId: String,
        contentHash: String,
        serverMediaId: String? = nil,
        fileSize: Int64,
        dateModifiedSec: Int64,
        backedUpAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.assetLocalId = assetLocalId
        self.contentHash = contentHash
        self.serverMediaId = serverMediaId
        self.fileSize = fileSize
        self.dateModifiedSec = dateModifiedSec
        self.backedUpAtMs = backedUpAtMs
    }
}

public struct BackupFolderEntity: Equatable, Identifiable, Sendable {
    public let bucketId: String
    public let displayName: String
    public let relativePath: String
    public let enabled: Bool

    public var id: String { bucketId }

    public init(bucketId: String, displayName: String, relativePath: String = "", enabled: Bool = true) {
        self.bucketId = bucketId
        self.displayName = displayName
        self.relativePath = relativePath
        self.enabled = enabled
    }
}

public struct MediaUploadMetaEntity: Equatable, Sendable {
    public let serverMediaId: String
    public let uploadQuality: String
    public let originalSizeBytes: Int64
    public let uploadedSizeBytes: Int64
    public let recordedAtMs: Int64

    public init(
        serverMediaId: String,
        uploadQuality: String,
        originalSizeBytes: Int64,
        uploadedSizeBytes: Int64,
        recordedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.serverMediaId = serverMediaId
        self.uploadQuality = uploadQuality
        self.originalSizeBytes = originalSizeBytes
        self.uploadedSizeBytes = uploadedSizeBytes
        self.recordedAtMs = recordedAtMs
    }
}

public struct LocalSearchIndexEntity: Equatable, Sendable {
    public let mediaId: String
    public let modelId: String
    public let embeddingInt8: Data?
    public let ocrText: String
    public let updatedAt: String
    public let syncedToServer: Bool

    public init(
        mediaId: String,
        modelId: String,
        embeddingInt8: Data?,
        ocrText: String,
        updatedAt: String,
        syncedToServer: Bool = false
    ) {
        self.mediaId = mediaId
        self.modelId = modelId
        self.embeddingInt8 = embeddingInt8
        self.ocrText = ocrText
        self.updatedAt = updatedAt
        self.syncedToServer = syncedToServer
    }
}

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe SQLite3 database mirroring Android's Room PiksDatabase (4 tables).
/// Lives in the shared App Group container so PiksShareExtension can enqueue directly.
public final class PiksDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    public let dbURL: URL

    public var onChange: (@Sendable () -> Void)?

    public init(dbURL: URL) throws {
        self.dbURL = dbURL
        try FileManager.default.createDirectory(
            at: dbURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(dbURL.path, &db, flags, nil)
        guard rc == SQLITE_OK else {
            throw NSError(domain: "PiksDatabase", code: Int(rc))
        }
        exec("PRAGMA journal_mode = WAL;")
        exec("PRAGMA busy_timeout = 5000;")
        createTables()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public static func defaultURL() -> URL {
        if let groupURL = PiksCoreInfo.resolveSharedContainerURL() {
            return groupURL.appendingPathComponent("piks_ios.sqlite")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("Piks/piks_ios.sqlite")
    }

    private func createTables() {
        exec("""
        CREATE TABLE IF NOT EXISTS upload_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            uriString TEXT NOT NULL,
            displayName TEXT NOT NULL,
            mimeType TEXT NOT NULL,
            mediaType TEXT NOT NULL,
            fileSize INTEGER NOT NULL,
            assetLocalId TEXT,
            dateModifiedSec INTEGER NOT NULL DEFAULT 0,
            encrypt INTEGER NOT NULL DEFAULT 0,
            compress INTEGER NOT NULL DEFAULT 0,
            albumId TEXT,
            origin TEXT NOT NULL DEFAULT 'MANUAL',
            status TEXT NOT NULL DEFAULT 'QUEUED',
            progress INTEGER NOT NULL DEFAULT 0,
            serverUploadId TEXT,
            uploadedBytes INTEGER NOT NULL DEFAULT 0,
            totalBytes INTEGER NOT NULL DEFAULT 0,
            contentHash TEXT,
            errorMessage TEXT,
            retryCount INTEGER NOT NULL DEFAULT 0,
            isLocalCacheCopy INTEGER NOT NULL DEFAULT 0,
            createdAtMs INTEGER NOT NULL,
            updatedAtMs INTEGER NOT NULL
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS backed_up_media (
            assetLocalId TEXT NOT NULL PRIMARY KEY,
            contentHash TEXT NOT NULL,
            serverMediaId TEXT,
            fileSize INTEGER NOT NULL,
            dateModifiedSec INTEGER NOT NULL,
            backedUpAtMs INTEGER NOT NULL
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS backup_folders (
            bucketId TEXT NOT NULL PRIMARY KEY,
            displayName TEXT NOT NULL,
            relativePath TEXT NOT NULL DEFAULT '',
            enabled INTEGER NOT NULL DEFAULT 1
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS media_upload_meta (
            serverMediaId TEXT NOT NULL PRIMARY KEY,
            uploadQuality TEXT NOT NULL,
            originalSizeBytes INTEGER NOT NULL,
            uploadedSizeBytes INTEGER NOT NULL,
            recordedAtMs INTEGER NOT NULL
        );
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS search_index (
            mediaId TEXT NOT NULL PRIMARY KEY,
            modelId TEXT NOT NULL,
            embeddingInt8 BLOB,
            ocrText TEXT NOT NULL DEFAULT '',
            updatedAt TEXT NOT NULL,
            syncedToServer INTEGER NOT NULL DEFAULT 0
        );
        """)
    }

    // MARK: - Upload Queue

    public func getAllTasks() -> [UploadTaskEntity] {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        SELECT id, uriString, displayName, mimeType, mediaType, fileSize, assetLocalId,
               dateModifiedSec, encrypt, compress, albumId, origin, status, progress,
               serverUploadId, uploadedBytes, totalBytes, contentHash, errorMessage,
               retryCount, isLocalCacheCopy, createdAtMs, updatedAtMs
        FROM upload_queue
        ORDER BY
            CASE WHEN status IN ('DONE', 'DUPLICATE', 'CANCELLED') THEN 1 ELSE 0 END ASC,
            CASE WHEN status IN ('DONE', 'DUPLICATE', 'CANCELLED') THEN updatedAtMs ELSE createdAtMs END DESC,
            id ASC
        LIMIT 200;
        """
        var stmt: OpaquePointer?
        var out: [UploadTaskEntity] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(readUploadTask(stmt!))
            }
        }
        return out
    }

    public func getPendingCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT COUNT(*) FROM upload_queue WHERE status IN ('QUEUED','HASHING','COMPRESSING','ENCRYPTING','UPLOADING');"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int(stmt, 0))
            }
        }
        return 0
    }

    public func getRunnableTasks() -> [UploadTaskEntity] {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        SELECT id, uriString, displayName, mimeType, mediaType, fileSize, assetLocalId,
               dateModifiedSec, encrypt, compress, albumId, origin, status, progress,
               serverUploadId, uploadedBytes, totalBytes, contentHash, errorMessage,
               retryCount, isLocalCacheCopy, createdAtMs, updatedAtMs
        FROM upload_queue
        WHERE status IN ('QUEUED','HASHING','COMPRESSING','ENCRYPTING','UPLOADING')
        ORDER BY CASE WHEN origin = 'MANUAL' OR origin = 'SHARE' THEN 0 ELSE 1 END, createdAtMs ASC;
        """
        var stmt: OpaquePointer?
        var out: [UploadTaskEntity] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(readUploadTask(stmt!))
            }
        }
        return out
    }

    /// Resets any tasks orphaned in mid-flight states (HASHING/COMPRESSING/ENCRYPTING/UPLOADING)
    /// back to QUEUED while preserving `serverUploadId` and `uploadedBytes` for exact byte-offset resumption.
    @discardableResult
    public func resetInterruptedTasksToQueued() -> Int {
        lock.lock()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        exec("UPDATE upload_queue SET status = 'QUEUED', updatedAtMs = \(now) WHERE status IN ('HASHING','COMPRESSING','ENCRYPTING','UPLOADING');")
        let changed = Int(sqlite3_changes(db))
        lock.unlock()
        if changed > 0 { onChange?() }
        return changed
    }

    public func isAssetQueued(_ assetLocalId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT 1 FROM upload_queue WHERE assetLocalId = ? AND status IN ('QUEUED','HASHING','COMPRESSING','ENCRYPTING','UPLOADING','PAUSED_VAULT_LOCKED') LIMIT 1;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, assetLocalId)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
        return false
    }

    /// Returns canonical local file paths referenced by any non-finished task in `upload_queue`
    /// so shared-inbox scanning and discard actions never double-enqueue or delete queued files.
    public func getTrackedLocalFilePaths() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT uriString FROM upload_queue WHERE status NOT IN ('DONE','DUPLICATE','CANCELLED');"
        var stmt: OpaquePointer?
        var paths = Set<String>()
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let raw = colText(stmt!, 0), !raw.isEmpty else { continue }
                let fileURL: URL?
                if let parsed = URL(string: raw), parsed.isFileURL {
                    fileURL = parsed
                } else if raw.hasPrefix("/") {
                    fileURL = URL(fileURLWithPath: raw)
                } else {
                    fileURL = nil
                }
                if let fileURL {
                    paths.insert(fileURL.resolvingSymlinksInPath().standardizedFileURL.path)
                }
            }
        }
        return paths
    }

    @discardableResult
    public func insertTask(_ task: UploadTaskEntity) -> Int64 {
        lock.lock()
        let rowId = insertTaskLocked(task)
        lock.unlock()
        onChange?()
        return rowId
    }

    public func insertTasks(_ tasks: [UploadTaskEntity]) {
        guard !tasks.isEmpty else { return }
        lock.lock()
        for t in tasks { _ = insertTaskLocked(t) }
        lock.unlock()
        onChange?()
    }

    private func insertTaskLocked(_ t: UploadTaskEntity) -> Int64 {
        let sql = """
        INSERT INTO upload_queue (
            uriString, displayName, mimeType, mediaType, fileSize, assetLocalId,
            dateModifiedSec, encrypt, compress, albumId, origin, status, progress,
            serverUploadId, uploadedBytes, totalBytes, contentHash, errorMessage,
            retryCount, isLocalCacheCopy, createdAtMs, updatedAtMs
        ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, t.uriString)
        bindText(stmt, 2, t.displayName)
        bindText(stmt, 3, t.mimeType)
        bindText(stmt, 4, t.mediaType)
        sqlite3_bind_int64(stmt, 5, t.fileSize)
        bindOptText(stmt, 6, t.assetLocalId)
        sqlite3_bind_int64(stmt, 7, t.dateModifiedSec)
        sqlite3_bind_int(stmt, 8, t.encrypt ? 1 : 0)
        sqlite3_bind_int(stmt, 9, t.compress ? 1 : 0)
        bindOptText(stmt, 10, t.albumId)
        bindText(stmt, 11, t.origin)
        bindText(stmt, 12, t.status)
        sqlite3_bind_int(stmt, 13, Int32(t.progress))
        bindOptText(stmt, 14, t.serverUploadId)
        sqlite3_bind_int64(stmt, 15, t.uploadedBytes)
        sqlite3_bind_int64(stmt, 16, t.totalBytes)
        bindOptText(stmt, 17, t.contentHash)
        bindOptText(stmt, 18, t.errorMessage)
        sqlite3_bind_int(stmt, 19, Int32(t.retryCount))
        sqlite3_bind_int(stmt, 20, t.isLocalCacheCopy ? 1 : 0)
        sqlite3_bind_int64(stmt, 21, t.createdAtMs)
        sqlite3_bind_int64(stmt, 22, t.updatedAtMs)
        sqlite3_step(stmt)
        return sqlite3_last_insert_rowid(db)
    }

    public func updateProgress(
        id: Int64,
        status: String,
        progress: Int,
        uploadedBytes: Int64 = 0,
        totalBytes: Int64 = 0,
        serverUploadId: String? = nil,
        contentHash: String? = nil,
        errorMessage: String? = nil
    ) {
        lock.lock()
        let sql = """
        UPDATE upload_queue
        SET status = ?,
            progress = ?,
            uploadedBytes = ?,
            totalBytes = CASE WHEN ? > 0 THEN ? ELSE totalBytes END,
            serverUploadId = COALESCE(?, serverUploadId),
            contentHash = COALESCE(?, contentHash),
            errorMessage = ?,
            updatedAtMs = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, status)
            sqlite3_bind_int(stmt, 2, Int32(progress))
            sqlite3_bind_int64(stmt, 3, uploadedBytes)
            sqlite3_bind_int64(stmt, 4, totalBytes)
            sqlite3_bind_int64(stmt, 5, totalBytes)
            bindOptText(stmt, 6, serverUploadId)
            bindOptText(stmt, 7, contentHash)
            bindOptText(stmt, 8, errorMessage)
            sqlite3_bind_int64(stmt, 9, Int64(Date().timeIntervalSince1970 * 1000))
            sqlite3_bind_int64(stmt, 10, id)
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    @discardableResult
    public func requeueFailedAndPaused() -> Int {
        lock.lock()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let sql = "UPDATE upload_queue SET status = 'QUEUED', errorMessage = NULL, retryCount = retryCount + 1, updatedAtMs = ? WHERE status IN ('FAILED', 'PAUSED_VAULT_LOCKED');"
        var stmt: OpaquePointer?
        var changed = 0
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, now)
            sqlite3_step(stmt)
            changed = Int(sqlite3_changes(db))
        }
        lock.unlock()
        if changed > 0 { onChange?() }
        return changed
    }

    public func retryTask(id: Int64) {
        lock.lock()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let sql = "UPDATE upload_queue SET status = 'QUEUED', errorMessage = NULL, retryCount = retryCount + 1, updatedAtMs = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, now)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    @discardableResult
    public func resumeVaultPaused() -> Int {
        lock.lock()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let sql = "UPDATE upload_queue SET status = 'QUEUED', errorMessage = NULL, updatedAtMs = ? WHERE status = 'PAUSED_VAULT_LOCKED';"
        var stmt: OpaquePointer?
        var changed = 0
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, now)
            sqlite3_step(stmt)
            changed = Int(sqlite3_changes(db))
        }
        lock.unlock()
        if changed > 0 { onChange?() }
        return changed
    }

    public func cancelTask(id: Int64) {
        lock.lock()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let sql = "UPDATE upload_queue SET status = 'CANCELLED', updatedAtMs = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, now)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    public func clearCompletedTasks() {
        lock.lock()
        exec("DELETE FROM upload_queue WHERE status IN ('DONE','DUPLICATE','CANCELLED');")
        lock.unlock()
        onChange?()
    }

    public func clearAllTasks() {
        lock.lock()
        exec("DELETE FROM upload_queue;")
        lock.unlock()
        onChange?()
    }

    // MARK: - Backed Up Media

    public func getAllBackedUpIds() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        var out = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT assetLocalId FROM backed_up_media;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let s = colText(stmt!, 0) { out.insert(s) }
            }
        }
        return out
    }

    public func getAllBackedUpEntries() -> [BackedUpMediaEntity] {
        lock.lock()
        defer { lock.unlock() }
        var out: [BackedUpMediaEntity] = []
        let sql = "SELECT assetLocalId, contentHash, serverMediaId, fileSize, dateModifiedSec, backedUpAtMs FROM backed_up_media;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(BackedUpMediaEntity(
                    assetLocalId: colText(stmt!, 0) ?? "",
                    contentHash: colText(stmt!, 1) ?? "",
                    serverMediaId: colText(stmt!, 2),
                    fileSize: sqlite3_column_int64(stmt, 3),
                    dateModifiedSec: sqlite3_column_int64(stmt, 4),
                    backedUpAtMs: sqlite3_column_int64(stmt, 5)
                ))
            }
        }
        return out
    }

    public func getBackedUpCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM backed_up_media;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW { return Int(sqlite3_column_int(stmt, 0)) }
        }
        return 0
    }

    public func upsertBackedUp(_ entry: BackedUpMediaEntity) {
        lock.lock()
        let sql = """
        INSERT OR REPLACE INTO backed_up_media (assetLocalId, contentHash, serverMediaId, fileSize, dateModifiedSec, backedUpAtMs)
        VALUES (?,?,?,?,?,?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, entry.assetLocalId)
            bindText(stmt, 2, entry.contentHash)
            bindOptText(stmt, 3, entry.serverMediaId)
            sqlite3_bind_int64(stmt, 4, entry.fileSize)
            sqlite3_bind_int64(stmt, 5, entry.dateModifiedSec)
            sqlite3_bind_int64(stmt, 6, entry.backedUpAtMs)
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    public func deleteBackedUp(serverMediaIds: [String]) {
        guard !serverMediaIds.isEmpty else { return }
        lock.lock()
        let placeholders = serverMediaIds.map { _ in "?" }.joined(separator: ",")
        let sql = "DELETE FROM backed_up_media WHERE serverMediaId IN (\(placeholders));"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            for (idx, id) in serverMediaIds.enumerated() {
                bindText(stmt, Int32(idx + 1), id)
            }
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    public func deleteBackedUp(assetLocalIds: [String]) {
        guard !assetLocalIds.isEmpty else { return }
        lock.lock()
        let placeholders = assetLocalIds.map { _ in "?" }.joined(separator: ",")
        let sql = "DELETE FROM backed_up_media WHERE assetLocalId IN (\(placeholders));"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            for (idx, id) in assetLocalIds.enumerated() {
                bindText(stmt, Int32(idx + 1), id)
            }
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    public func clearBackedUp() {
        lock.lock()
        exec("DELETE FROM backed_up_media;")
        lock.unlock()
        onChange?()
    }

    // MARK: - Backup Folders

    public func getAllBackupFolders() -> [BackupFolderEntity] {
        lock.lock()
        defer { lock.unlock() }
        var out: [BackupFolderEntity] = []
        let sql = "SELECT bucketId, displayName, relativePath, enabled FROM backup_folders ORDER BY displayName ASC;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(BackupFolderEntity(
                    bucketId: colText(stmt!, 0) ?? "",
                    displayName: colText(stmt!, 1) ?? "",
                    relativePath: colText(stmt!, 2) ?? "",
                    enabled: sqlite3_column_int(stmt, 3) != 0
                ))
            }
        }
        return out
    }

    public func getEnabledBackupBucketIds() -> [String] {
        getAllBackupFolders().filter(\.enabled).map(\.bucketId)
    }

    public func upsertBackupFolder(_ folder: BackupFolderEntity) {
        lock.lock()
        let sql = "INSERT OR REPLACE INTO backup_folders (bucketId, displayName, relativePath, enabled) VALUES (?,?,?,?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, folder.bucketId)
            bindText(stmt, 2, folder.displayName)
            bindText(stmt, 3, folder.relativePath)
            sqlite3_bind_int(stmt, 4, folder.enabled ? 1 : 0)
            sqlite3_step(stmt)
        }
        lock.unlock()
        onChange?()
    }

    public func clearBackupFolders() {
        lock.lock()
        exec("DELETE FROM backup_folders;")
        lock.unlock()
        onChange?()
    }

    // MARK: - Media Upload Meta

    public func getUploadMeta(serverMediaId: String) -> MediaUploadMetaEntity? {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT serverMediaId, uploadQuality, originalSizeBytes, uploadedSizeBytes, recordedAtMs FROM media_upload_meta WHERE serverMediaId = ? LIMIT 1;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, serverMediaId)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return MediaUploadMetaEntity(
                    serverMediaId: colText(stmt!, 0) ?? serverMediaId,
                    uploadQuality: colText(stmt!, 1) ?? "original",
                    originalSizeBytes: sqlite3_column_int64(stmt, 2),
                    uploadedSizeBytes: sqlite3_column_int64(stmt, 3),
                    recordedAtMs: sqlite3_column_int64(stmt, 4)
                )
            }
        }
        return nil
    }

    public func upsertUploadMeta(_ meta: MediaUploadMetaEntity) {
        lock.lock()
        let sql = "INSERT OR REPLACE INTO media_upload_meta (serverMediaId, uploadQuality, originalSizeBytes, uploadedSizeBytes, recordedAtMs) VALUES (?,?,?,?,?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, meta.serverMediaId)
            bindText(stmt, 2, meta.uploadQuality)
            sqlite3_bind_int64(stmt, 3, meta.originalSizeBytes)
            sqlite3_bind_int64(stmt, 4, meta.uploadedSizeBytes)
            sqlite3_bind_int64(stmt, 5, meta.recordedAtMs)
            sqlite3_step(stmt)
        }
        lock.unlock()
    }

    // MARK: - Local Smart Search Index

    public func upsertSearchIndex(_ entry: LocalSearchIndexEntity) {
        lock.lock()
        let sql = """
        INSERT OR REPLACE INTO search_index (mediaId, modelId, embeddingInt8, ocrText, updatedAt, syncedToServer)
        VALUES (?,?,?,?,?,?);
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, entry.mediaId)
            bindText(stmt, 2, entry.modelId)
            if let blob = entry.embeddingInt8, !blob.isEmpty {
                blob.withUnsafeBytes { ptr in
                    sqlite3_bind_blob(stmt, 3, ptr.baseAddress, Int32(blob.count), SQLITE_TRANSIENT_DESTRUCTOR)
                }
            } else {
                sqlite3_bind_null(stmt, 3)
            }
            bindText(stmt, 4, entry.ocrText)
            bindText(stmt, 5, entry.updatedAt)
            sqlite3_bind_int(stmt, 6, entry.syncedToServer ? 1 : 0)
            sqlite3_step(stmt)
        }
        lock.unlock()
    }

    public func getAllSearchIndexEntries() -> [LocalSearchIndexEntity] {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT mediaId, modelId, embeddingInt8, ocrText, updatedAt, syncedToServer FROM search_index;"
        var stmt: OpaquePointer?
        var out: [LocalSearchIndexEntity] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let mediaId = colText(stmt!, 0) ?? ""
                let modelId = colText(stmt!, 1) ?? ""
                var blobData: Data? = nil
                if let rawPtr = sqlite3_column_blob(stmt, 2) {
                    let count = Int(sqlite3_column_bytes(stmt, 2))
                    if count > 0 {
                        blobData = Data(bytes: rawPtr, count: count)
                    }
                }
                let ocr = colText(stmt!, 3) ?? ""
                let updatedAt = colText(stmt!, 4) ?? ""
                let synced = sqlite3_column_int(stmt, 5) != 0
                out.append(LocalSearchIndexEntity(
                    mediaId: mediaId,
                    modelId: modelId,
                    embeddingInt8: blobData,
                    ocrText: ocr,
                    updatedAt: updatedAt,
                    syncedToServer: synced
                ))
            }
        }
        return out
    }

    public func getIndexedMediaIds(forModelId modelId: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT mediaId FROM search_index WHERE modelId = ? AND embeddingInt8 IS NOT NULL;"
        var stmt: OpaquePointer?
        var out = Set<String>()
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, modelId)
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let id = colText(stmt!, 0) { out.insert(id) }
            }
        }
        return out
    }

    public func getVectorIndexedCount(forModelId modelId: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM search_index WHERE modelId = ? AND embeddingInt8 IS NOT NULL;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, modelId)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int(stmt, 0))
            }
        }
        return 0
    }

    public func getSearchIndexCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM search_index;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int(stmt, 0))
            }
        }
        return 0
    }

    /// Returns estimated on-disk byte size of the local Smart Search index (vectors + OCR + SQLite row overhead).
    public func getSearchIndexSizeBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let sql = """
        SELECT COALESCE(SUM(
            LENGTH(CAST(mediaId AS BLOB)) +
            LENGTH(CAST(modelId AS BLOB)) +
            COALESCE(LENGTH(embeddingInt8), 0) +
            LENGTH(CAST(ocrText AS BLOB)) +
            LENGTH(CAST(updatedAt AS BLOB)) +
            64
        ), 0) FROM search_index;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return sqlite3_column_int64(stmt, 0)
            }
        }
        return 0
    }

    /// Evicts oldest indexed rows (by `updatedAt`) until local search index fits within `maxBytes` (0 = unlimited).
    @discardableResult
    public func trimSearchIndexToMaxBytes(_ maxBytes: Int64) -> Int {
        guard maxBytes > 0 else { return 0 }
        var totalRemoved = 0
        while true {
            let cur = getSearchIndexSizeBytes()
            if cur <= maxBytes { break }
            lock.lock()
            exec("""
            DELETE FROM search_index WHERE mediaId IN (
                SELECT mediaId FROM search_index ORDER BY updatedAt ASC LIMIT 50
            );
            """)
            let removed = Int(sqlite3_changes(db))
            lock.unlock()
            if removed <= 0 { break }
            totalRemoved += removed
        }
        return totalRemoved
    }

    public func getUnsyncedSearchIndexEntries(limit: Int = 50) -> [LocalSearchIndexEntity] {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT mediaId, modelId, embeddingInt8, ocrText, updatedAt, syncedToServer FROM search_index WHERE syncedToServer = 0 LIMIT ?;"
        var stmt: OpaquePointer?
        var out: [LocalSearchIndexEntity] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
            while sqlite3_step(stmt) == SQLITE_ROW {
                let mediaId = colText(stmt!, 0) ?? ""
                let modelId = colText(stmt!, 1) ?? ""
                var blobData: Data? = nil
                if let rawPtr = sqlite3_column_blob(stmt, 2) {
                    let count = Int(sqlite3_column_bytes(stmt, 2))
                    if count > 0 { blobData = Data(bytes: rawPtr, count: count) }
                }
                out.append(LocalSearchIndexEntity(
                    mediaId: mediaId,
                    modelId: modelId,
                    embeddingInt8: blobData,
                    ocrText: colText(stmt!, 3) ?? "",
                    updatedAt: colText(stmt!, 4) ?? "",
                    syncedToServer: false
                ))
            }
        }
        return out
    }

    public func markSearchIndexSynced(mediaIds: [String]) {
        guard !mediaIds.isEmpty else { return }
        lock.lock()
        let placeholders = mediaIds.map { _ in "?" }.joined(separator: ",")
        let sql = "UPDATE search_index SET syncedToServer = 1 WHERE mediaId IN (\(placeholders));"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            for (i, id) in mediaIds.enumerated() {
                bindText(stmt, Int32(i + 1), id)
            }
            sqlite3_step(stmt)
        }
        lock.unlock()
    }

    public func clearSearchIndex() {
        lock.lock()
        exec("DELETE FROM search_index;")
        lock.unlock()
    }

    public func clearAllOnAccountSwitch() {
        lock.lock()
        exec("DELETE FROM upload_queue;")
        exec("DELETE FROM backed_up_media;")
        exec("DELETE FROM backup_folders;")
        exec("DELETE FROM media_upload_meta;")
        exec("DELETE FROM search_index;")
        lock.unlock()
        onChange?()
    }

    // MARK: - Helpers

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
    }

    private func bindOptText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func colText(_ stmt: OpaquePointer, _ idx: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cStr)
    }

    private func readUploadTask(_ stmt: OpaquePointer) -> UploadTaskEntity {
        UploadTaskEntity(
            id: sqlite3_column_int64(stmt, 0),
            uriString: colText(stmt, 1) ?? "",
            displayName: colText(stmt, 2) ?? "",
            mimeType: colText(stmt, 3) ?? "application/octet-stream",
            mediaType: colText(stmt, 4) ?? "photo",
            fileSize: sqlite3_column_int64(stmt, 5),
            assetLocalId: colText(stmt, 6),
            dateModifiedSec: sqlite3_column_int64(stmt, 7),
            encrypt: sqlite3_column_int(stmt, 8) != 0,
            compress: sqlite3_column_int(stmt, 9) != 0,
            albumId: colText(stmt, 10),
            origin: colText(stmt, 11) ?? UploadOrigin.manual,
            status: colText(stmt, 12) ?? UploadTaskStatus.queued,
            progress: Int(sqlite3_column_int(stmt, 13)),
            serverUploadId: colText(stmt, 14),
            uploadedBytes: sqlite3_column_int64(stmt, 15),
            totalBytes: sqlite3_column_int64(stmt, 16),
            contentHash: colText(stmt, 17),
            errorMessage: colText(stmt, 18),
            retryCount: Int(sqlite3_column_int(stmt, 19)),
            isLocalCacheCopy: sqlite3_column_int(stmt, 20) != 0,
            createdAtMs: sqlite3_column_int64(stmt, 21),
            updatedAtMs: sqlite3_column_int64(stmt, 22)
        )
    }
}
