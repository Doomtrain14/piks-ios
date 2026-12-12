import Foundation
import AVFoundation
import UniformTypeIdentifiers
import CryptoKit
import PiksCore

/// High-speed AVPlayer resource loader for zero-knowledge PIKS1 encrypted videos.
/// Mirrors Android's PiksEncryptedDataSource:
/// - Streams directly from Cloudflare R2 / S3 presigned URLs (with automatic VPS /blob fallback)
/// - Coalesces the 32-byte header + chunk 0 into a SINGLE initial HTTP 206 Range request (1 RTT)
/// - Pre-fetches the EOF tail chunk in parallel so phone MP4 `moov` atoms resolve in 0ms
/// - Coalesces up to 4 contiguous uncached chunks (~4 MiB) per Range call and decrypts in parallel
/// - Shares a 12-chunk (12 MiB) RAM LRU + 6 MiB background read-ahead + async disk caching
public final class PiksEncryptedResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public static let customScheme = "piks-enc"

    private let api: PiksApiClient
    private let mediaId: String
    private let mediaUrl: String
    private let mimeType: String
    private let encryptedSizeBytes: Int64?
    private let cache: PiksMediaCache
    private var fileKeyCopy: Data
    private let symKey: SymmetricKey

    private let stateLock = NSLock()
    private var header: Piks1Format.Header?
    private var released = false
    private var tailPrefetchStarted = false

    // 12-chunk RAM LRU
    private let maxRamChunks = 12
    private var ramChunks: [Int: Data] = [:]
    private var ramLruOrder: [Int] = []
    private var inflightTasks: [Int: Task<Data, Error>] = [:]
    private var activeLoadingRequests: [ObjectIdentifier: Task<Void, Never>] = [:]

    public let loaderQueue = DispatchQueue(label: "com.piks.ios.video.loader", qos: .userInitiated)

    public init(
        api: PiksApiClient,
        mediaId: String,
        mediaUrl: String,
        mimeType: String,
        fileKey: Data,
        cache: PiksMediaCache,
        encryptedSizeBytes: Int64?
    ) {
        self.api = api
        self.mediaId = mediaId
        self.mediaUrl = mediaUrl
        self.mimeType = mimeType
        self.encryptedSizeBytes = encryptedSizeBytes
        self.cache = cache
        self.fileKeyCopy = Data(fileKey)
        self.symKey = SymmetricKey(data: fileKeyCopy)
        super.init()
    }

    deinit {
        release()
    }

    public func release() {
        stateLock.withLock {
            released = true
            for t in activeLoadingRequests.values { t.cancel() }
            activeLoadingRequests.removeAll()
            for t in inflightTasks.values { t.cancel() }
            inflightTasks.removeAll()
            for k in ramChunks.keys { ramChunks[k]?.zeroOut() }
            ramChunks.removeAll()
            ramLruOrder.removeAll()
            fileKeyCopy.zeroOut()
        }
    }

    public func makeAsset() -> AVURLAsset {
        let ext = fileExtensionForMime(mimeType)
        let url = URL(string: "\(Self.customScheme)://media/\(mediaId).\(ext)")!
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: loaderQueue)
        return asset
    }

    // MARK: - AVAssetResourceLoaderDelegate

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let key = ObjectIdentifier(loadingRequest)
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.withLock { _ = self.activeLoadingRequests.removeValue(forKey: key) }
            }
            await self.handleLoadingRequest(loadingRequest)
        }
        stateLock.withLock { activeLoadingRequests[key] = task }
        return true
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let key = ObjectIdentifier(loadingRequest)
        let task = stateLock.withLock { activeLoadingRequests.removeValue(forKey: key) }
        task?.cancel()
    }

    private func handleLoadingRequest(_ loadingRequest: AVAssetResourceLoadingRequest) async {
        do {
            let hdr = try await ensureHeaderLoaded()
            if Task.isCancelled || loadingRequest.isCancelled { return }

            if let info = loadingRequest.contentInformationRequest {
                let uti = UTType(mimeType: mimeType)?.identifier ?? UTType.mpeg4Movie.identifier
                info.contentType = uti
                info.contentLength = hdr.plaintextSize
                info.isByteRangeAccessSupported = true
            }

            if let dataReq = loadingRequest.dataRequest {
                let startOffset = dataReq.currentOffset
                let requestedLen: Int64
                if dataReq.requestsAllDataToEndOfResource {
                    requestedLen = max(0, hdr.plaintextSize - startOffset)
                } else {
                    requestedLen = min(Int64(dataReq.requestedLength), max(0, hdr.plaintextSize - startOffset))
                }
                if requestedLen <= 0 {
                    loadingRequest.finishLoading()
                    return
                }

                let cs = Int64(hdr.chunkSize)
                var pos = startOffset
                let endExclusive = startOffset + requestedLen

                while pos < endExclusive {
                    if Task.isCancelled || loadingRequest.isCancelled { return }
                    let chunkIndex = Int(pos / cs)
                    let chunkData = try await getChunk(header: hdr, chunkIndex: chunkIndex)
                    if Task.isCancelled || loadingRequest.isCancelled { return }

                    let offsetInChunk = Int(pos - Int64(chunkIndex) * cs)
                    let available = chunkData.count - offsetInChunk
                    if available <= 0 { break }
                    let take = min(available, Int(endExclusive - pos))
                    let slice = chunkData[offsetInChunk..<(offsetInChunk + take)]
                    dataReq.respond(with: Data(slice))
                    pos += Int64(take)
                }
            }

            loadingRequest.finishLoading()
        } catch {
            if !loadingRequest.isCancelled {
                loadingRequest.finishLoading(withError: error)
            }
        }
    }

    // MARK: - Header & Chunk Pipeline

    private func ensureHeaderLoaded() async throws -> Piks1Format.Header {
        if let existing = stateLock.withLock({ header }) {
            return existing
        }

        let headerKey = PiksMediaCache.videoHeaderKey(mediaId)
        if let cachedBytes = cache.get(key: headerKey, vault: true) {
            let decoded = try Piks1Format.decodeHeader(cachedBytes)
            stateLock.withLock { header = decoded }
            scheduleTailPrefetch(decoded)
            return decoded
        }

        // Coalesced 1-RTT fetch: grab 32-byte header + default chunk 0 together
        let defaultEnd = Int64(Piks1Format.headerSize + Piks1Format.defaultChunkSize + Piks1Format.authTagSize - 1)
        let probeEnd = (encryptedSizeBytes ?? 0) > 0 ? min(encryptedSizeBytes! - 1, defaultEnd) : defaultEnd
        let probeBytes = try await api.fetchByteRangeWithDirectFallback(
            mediaId: mediaId,
            fallbackUrl: mediaUrl,
            start: 0,
            end: probeEnd
        )
        guard probeBytes.count >= Piks1Format.headerSize else {
            throw Piks1Error.truncatedHeader(probeBytes.count)
        }
        let hdrBytes = Data(probeBytes.prefix(Piks1Format.headerSize))
        let decoded = try Piks1Format.decodeHeader(hdrBytes)
        cache.putAsync(key: headerKey, bytes: hdrBytes, vault: true)
        stateLock.withLock { header = decoded }

        // Immediately decrypt and prime chunk 0 if complete in probe
        if decoded.plaintextSize > 0 {
            let plain0 = try Piks1Format.getChunkPlaintextLength(
                plaintextSize: decoded.plaintextSize,
                chunkSize: decoded.chunkSize,
                chunkIndex: 0
            )
            let enc0Len = plain0 + Piks1Format.authTagSize
            if probeBytes.count >= Piks1Format.headerSize + enc0Len {
                let totalChunks = Piks1Format.getTotalChunks(plaintextSize: decoded.plaintextSize, chunkSize: decoded.chunkSize)
                let nonce = try Piks1Format.buildChunkNonce(noncePrefix: decoded.noncePrefix, chunkIndex: 0)
                let aad = Piks1Format.buildChunkAad(cipherId: decoded.cipherId, chunkIndex: 0, isFinal: totalChunks == 1)
                let slice = Data(probeBytes[Piks1Format.headerSize..<(Piks1Format.headerSize + enc0Len)])
                let plainChunk0 = try PiksCryptoEngine.aesGcmDecrypt(key: symKey, nonce: nonce, ciphertextAndTag: slice, aad: aad)
                putRamChunk(index: 0, data: plainChunk0)
                cache.putAsync(key: PiksMediaCache.videoChunkKey(mediaId, chunkIndex: 0), bytes: plainChunk0, vault: true)
            }
        }

        scheduleTailPrefetch(decoded)
        return decoded
    }

    private func getChunk(header: Piks1Format.Header, chunkIndex: Int) async throws -> Data {
        if let hit = getRamChunk(index: chunkIndex) {
            scheduleReadAhead(header: header, from: chunkIndex + 1)
            return hit
        }

        let diskKey = PiksMediaCache.videoChunkKey(mediaId, chunkIndex: chunkIndex)
        if let diskHit = cache.get(key: diskKey, vault: true) {
            putRamChunk(index: chunkIndex, data: diskHit)
            scheduleReadAhead(header: header, from: chunkIndex + 1)
            return diskHit
        }

        if let existingTask = stateLock.withLock({ inflightTasks[chunkIndex] }) {
            let data = try await existingTask.value
            scheduleReadAhead(header: header, from: chunkIndex + 1)
            return data
        }

        // Coalesce up to 4 contiguous uncached chunks into one HTTP Range call
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        var batchEnd = chunkIndex
        while batchEnd + 1 < totalChunks && (batchEnd - chunkIndex + 1) < 4 {
            let nextIdx = batchEnd + 1
            if hasChunkReadyOrInflight(nextIdx) { break }
            batchEnd = nextIdx
        }

        let batchTask = Task<Void, Error> { [weak self] in
            guard let self else { return }
            try await self.fetchAndDecryptBatch(header: header, firstChunk: chunkIndex, lastChunk: batchEnd)
        }

        for c in chunkIndex...batchEnd {
            let idx = c
            let perChunkTask = Task<Data, Error> { [weak self] in
                try await batchTask.value
                guard let self, let data = self.getRamChunk(index: idx) else {
                    throw CancellationError()
                }
                return data
            }
            stateLock.withLock { inflightTasks[idx] = perChunkTask }
        }

        defer {
            stateLock.withLock {
                for c in chunkIndex...batchEnd {
                    inflightTasks.removeValue(forKey: c)
                }
            }
        }

        try await batchTask.value
        scheduleReadAhead(header: header, from: batchEnd + 1)
        guard let result = getRamChunk(index: chunkIndex) else {
            throw CancellationError()
        }
        return result
    }

    private func fetchAndDecryptBatch(header: Piks1Format.Header, firstChunk: Int, lastChunk: Int) async throws {
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        let encStart = Piks1Format.getChunkEncryptedOffset(chunkIndex: firstChunk, chunkSize: header.chunkSize)
        let lastPlainLen = try Piks1Format.getChunkPlaintextLength(
            plaintextSize: header.plaintextSize,
            chunkSize: header.chunkSize,
            chunkIndex: lastChunk
        )
        let lastEncStart = Piks1Format.getChunkEncryptedOffset(chunkIndex: lastChunk, chunkSize: header.chunkSize)
        let encEnd = lastEncStart + Int64(lastPlainLen + Piks1Format.authTagSize) - 1

        let rawBatch = try await api.fetchByteRangeWithDirectFallback(
            mediaId: mediaId,
            fallbackUrl: mediaUrl,
            start: encStart,
            end: encEnd
        )

        let count = lastChunk - firstChunk + 1
        let encStride = header.chunkSize + Piks1Format.authTagSize
        var decrypted = Array<Data?>(repeating: nil, count: count)
        var firstErr: Error?
        let errLock = NSLock()

        DispatchQueue.concurrentPerform(iterations: count) { i in
            let chunkIdx = firstChunk + i
            do {
                let plainLen = try Piks1Format.getChunkPlaintextLength(
                    plaintextSize: header.plaintextSize,
                    chunkSize: header.chunkSize,
                    chunkIndex: chunkIdx
                )
                let encLen = plainLen + Piks1Format.authTagSize
                let offset = i * encStride
                guard offset + encLen <= rawBatch.count else {
                    throw PiksCryptoError.unexpectedEOF(expected: offset + encLen, actual: rawBatch.count)
                }
                let slice = Data(rawBatch[offset..<(offset + encLen)])
                let nonce = try Piks1Format.buildChunkNonce(noncePrefix: header.noncePrefix, chunkIndex: chunkIdx)
                let aad = Piks1Format.buildChunkAad(cipherId: header.cipherId, chunkIndex: chunkIdx, isFinal: chunkIdx == totalChunks - 1)
                let plain = try PiksCryptoEngine.aesGcmDecrypt(key: symKey, nonce: nonce, ciphertextAndTag: slice, aad: aad)
                errLock.withLock { decrypted[i] = plain }
            } catch {
                errLock.withLock { if firstErr == nil { firstErr = error } }
            }
        }

        if let firstErr { throw firstErr }
        for i in 0..<count {
            if let plain = decrypted[i] {
                let chunkIdx = firstChunk + i
                putRamChunk(index: chunkIdx, data: plain)
                cache.putAsync(key: PiksMediaCache.videoChunkKey(mediaId, chunkIndex: chunkIdx), bytes: plain, vault: true)
            }
        }
    }

    private func scheduleTailPrefetch(_ header: Piks1Format.Header) {
        let shouldStart: Bool = stateLock.withLock {
            if tailPrefetchStarted || released { return false }
            tailPrefetchStarted = true
            return true
        }
        guard shouldStart else { return }
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        guard totalChunks > 1 else { return }
        let tailIdx = totalChunks - 1
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            _ = try? await self.getChunk(header: header, chunkIndex: tailIdx)
        }
    }

    private func scheduleReadAhead(header: Piks1Format.Header, from startChunk: Int) {
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        guard startChunk < totalChunks else { return }
        let endChunk = min(totalChunks - 1, startChunk + 5)
        for c in startChunk...endChunk {
            if !hasChunkReadyOrInflight(c) {
                let target = c
                Task.detached(priority: .utility) { [weak self] in
                    guard let self else { return }
                    _ = try? await self.getChunk(header: header, chunkIndex: target)
                }
                break // One 4-chunk coalesced read-ahead batch at a time
            }
        }
    }

    private func hasChunkReadyOrInflight(_ chunkIndex: Int) -> Bool {
        let inMem: Bool = stateLock.withLock {
            ramChunks[chunkIndex] != nil || inflightTasks[chunkIndex] != nil
        }
        if inMem { return true }
        return cache.contains(key: PiksMediaCache.videoChunkKey(mediaId, chunkIndex: chunkIndex), vault: true)
    }

    private func getRamChunk(index: Int) -> Data? {
        stateLock.withLock {
            guard let data = ramChunks[index] else { return nil }
            if let pos = ramLruOrder.firstIndex(of: index) {
                ramLruOrder.remove(at: pos)
            }
            ramLruOrder.append(index)
            return data
        }
    }

    private func putRamChunk(index: Int, data: Data) {
        stateLock.withLock {
            guard !released else { return }
            ramChunks[index] = data
            if let pos = ramLruOrder.firstIndex(of: index) {
                ramLruOrder.remove(at: pos)
            }
            ramLruOrder.append(index)
            while ramLruOrder.count > maxRamChunks {
                let oldest = ramLruOrder.removeFirst()
                ramChunks[oldest]?.zeroOut()
                ramChunks.removeValue(forKey: oldest)
            }
        }
    }

    private func fileExtensionForMime(_ mime: String) -> String {
        switch mime.lowercased() {
        case "video/quicktime": return "mov"
        case "video/webm": return "webm"
        case "video/x-matroska": return "mkv"
        default: return "mp4"
        }
    }
}

