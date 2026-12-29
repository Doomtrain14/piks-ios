import Foundation
import Photos
import PiksCore

public enum UploadOutcome: Sendable {
    case uploaded(mediaId: String)
    case duplicate(existingId: String)
    case vaultLocked
    case retryableError(String)
    case permanentError(String)
}

/// End-to-end resumable upload pipeline matching Android's UploadPipeline 1:1:
/// 1. Resolve file:// or phasset:// source
/// 2. Streaming SHA-256 (or keyed blind HMAC when encrypted) + server duplicate check
/// 3. EXIF/metadata extraction + optional Storage Saver compression
/// 4. Chunked upload (5 MiB standard OR streaming PIKS1 1 MiB AES-256-GCM chunks batched to 4 MiB)
/// 5. Encrypted thumbnail upload + completion + local backed_up_media ledger update
public final class UploadPipeline: @unchecked Sendable {
    private let api: PiksApiClient
    private let vault: VaultManager
    private let db: PiksDatabase
    private let compressor = MediaCompressor()

    public init(api: PiksApiClient, vault: VaultManager, db: PiksDatabase) {
        self.api = api
        self.vault = vault
        self.db = db
    }

    private func sendChunk(
        uploadId: String,
        offset: Int64,
        data: Data,
        preferBackgroundSession: Bool
    ) async throws -> UploadChunkResponse {
        if preferBackgroundSession {
            let (url, cookie) = try api.buildChunkUploadRequest(uploadId: uploadId, offset: offset)
            return try await BackgroundURLSessionUploader.shared.uploadChunk(
                url: url,
                cookieHeader: cookie,
                data: data
            )
        }
        return try await api.uploadChunk(uploadId: uploadId, offset: offset, data: data)
    }

