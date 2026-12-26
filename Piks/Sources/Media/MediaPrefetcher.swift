import Foundation
import UIKit
import ImageIO
import AVFoundation
import PiksCore

/// Single-flight high-FPS image & thumbnail loader and HD Lightbox prefetcher.
/// - Deduplicates concurrent fetches for the same media item
/// - Decodes downsampled EXIF-oriented UIImages via ImageIO in a single pass
/// - Maintains fast RAM NSCache + lock-free PiksMediaCache disk cache
/// - Pre-warms +/-1 neighbor HD photos for zero-lag Lightbox swiping
/// - Automatically repairs missing encrypted video thumbnails on-device
public final class MediaPrefetcher: @unchecked Sendable {
    private let api: PiksApiClient
    private let vault: VaultManager
    private let cache: PiksMediaCache

    private let thumbRamCache = NSCache<NSString, UIImage>()
    private let fullRamCache = NSCache<NSString, UIImage>()
    private let vaultThumbRamCache = NSCache<NSString, UIImage>()
    private let vaultFullRamCache = NSCache<NSString, UIImage>()
    private let inflightLock = NSLock()
    private var inflightThumbs: [String: Task<UIImage?, Never>] = [:]
    private var inflightFull: [String: Task<UIImage?, Never>] = [:]
    private var videoThumbRepairAttempted = Set<String>()
    private let decodeQueue = DispatchQueue(label: "com.piks.ios.media.decode", qos: .userInitiated, attributes: .concurrent)
    private let thumbNetworkConcurrency = AsyncSemaphore(value: 8)
    private let thumbPrefetchConcurrency = AsyncSemaphore(value: 4)
    private let videoRepairConcurrency = AsyncSemaphore(value: 2)

    public init(api: PiksApiClient, vault: VaultManager, cache: PiksMediaCache) {
        self.api = api
        self.vault = vault
        self.cache = cache
        thumbRamCache.countLimit = 800
        thumbRamCache.totalCostLimit = 96 * 1024 * 1024
        fullRamCache.countLimit = 12
        fullRamCache.totalCostLimit = 96 * 1024 * 1024
        vaultThumbRamCache.countLimit = 800
        vaultThumbRamCache.totalCostLimit = 96 * 1024 * 1024
        vaultFullRamCache.countLimit = 12
        vaultFullRamCache.totalCostLimit = 96 * 1024 * 1024
    }

    public func clearMemoryCaches() {
        thumbRamCache.removeAllObjects()
        fullRamCache.removeAllObjects()
        clearVaultMemoryCaches()
    }

    public func clearFullMemoryCaches() {
        fullRamCache.removeAllObjects()
        vaultFullRamCache.removeAllObjects()
    }

    public func clearThumbnailMemoryCaches() {
        thumbRamCache.removeAllObjects()
        vaultThumbRamCache.removeAllObjects()
    }

    public func clearVaultMemoryCaches() {
        vaultThumbRamCache.removeAllObjects()
        vaultFullRamCache.removeAllObjects()
        inflightLock.withLock {
            videoThumbRepairAttempted.removeAll()
        }
    }

    public func cachedThumbnail(mediaId: String, isEncrypted: Bool) -> UIImage? {
        let cache = isEncrypted ? vaultThumbRamCache : thumbRamCache
        return cache.object(forKey: mediaId as NSString)
    }

    public func cachedFullImage(mediaId: String, isEncrypted: Bool) -> UIImage? {
        let cache = isEncrypted ? vaultFullRamCache : fullRamCache
        return cache.object(forKey: mediaId as NSString)
    }