/// Helper creating configured AVPlayerItem for both encrypted (PIKS1) and standard videos.
public enum PiksVideoPlayerFactory {
    public struct PreparedVideo {
        public let playerItem: AVPlayerItem
        public let encryptedLoader: PiksEncryptedResourceLoader?
        public let asset: AVURLAsset
    }

    public static func prepare(
        item: MediaItem,
        api: PiksApiClient,
        vault: VaultManager,
        cache: PiksMediaCache
    ) async -> PreparedVideo? {
        if item.isEncrypted {
            guard var fek = vault.unwrapItemFileKey(item) else { return nil }
            defer { fek.zeroOut() }
            let meta = await vault.getDecryptedMetadata(for: item)
            let mime = meta?.mimeType ?? item.mimeType ?? "video/mp4"
            let loader = PiksEncryptedResourceLoader(
                api: api,
                mediaId: item.id,
                mediaUrl: api.mediaBlobUrl(mediaId: item.id),
                mimeType: mime,
                fileKey: fek,
                cache: cache,
                encryptedSizeBytes: item.encryptedSizeBytes
            )
            let asset = loader.makeAsset()
            return PreparedVideo(playerItem: AVPlayerItem(asset: asset), encryptedLoader: loader, asset: asset)
        } else {
            // Prefer direct presigned R2/S3 URL for fastest streaming; fall back to cookie-authenticated VPS URL
            if let direct = await api.getDirectMediaUrl(mediaId: item.id), let url = URL(string: direct) {
                let asset = AVURLAsset(url: url)
                return PreparedVideo(playerItem: AVPlayerItem(asset: asset), encryptedLoader: nil, asset: asset)
            }
            let blobStr = api.mediaBlobUrl(mediaId: item.id)
            guard let url = URL(string: blobStr) else { return nil }
            var headers: [String: String] = [:]
            if let cookie = api.cookieStore.cookieHeader(for: url) {
                headers["Cookie"] = cookie
            }
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            return PreparedVideo(playerItem: AVPlayerItem(asset: asset), encryptedLoader: nil, asset: asset)
        }
    }
}