    public func execute(
        task: UploadTaskEntity,
        preferBackgroundSession: Bool = false,
        onProgress: @escaping @Sendable (_ progress: Int, _ stage: String) -> Void = { _, _ in }
    ) async -> UploadOutcome {
        var exportedTempFile: URL? = nil
        var compressedResult: CompressedMediaResult? = nil
        defer {
            if let f = exportedTempFile { try? FileManager.default.removeItem(at: f) }
            if let c = compressedResult { try? FileManager.default.removeItem(at: c.fileURL) }
        }

        // Step 0: Resolve readable local file URL
        guard let resolved = await resolveSourceFile(for: task) else {
            db.updateProgress(
                id: task.id,
                status: UploadTaskStatus.failed,
                progress: 0,
                errorMessage: "Source file is no longer accessible"
            )
            return .permanentError("Source file not accessible")
        }
        if resolved.isTemporary { exportedTempFile = resolved.url }
        let sourceURL = resolved.url
        let actualSize = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? task.fileSize
        guard actualSize > 0 else {
            db.updateProgress(id: task.id, status: UploadTaskStatus.failed, progress: 0, errorMessage: "Empty source file")
            return .permanentError("Empty source file")
        }

        var bgKeys: (masterKey: Data, dedupKey: Data)? = nil
        if task.encrypt {
            guard let keys = vault.getBackgroundKeys() else {
                db.updateProgress(
                    id: task.id,
                    status: UploadTaskStatus.pausedVaultLocked,
                    progress: 0,
                    errorMessage: "Unlock Vault or enable background encrypted backup"
                )
                return .vaultLocked
            }
            bgKeys = keys
        }
        defer {
            bgKeys?.masterKey.zeroOut()
            bgKeys?.dedupKey.zeroOut()
        }

        do {
            // Step 1: Streaming SHA-256 & duplicate check
            db.updateProgress(id: task.id, status: UploadTaskStatus.hashing, progress: 5)
            onProgress(5, "Checking duplicates")

            let rawSha256 = try PiksCryptoEngine.sha256Hex(fileURL: sourceURL)
            let contentHash: String
            if task.encrypt, let dk = bgKeys?.dedupKey {
                contentHash = PiksCryptoEngine.computeBlindDedupHash(dedupKey: dk, plaintextSha256Hex: rawSha256)
            } else {
                contentHash = rawSha256
            }

            if let dup = try await api.checkDuplicate(contentHash: contentHash) {
                db.updateProgress(
                    id: task.id,
                    status: UploadTaskStatus.duplicate,
                    progress: 100,
                    contentHash: contentHash,
                    errorMessage: "Already in library"
                )
                recordBackedUp(task: task, contentHash: contentHash, serverMediaId: dup.id, actualSize: actualSize)
                cleanupCacheCopy(task)
                return .duplicate(existingId: dup.id)
            }

            // Step 2: Extract original EXIF / metadata before any compression
            let extractedOriginal = await MediaMetadataExtractor.extract(
                fileURL: sourceURL,
                mediaType: task.mediaType,
                generateThumbnail: task.encrypt,
                fallbackTimestampMs: task.dateModifiedSec > 0 ? task.dateModifiedSec * 1000 : task.createdAtMs
            )

            // Step 3: Optional Storage Saver compression
            var uploadURL = sourceURL
            var uploadSize = actualSize
            var uploadDisplayName = task.displayName
            var uploadMimeType = task.mimeType
            var uploadWidth = extractedOriginal.width
            var uploadHeight = extractedOriginal.height
            var compressedUsed = false

            if task.compress {
                db.updateProgress(id: task.id, status: UploadTaskStatus.compressing, progress: 8, contentHash: contentHash)
                onProgress(8, "Compressing (Storage Saver)")
                compressedResult = await compressor.compress(
                    fileURL: sourceURL,
                    mediaType: task.mediaType,
                    displayName: task.displayName,
                    mimeType: task.mimeType,
                    originalSize: actualSize
                ) { pct in
                    let scaled = min(22, max(8, 8 + Int(Double(pct) * 0.14)))
                    self.db.updateProgress(id: task.id, status: UploadTaskStatus.compressing, progress: scaled, contentHash: contentHash)
                    onProgress(scaled, "Compressing (\(pct)%)")
                }
                if let cr = compressedResult {
                    uploadURL = cr.fileURL
                    uploadSize = (try? FileManager.default.attributesOfItem(atPath: cr.fileURL.path)[.size] as? Int64) ?? actualSize
                    uploadDisplayName = cr.displayName
                    uploadMimeType = cr.mimeType
                    uploadWidth = cr.width ?? uploadWidth
                    uploadHeight = cr.height ?? uploadHeight
                    compressedUsed = true
                }
            }

            // Step 4: Upload (Encrypted PIKS1 or Standard)
            let effectiveQuality = compressedUsed ? "storage_saver" : "original"
            let mediaId: String
            if task.encrypt, let mk = bgKeys?.masterKey {
                mediaId = try await uploadEncrypted(
                    task: task,
                    fileURL: uploadURL,
                    displayName: uploadDisplayName,
                    mimeType: uploadMimeType,
                    actualSize: uploadSize,
                    originalSize: actualSize,
                    contentHash: contentHash,
                    extracted: extractedOriginal,
                    width: uploadWidth,
                    height: uploadHeight,
                    uploadQuality: effectiveQuality,
                    savedBytes: compressedResult?.savedBytes,
                    masterKey: mk,
                    preferBackgroundSession: preferBackgroundSession,
                    onProgress: onProgress
                )
            } else {
                mediaId = try await uploadStandard(
                    task: task,
                    fileURL: uploadURL,
                    displayName: uploadDisplayName,
                    mimeType: uploadMimeType,
                    actualSize: uploadSize,
                    originalSize: actualSize,
                    contentHash: contentHash,
                    extracted: extractedOriginal,
                    width: uploadWidth,
                    height: uploadHeight,
                    uploadQuality: effectiveQuality,
                    preferBackgroundSession: preferBackgroundSession,
                    onProgress: onProgress
                )
            }

            db.updateProgress(
                id: task.id,
                status: UploadTaskStatus.done,
                progress: 100,
                uploadedBytes: uploadSize,
                totalBytes: uploadSize,
                contentHash: contentHash
            )
            db.upsertUploadMeta(MediaUploadMetaEntity(
                serverMediaId: mediaId,
                uploadQuality: effectiveQuality,
                originalSizeBytes: actualSize,
                uploadedSizeBytes: uploadSize
            ))
            recordBackedUp(task: task, contentHash: contentHash, serverMediaId: mediaId, actualSize: actualSize)
            cleanupCacheCopy(task)
            onProgress(100, "Uploaded")
            return .uploaded(mediaId: mediaId)
        } catch is CancellationExceptionError {
            return .retryableError("Cancelled")
        } catch let err as ApiException {
            let retryable = err.status == 0 || err.status == 408 || err.status == 429 || err.status >= 500
            db.updateProgress(
                id: task.id,
                status: UploadTaskStatus.failed,
                progress: task.progress,
                errorMessage: err.message
            )
            return retryable ? .retryableError(err.message) : .permanentError(err.message)
        } catch {
            db.updateProgress(
                id: task.id,
                status: UploadTaskStatus.failed,
                progress: task.progress,
                errorMessage: error.localizedDescription
            )
            return .retryableError(error.localizedDescription)
        }
    }