    public func loadThumbnail(for item: MediaItem, maxPixelSize: Int = 420) async -> UIImage? {
        let ramCache = item.isEncrypted ? vaultThumbRamCache : thumbRamCache
        if item.isEncrypted && !vault.isUnlocked() && vault.unwrapItemFileKey(item) == nil {
            return nil
        }
        if let hit = ramCache.object(forKey: item.id as NSString) {
            return hit
        }

        let existing: Task<UIImage?, Never>? = inflightLock.withLock { inflightThumbs[item.id] }
        if let existing { return await existing.value }

        let task = Task<UIImage?, Never>(priority: .userInitiated) { [weak self] in
            guard let self else { return nil }
            defer {
                self.inflightLock.withLock { _ = self.inflightThumbs.removeValue(forKey: item.id) }
            }

            if item.isEncrypted && !self.vault.isUnlocked() && self.vault.unwrapItemFileKey(item) == nil {
                return nil
            }

            // Fast local path BEFORE waiting on the network semaphore:
            // 1) Decrypted / standard disk thumbnail
            // 2) Encrypted thumbnail ciphertext (`thumbs_cipher/`, survives Vault lock) decrypted locally in <1 ms
            let key = PiksMediaCache.photoThumbKey(item.id)
            if let localImg: UIImage = await self.runOnDecodeQueue({
                if let diskBytes = self.cache.get(key: key, vault: item.isEncrypted) {
                    return Self.decodeImage(from: diskBytes, maxPixelSize: maxPixelSize)
                }
                if item.isEncrypted {
                    if let ramThumb = self.vault.getCachedDecryptedThumb(mediaId: item.id) {
                        return Self.decodeImage(from: ramThumb, maxPixelSize: maxPixelSize)
                    }
                    if let cipherBytes = self.cache.getThumbCipher(mediaId: item.id),
                       var fek = self.vault.unwrapItemFileKey(item) {
                        defer { fek.zeroOut() }
                        if let plainBytes = try? PiksCryptoEngine.decryptBufferPiks1(ciphertext: cipherBytes, fileKey: fek) {
                            self.vault.putCachedDecryptedThumb(mediaId: item.id, bytes: plainBytes)
                            self.cache.putAsync(key: key, bytes: plainBytes, vault: true)
                            return Self.decodeImage(from: plainBytes, maxPixelSize: maxPixelSize)
                        }
                    }
                }
                return nil
            }) {
                if !item.isEncrypted || self.vault.isUnlocked() {
                    ramCache.setObject(localImg, forKey: item.id as NSString)
                }
                return localImg
            }

            // Encrypted videos missing `hasThumb`: auto-repair directly from the gallery grid via HTTP 206 streaming
            // (matches Android PiksCoilComponents + PiksEncryptedMediaDataSource — never downloads full video blob).
            if item.isEncrypted && item.isVideo && !item.hasThumb {
                return await self.repairEncryptedVideoThumbnailFromGrid(item: item)
            }

            await self.thumbNetworkConcurrency.wait()
            defer { Task { await self.thumbNetworkConcurrency.signal() } }

            let url = item.hasThumb ? self.api.mediaThumbUrl(mediaId: item.id) : self.api.mediaBlobUrl(mediaId: item.id)
            do {
                let rawBytes = try await self.api.fetchBytes(url: url)
                guard !rawBytes.isEmpty else { return nil }
                if item.isEncrypted && item.hasThumb {
                    self.cache.putThumbCipherAsync(mediaId: item.id, bytes: rawBytes)
                }
                let decoded: UIImage? = await self.runOnDecodeQueue {
                    let plainBytes: Data
                    if item.isEncrypted {
                        guard var fek = self.vault.unwrapItemFileKey(item) else { return nil }
                        defer { fek.zeroOut() }
                        guard let dec = try? PiksCryptoEngine.decryptBufferPiks1(ciphertext: rawBytes, fileKey: fek) else {
                            return nil
                        }
                        plainBytes = dec
                        self.vault.putCachedDecryptedThumb(mediaId: item.id, bytes: plainBytes)
                    } else {
                        plainBytes = rawBytes
                    }
                    self.cache.putAsync(key: key, bytes: plainBytes, vault: item.isEncrypted)
                    return Self.decodeImage(from: plainBytes, maxPixelSize: maxPixelSize)
                }
                if let decoded {
                    if !item.isEncrypted || self.vault.isUnlocked() {
                        ramCache.setObject(decoded, forKey: item.id as NSString)
                    }
                    return decoded
                }
            } catch {
                return nil
            }
            return nil
        }

        inflightLock.withLock { inflightThumbs[item.id] = task }
        return await task.value
    }