    private func uploadStandard(
        task: UploadTaskEntity,
        fileURL: URL,
        displayName: String,
        mimeType: String,
        actualSize: Int64,
        originalSize: Int64,
        contentHash: String,
        extracted: ExtractedMediaMetadata,
        width: Int?,
        height: Int?,
        uploadQuality: String,
        preferBackgroundSession: Bool = false,
        onProgress: @escaping @Sendable (Int, String) -> Void
    ) async throws -> String {
        let initPayload = InitUploadPayload(
            isEncrypted: false,
            mediaType: task.mediaType,
            filename: displayName,
            mimeType: mimeType,
            totalBytes: actualSize,
            originalSizeBytes: actualSize,
            contentHash: contentHash,
            width: width,
            height: height,
            durationSec: extracted.durationSec,
            takenAt: extracted.takenAtIso,
            albumId: task.albumId,
            uploadQuality: uploadQuality
        )

        var uploadId: String
        var chunkSize: Int = 5 * 1024 * 1024
        var offset: Int64 = 0

        // Resume existing server upload session when available and file size matches
        if let existingId = task.serverUploadId, !existingId.isEmpty,
           task.totalBytes == actualSize, task.uploadedBytes > 0, task.uploadedBytes < actualSize {
            uploadId = existingId
            offset = task.uploadedBytes
        } else {
            let initResp = try await api.initUpload(payload: initPayload)
            if let dup = initResp.duplicateOf {
                return dup.id
            }
            uploadId = initResp.uploadId
            chunkSize = max(256 * 1024, min(initResp.chunkSize, 8 * 1024 * 1024))
            offset = initResp.uploadedBytes
            db.updateProgress(
                id: task.id,
                status: UploadTaskStatus.uploading,
                progress: 20,
                uploadedBytes: offset,
                totalBytes: actualSize,
                serverUploadId: uploadId,
                contentHash: contentHash
            )
        }

        // Stream remaining chunks with automatic 404 (session expired) & 409 (expectedOffset) recovery
        do {
            try await streamStandardChunks(
                taskId: task.id,
                fileURL: fileURL,
                actualSize: actualSize,
                uploadId: uploadId,
                startOffset: offset,
                chunkSize: chunkSize,
                contentHash: contentHash,
                preferBackgroundSession: preferBackgroundSession,
                onProgress: onProgress
            )
        } catch let err as ApiException {
            if err.status == 404 {
                // Previous session expired on server — start fresh session from byte 0
                let fresh = try await api.initUpload(payload: initPayload)
                if let dup = fresh.duplicateOf {
                    return dup.id
                }
                uploadId = fresh.uploadId
                chunkSize = max(256 * 1024, min(fresh.chunkSize, 8 * 1024 * 1024))
                db.updateProgress(
                    id: task.id,
                    status: UploadTaskStatus.uploading,
                    progress: 15,
                    uploadedBytes: 0,
                    totalBytes: actualSize,
                    serverUploadId: uploadId,
                    contentHash: contentHash
                )
                try await streamStandardChunks(
                    taskId: task.id,
                    fileURL: fileURL,
                    actualSize: actualSize,
                    uploadId: uploadId,
                    startOffset: 0,
                    chunkSize: chunkSize,
                    contentHash: contentHash,
                    preferBackgroundSession: preferBackgroundSession,
                    onProgress: onProgress
                )
            } else if err.status == 409, let expected = err.expectedOffset, expected >= 0, expected <= actualSize {
                try await streamStandardChunks(
                    taskId: task.id,
                    fileURL: fileURL,
                    actualSize: actualSize,
                    uploadId: uploadId,
                    startOffset: expected,
                    chunkSize: chunkSize,
                    contentHash: contentHash,
                    preferBackgroundSession: preferBackgroundSession,
                    onProgress: onProgress
                )
            } else {
                throw err
            }
        }

        let item = try await api.completeUpload(uploadId: uploadId)
        return item.id
    }

    private func streamStandardChunks(
        taskId: Int64,
        fileURL: URL,
        actualSize: Int64,
        uploadId: String,
        startOffset: Int64,
        chunkSize: Int,
        contentHash: String,
        preferBackgroundSession: Bool = false,
        onProgress: @escaping @Sendable (Int, String) -> Void
    ) async throws {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var offset = startOffset
        if offset > 0 { try handle.seek(toOffset: UInt64(offset)) }

        while offset < actualSize {
            if Task.isCancelled { throw CancellationExceptionError() }
            let toRead = Int(min(Int64(chunkSize), actualSize - offset))
            guard let buf = try handle.read(upToCount: toRead), !buf.isEmpty else { break }
            let chunkResp = try await sendChunk(
                uploadId: uploadId,
                offset: offset,
                data: buf,
                preferBackgroundSession: preferBackgroundSession
            )
            offset = chunkResp.uploadedBytes
            let pct = min(98, max(20, 20 + Int((offset * 78) / max(1, actualSize))))
            db.updateProgress(
                id: taskId,
                status: UploadTaskStatus.uploading,
                progress: pct,
                uploadedBytes: offset,
                totalBytes: actualSize,
                serverUploadId: uploadId,
                contentHash: contentHash
            )
            onProgress(pct, "Uploading \(FormatUtils.formatBytes(offset)) / \(FormatUtils.formatBytes(actualSize))")
        }
    }

    private func uploadEncrypted(
        task: UploadTaskEntity,
        fileURL: URL,
        displayName: String,
        mimeType: String,
        actualSize: Int64,
        originalSize: Int64,
        contentHash: String,
        extracted: ExtractedMediaMetadata,
        width: Int?,
        height: Int?,
        uploadQuality: String,
        savedBytes: Int64?,
        masterKey: Data,
        preferBackgroundSession: Bool = false,
        onProgress: @escaping @Sendable (Int, String) -> Void
    ) async throws -> String {
        db.updateProgress(id: task.id, status: UploadTaskStatus.encrypting, progress: 18, contentHash: contentHash)
        onProgress(18, "Encrypting (PIKS1 AES-256-GCM)")

        var fileKey = PiksCryptoEngine.randomBytes(32)
        defer { fileKey.zeroOut() }

        let (wrappedFek, fekIv) = try PiksCryptoEngine.wrapFileKey(masterKey: masterKey, fileKey: fileKey)
        // Store uploaded post-compression plaintext size in originalSize + savedBytes so iOS & Android
        // share the exact same Storage Saver metadata contract (total pre-compression = originalSize + savedBytes).
        let encMetaObj = EncryptedMediaMetadata(
            filename: displayName,
            mimeType: mimeType,
            originalSize: actualSize,
            durationSec: extracted.durationSec,
            exif: extracted.exif,
            tags: [],
            uploadQuality: uploadQuality,
            savedBytes: savedBytes
        )
        let (encMetaB64, metaIvB64) = try PiksCryptoEngine.encryptMetadata(fileKey: fileKey, metadata: encMetaObj)

        // Wrap fileKey for shared album if target album has an active Album Share Key
        var sharedFekB64: String? = nil
        var sharedFekIvB64: String? = nil
        if let aid = task.albumId, var ask = vault.getCachedAlbumShareKey(albumId: aid) {
            defer { ask.zeroOut() }
            let (wf, wiv) = try PiksCryptoEngine.wrapFileKeyForAlbum(albumShareKey: ask, fileKey: fileKey)
            sharedFekB64 = wf
            sharedFekIvB64 = wiv
        }

        let encryptedTotalSize = Piks1Format.getEncryptedTotalSize(
            plaintextSize: actualSize,
            chunkSize: Piks1Format.defaultChunkSize
        )

        let initResp = try await api.initUpload(payload: InitUploadPayload(
            isEncrypted: true,
            mediaType: task.mediaType,
            totalBytes: encryptedTotalSize,
            originalSizeBytes: actualSize,
            contentHash: contentHash,
            width: width,
            height: height,
            durationSec: extracted.durationSec,
            takenAt: extracted.takenAtIso,
            encryptedFileKeyB64: wrappedFek,
            fileKeyIvB64: fekIv,
            encryptedMetadataB64: encMetaB64,
            metadataIvB64: metaIvB64,
            cryptoVersion: Piks1Format.cryptoVersion,
            albumId: task.albumId,
            uploadQuality: uploadQuality,
            sharedEncryptedFileKeyB64: sharedFekB64,
            sharedFileKeyIvB64: sharedFekIvB64
        ))
        if let dup = initResp.duplicateOf {
            return dup.id
        }

        let uploadId = initResp.uploadId
        let batchTargetBytes = 4 * 1024 * 1024 // Batch encrypted PIKS1 chunks to ~4 MiB per HTTP PUT
        var pendingBuffer = Data()
        var uploadedOffset: Int64 = 0

        do {
            try await PiksCryptoEngine.encryptStreamPiks1(
                fileURL: fileURL,
                plaintextSize: actualSize,
                fileKey: fileKey
            ) { segment in
                if Task.isCancelled { throw CancellationExceptionError() }
                pendingBuffer.append(segment)
                if pendingBuffer.count >= batchTargetBytes {
                    let resp = try await self.sendChunk(
                        uploadId: uploadId,
                        offset: uploadedOffset,
                        data: pendingBuffer,
                        preferBackgroundSession: preferBackgroundSession
                    )
                    uploadedOffset = resp.uploadedBytes
                    pendingBuffer.removeAll(keepingCapacity: true)
                    let pct = min(94, max(22, 22 + Int((uploadedOffset * 72) / max(1, encryptedTotalSize))))
                    self.db.updateProgress(
                        id: task.id,
                        status: UploadTaskStatus.uploading,
                        progress: pct,
                        uploadedBytes: uploadedOffset,
                        totalBytes: encryptedTotalSize,
                        serverUploadId: uploadId,
                        contentHash: contentHash
                    )
                    onProgress(pct, "Uploading encrypted \(FormatUtils.formatBytes(uploadedOffset))")
                }
            }

            if !pendingBuffer.isEmpty {
                let resp = try await sendChunk(
                    uploadId: uploadId,
                    offset: uploadedOffset,
                    data: pendingBuffer,
                    preferBackgroundSession: preferBackgroundSession
                )
                uploadedOffset = resp.uploadedBytes
                pendingBuffer.removeAll()
            }

            if let thumbJpeg = extracted.thumbnailJpeg, !thumbJpeg.isEmpty {
                let encThumb = try PiksCryptoEngine.encryptBufferPiks1(plaintext: thumbJpeg, fileKey: fileKey)
                _ = try? await api.uploadEncryptedThumb(uploadId: uploadId, bytes: encThumb)
            }

            let item = try await api.completeUpload(uploadId: uploadId)
            return item.id
        } catch {
            // Encrypted sessions use a fresh per-attempt random FEK, so always abort incomplete server sessions cleanly
            try? await api.abortUpload(uploadId: uploadId)
            throw error
        }
    }