    /// Low-priority scroll-ahead thumbnail prefetcher for upcoming gallery grid rows.
    public func prefetchThumbnails(items: [MediaItem], maxPixelSize: Int = 420) {
        for item in items {
            if item.isEncrypted && !vault.isUnlocked() { continue }
            if cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted) != nil { continue }
            let alreadyInflight = inflightLock.withLock { inflightThumbs[item.id] != nil }
            if alreadyInflight { continue }
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                await self.thumbPrefetchConcurrency.wait()
                defer { Task { await self.thumbPrefetchConcurrency.signal() } }
                if self.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted) != nil { return }
                _ = await self.loadThumbnail(for: item, maxPixelSize: maxPixelSize)
            }
        }
    }

    /// Loads an album cover thumbnail by media ID, fetching full `MediaItem` key metadata via
    /// `GET /api/media/:id` when an encrypted cover is not yet cached locally.
    public func loadAlbumCover(coverMediaId: String, isEncrypted: Bool, maxPixelSize: Int = 420) async -> UIImage? {
        let ramCache = isEncrypted ? vaultThumbRamCache : thumbRamCache
        if isEncrypted && !vault.isUnlocked() {
            return nil
        }
        if let hit = ramCache.object(forKey: coverMediaId as NSString) {
            return hit
        }

        let existing: Task<UIImage?, Never>? = inflightLock.withLock { inflightThumbs[coverMediaId] }
        if let existing { return await existing.value }

        let task = Task<UIImage?, Never>(priority: .userInitiated) { [weak self] in
            guard let self else { return nil }
            defer {
                self.inflightLock.withLock { _ = self.inflightThumbs.removeValue(forKey: coverMediaId) }
            }

            if isEncrypted && !self.vault.isUnlocked() {
                return nil
            }

            // Local disk / RAM check before network semaphore
            let key = PiksMediaCache.photoThumbKey(coverMediaId)
            if let diskImg: UIImage = await self.runOnDecodeQueue({
                if let diskBytes = self.cache.get(key: key, vault: isEncrypted) {
                    return Self.decodeImage(from: diskBytes, maxPixelSize: maxPixelSize)
                }
                if isEncrypted, let ramThumb = self.vault.getCachedDecryptedThumb(mediaId: coverMediaId) {
                    return Self.decodeImage(from: ramThumb, maxPixelSize: maxPixelSize)
                }
                return nil
            }) {
                if !isEncrypted || self.vault.isUnlocked() {
                    ramCache.setObject(diskImg, forKey: coverMediaId as NSString)
                }
                return diskImg
            }

            await self.thumbNetworkConcurrency.wait()
            defer { Task { await self.thumbNetworkConcurrency.signal() } }

            do {
                if !isEncrypted {
                    let rawBytes = try await self.api.fetchBytes(url: self.api.mediaThumbUrl(mediaId: coverMediaId))
                    guard !rawBytes.isEmpty else { return nil }
                    let decoded: UIImage? = await self.runOnDecodeQueue {
                        self.cache.putAsync(key: key, bytes: rawBytes, vault: false)
                        return Self.decodeImage(from: rawBytes, maxPixelSize: maxPixelSize)
                    }
                    if let decoded {
                        ramCache.setObject(decoded, forKey: coverMediaId as NSString)
                    }
                    return decoded
                }

                // Fetch full MediaItem so encryptedFileKeyB64 / sharedEncryptedFileKeyB64 are populated
                let fullItem = try await self.api.getMedia(id: coverMediaId)
                // Never download a full video blob just for an album cover thumbnail
                if fullItem.isVideo && !fullItem.hasThumb {
                    return nil
                }
                let rawBytes: Data
                if let cachedCipher = self.cache.getThumbCipher(mediaId: fullItem.id) {
                    rawBytes = cachedCipher
                } else {
                    let url = fullItem.hasThumb
                        ? self.api.mediaThumbUrl(mediaId: fullItem.id)
                        : self.api.mediaBlobUrl(mediaId: fullItem.id)
                    rawBytes = try await self.api.fetchBytes(url: url)
                    guard !rawBytes.isEmpty else { return nil }
                    if fullItem.hasThumb {
                        self.cache.putThumbCipherAsync(mediaId: fullItem.id, bytes: rawBytes)
                    }
                }

                let decoded: UIImage? = await self.runOnDecodeQueue {
                    guard var fek = self.vault.unwrapItemFileKey(fullItem) else { return nil }
                    defer { fek.zeroOut() }
                    guard let plainBytes = try? PiksCryptoEngine.decryptBufferPiks1(ciphertext: rawBytes, fileKey: fek) else {
                        return nil
                    }
                    self.vault.putCachedDecryptedThumb(mediaId: coverMediaId, bytes: plainBytes)
                    self.cache.putAsync(key: key, bytes: plainBytes, vault: true)
                    return Self.decodeImage(from: plainBytes, maxPixelSize: maxPixelSize)
                }
                if let decoded, self.vault.isUnlocked() {
                    ramCache.setObject(decoded, forKey: coverMediaId as NSString)
                }
                return decoded
            } catch {
                return nil
            }
        }

        inflightLock.withLock { inflightThumbs[coverMediaId] = task }
        return await task.value
    }

    public func loadFullImage(
        for item: MediaItem,
        maxPixelSize: Int = 2400,
        skipRamCache: Bool = false,
        onProgress: (@Sendable (String, Int?) -> Void)? = nil
    ) async -> UIImage? {
        guard !item.isVideo else { return await loadThumbnail(for: item, maxPixelSize: 800) }
        let ramCache = item.isEncrypted ? vaultFullRamCache : fullRamCache
        if item.isEncrypted && !vault.isUnlocked() && vault.unwrapItemFileKey(item) == nil {
            return nil
        }
        if !skipRamCache, let hit = ramCache.object(forKey: item.id as NSString) {
            return hit
        }

        if !skipRamCache, let existing: Task<UIImage?, Never> = inflightLock.withLock({ inflightFull[item.id] }) {
            return await existing.value
        }

        let task = Task<UIImage?, Never>(priority: .userInitiated) { [weak self] in
            guard let self else { return nil }
            defer {
                self.inflightLock.withLock { _ = self.inflightFull.removeValue(forKey: item.id) }
            }
            let key = PiksMediaCache.photoFullKey(item.id)
            if !skipRamCache, let diskImg: UIImage = await self.runOnDecodeQueue({
                guard let diskBytes = self.cache.get(key: key, vault: item.isEncrypted) else { return nil }
                return Self.decodeImage(from: diskBytes, maxPixelSize: maxPixelSize)
            }) {
                if !item.isEncrypted || self.vault.isUnlocked() {
                    ramCache.setObject(diskImg, forKey: item.id as NSString)
                }
                return diskImg
            }

            do {
                onProgress?("Downloading HD…", 0)
                let rawBytes = try await self.api.fetchBytesWithProgressDirect(
                    mediaId: item.id,
                    fallbackUrl: self.api.mediaBlobUrl(mediaId: item.id),
                    expectedTotalBytes: item.encryptedSizeBytes ?? item.sizeBytes,
                    onProgress: { read, total in
                        let pct: Int? = total > 0 ? min(100, max(0, Int((Double(read) / Double(total)) * 100.0))) : nil
                        onProgress?("Downloading HD…", pct)
                    }
                )
                if item.isEncrypted {
                    onProgress?("Decrypting…", nil)
                }
                let decoded: UIImage? = await self.runOnDecodeQueue {
                    let plainBytes: Data
                    if item.isEncrypted {
                        guard var fek = self.vault.unwrapItemFileKey(item) else { return nil }
                        defer { fek.zeroOut() }
                        guard let dec = try? PiksCryptoEngine.decryptBufferPiks1(ciphertext: rawBytes, fileKey: fek) else {
                            return nil
                        }
                        plainBytes = dec
                    } else {
                        plainBytes = rawBytes
                    }
                    self.cache.putAsync(key: key, bytes: plainBytes, vault: item.isEncrypted)
                    return Self.decodeImage(from: plainBytes, maxPixelSize: maxPixelSize)
                }
                if let decoded {
                    if !item.isEncrypted || self.vault.isUnlocked() {
                        ramCache.setObject(decoded, forKey: item.id as NSString)
                    }
                    return decoded
                }
            } catch {
                return nil
            }
            return nil
        }

        inflightLock.withLock { inflightFull[item.id] = task }
        return await task.value
    }

    /// Generates & uploads an encrypted JPEG thumbnail for an encrypted photo missing `hasThumb`.
    public func repairEncryptedPhotoThumbnailIfNeeded(item: MediaItem, image: UIImage) async {
        guard item.isEncrypted, !item.isVideo, !item.hasThumb, vault.isUnlocked() else { return }
        guard var fek = vault.unwrapItemFileKey(item) else { return }
        defer { fek.zeroOut() }

        let maxDim: CGFloat = 480
        let scale = min(1.0, maxDim / max(image.size.width, image.size.height, 1))
        let targetSize = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let thumbImg = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = thumbImg.jpegData(compressionQuality: 0.78) else { return }
        do {
            let encThumb = try PiksCryptoEngine.encryptBufferPiks1(plaintext: jpeg, fileKey: fek)
            guard encThumb.count <= 2 * 1024 * 1024 else { return }
            cache.putThumbCipherAsync(mediaId: item.id, bytes: encThumb)
            _ = try? await api.updateEncryptedThumb(mediaId: item.id, bytes: encThumb)
            vault.putCachedDecryptedThumb(mediaId: item.id, bytes: jpeg)
            cache.putAsync(key: PiksMediaCache.photoThumbKey(item.id), bytes: jpeg, vault: true)
            vaultThumbRamCache.setObject(thumbImg, forKey: item.id as NSString)
        } catch {
            // Best-effort backfill
        }
    }

    public func prefetchNeighbors(items: [MediaItem], around index: Int) {
        let targets = [index - 1, index + 1].filter { $0 >= 0 && $0 < items.count }
        for idx in targets {
            let neighbor = items[idx]
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                if !neighbor.isVideo {
                    _ = await self.loadFullImage(for: neighbor)
                } else {
                    _ = await self.loadThumbnail(for: neighbor)
                }
            }
        }
    }

    /// Reports why a profile photo failed to load (wired to Diagnostics by the app container).
    public var onAvatarError: (@Sendable (String) -> Void)?

    public func loadAvatar(userId: String, version: String?) async -> UIImage? {
        let cacheKey = "avatar_\(userId)_\(version ?? "0")"
        if let hit = thumbRamCache.object(forKey: cacheKey as NSString) { return hit }
        let url = api.userAvatarUrl(userId: userId, version: version)
        do {
            let data = try await api.fetchBytes(url: url)
            if let img = Self.decodeImage(from: data, maxPixelSize: 256) {
                thumbRamCache.setObject(img, forKey: cacheKey as NSString)
                return img
            }
            onAvatarError?("Profile photo could not be decoded (\(data.count) bytes)")
        } catch {
            onAvatarError?("Profile photo failed: \(error)")
        }
        return nil
    }

    /// Repairs a missing encrypted video thumbnail directly from the Gallery Grid via HTTP 206 Range streaming
    /// (`PiksEncryptedResourceLoader`), decrypting only the minimal MP4 moov + initial keyframe chunks.
    private func repairEncryptedVideoThumbnailFromGrid(item: MediaItem) async -> UIImage? {
        let shouldAttempt: Bool = inflightLock.withLock {
            if videoThumbRepairAttempted.contains(item.id) { return false }
            videoThumbRepairAttempted.insert(item.id)
            return true
        }
        guard shouldAttempt else { return nil }

        await videoRepairConcurrency.wait()
        defer { Task { await videoRepairConcurrency.signal() } }

        guard var fek = vault.unwrapItemFileKey(item) else { return nil }
        defer { fek.zeroOut() }

        let mime = vault.getCachedMetadata(mediaId: item.id)?.mimeType ?? item.mimeType ?? "video/mp4"
        let loader = PiksEncryptedResourceLoader(
            api: api,
            mediaId: item.id,
            mediaUrl: api.mediaBlobUrl(mediaId: item.id),
            mimeType: mime,
            fileKey: fek,
            cache: cache,
            encryptedSizeBytes: item.encryptedSizeBytes ?? item.sizeBytes
        )
        defer { loader.release() }

        let asset = loader.makeAsset()
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)

        do {
            let (cgImage, _) = try await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
            let uiImg = UIImage(cgImage: cgImage)
            guard let jpeg = uiImg.jpegData(compressionQuality: 0.78) else { return uiImg }
            let encThumb = try PiksCryptoEngine.encryptBufferPiks1(plaintext: jpeg, fileKey: fek)
            cache.putThumbCipherAsync(mediaId: item.id, bytes: encThumb)
            _ = try? await api.updateEncryptedThumb(mediaId: item.id, bytes: encThumb)
            if vault.isUnlocked() {
                vault.putCachedDecryptedThumb(mediaId: item.id, bytes: jpeg)
                cache.putAsync(key: PiksMediaCache.photoThumbKey(item.id), bytes: jpeg, vault: true)
                vaultThumbRamCache.setObject(uiImg, forKey: item.id as NSString)
            }
            return uiImg
        } catch {
            return nil
        }
    }

    /// Generates & uploads an encrypted JPEG thumbnail for an encrypted video missing `hasThumb`.
    public func repairEncryptedVideoThumbnailIfNeeded(item: MediaItem, asset: AVAsset) async {
        guard item.isEncrypted, item.isVideo, !item.hasThumb else { return }
        guard var fek = vault.unwrapItemFileKey(item) else { return }
        defer { fek.zeroOut() }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        do {
            let (cgImage, _) = try await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600))
            let uiImg = UIImage(cgImage: cgImage)
            guard let jpeg = uiImg.jpegData(compressionQuality: 0.78) else { return }
            let encThumb = try PiksCryptoEngine.encryptBufferPiks1(plaintext: jpeg, fileKey: fek)
            cache.putThumbCipherAsync(mediaId: item.id, bytes: encThumb)
            _ = try await api.updateEncryptedThumb(mediaId: item.id, bytes: encThumb)
            if vault.isUnlocked() {
                vault.putCachedDecryptedThumb(mediaId: item.id, bytes: jpeg)
                cache.putAsync(key: PiksMediaCache.photoThumbKey(item.id), bytes: jpeg, vault: true)
                vaultThumbRamCache.setObject(uiImg, forKey: item.id as NSString)
            }
        } catch {
            // Best-effort thumbnail repair
        }
    }

    private func runOnDecodeQueue<T>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in
            decodeQueue.async {
                cont.resume(returning: work())
            }
        }
    }

    public static func decodeImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }
}

actor AsyncSemaphore {
    private var value: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(value: Int) {
        self.value = value
    }

    func wait() async {
        if value > 0 {
            value -= 1
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    func signal() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            value += 1
        }
    }
}