    private func resolveSourceFile(for task: UploadTaskEntity) async -> (url: URL, isTemporary: Bool)? {
        if task.uriString.hasPrefix("phasset://") {
            let localId = String(task.uriString.dropFirst("phasset://".count))
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil)
            guard let asset = fetch.firstObject else { return nil }
            let resources = PHAssetResource.assetResources(for: asset)
            let preferred = resources.first(where: { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }) ?? resources.first
            guard let res = preferred else { return nil }

            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_ph_export", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent("\(UUID().uuidString)_\(res.originalFilename)")
            let opts = PHAssetResourceRequestOptions()
            opts.isNetworkAccessAllowed = true

            return await withCheckedContinuation { cont in
                PHAssetResourceManager.default().writeData(for: res, toFile: dest, options: opts) { err in
                    if err == nil && FileManager.default.fileExists(atPath: dest.path) {
                        cont.resume(returning: (dest, true))
                    } else {
                        try? FileManager.default.removeItem(at: dest)
                        cont.resume(returning: nil)
                    }
                }
            }
        }

        if let url = URL(string: task.uriString), url.isFileURL, FileManager.default.fileExists(atPath: url.path) {
            return (url, false)
        }
        if FileManager.default.fileExists(atPath: task.uriString) {
            return (URL(fileURLWithPath: task.uriString), false)
        }
        return nil
    }

    private func recordBackedUp(task: UploadTaskEntity, contentHash: String, serverMediaId: String, actualSize: Int64) {
        guard let assetId = task.assetLocalId, !assetId.isEmpty else { return }
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject
        let modSec = (asset?.modificationDate ?? asset?.creationDate).map { Int64($0.timeIntervalSince1970) } ?? task.dateModifiedSec
        db.upsertBackedUp(BackedUpMediaEntity(
            assetLocalId: assetId,
            contentHash: contentHash,
            serverMediaId: serverMediaId,
            fileSize: actualSize > 0 ? actualSize : task.fileSize,
            dateModifiedSec: modSec
        ))
    }

    private func cleanupCacheCopy(_ task: UploadTaskEntity) {
        guard task.isLocalCacheCopy else { return }
        if let url = URL(string: task.uriString), url.isFileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private struct CancellationExceptionError: Error {}
