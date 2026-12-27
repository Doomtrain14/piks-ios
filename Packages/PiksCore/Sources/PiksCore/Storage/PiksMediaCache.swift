import Foundation

public struct MediaCacheStats: Equatable, Sendable {
    public let usedBytes: Int64
    public let vaultBytes: Int64
    public let fileCount: Int
    public let thumbUsedBytes: Int64
    public let thumbCipherBytes: Int64
    public let thumbFileCount: Int

    public init(
        usedBytes: Int64 = 0,
        vaultBytes: Int64 = 0,
        fileCount: Int = 0,
        thumbUsedBytes: Int64 = 0,
        thumbCipherBytes: Int64 = 0,
        thumbFileCount: Int = 0
    ) {
        self.usedBytes = usedBytes
        self.vaultBytes = vaultBytes
        self.fileCount = fileCount
        self.thumbUsedBytes = thumbUsedBytes
        self.thumbCipherBytes = thumbCipherBytes
        self.thumbFileCount = thumbFileCount
    }
}

/// High-throughput LRU disk cache with two independent storage pools:
/// 1. Media pool (`standard/`, `vault/`): full-resolution photos & streamed video chunks (`maxBytesProvider`).
/// 2. Thumbnail pool (`thumbs/`, `thumbs_vault/`, `thumbs_cipher/`): dedicated thumbnail budget
///    (`maxThumbBytesProvider`, default 100 MB) so videos/HD photos never evict thumbnails.
///
/// Security invariant:
/// - Decrypted vault files live in `vault/` and `thumbs_vault/`, both wiped immediately by `clearVault()`.
/// - `thumbs_cipher/` stores ONLY raw encrypted PIKS1 ciphertext so encrypted thumbnails survive Vault locks
///   and decrypt locally on unlock with zero server requests; wiped on `clearThumbCache()` or `clearAll()` (logout).
public final class PiksMediaCache: @unchecked Sendable {
    public static let defaultMaxThumbBytes: Int64 = 500 * 1024 * 1024

    private let rootDir: URL
    private let standardDir: URL
    private let vaultDir: URL
    private let thumbsDir: URL
    private let thumbsVaultDir: URL
    private let thumbsCipherDir: URL
    private let maxBytesProvider: @Sendable () -> Int64
    private let maxThumbBytesProvider: @Sendable () -> Int64

    private let stateLock = NSLock()
    private let writeLock = NSLock()
    private var accessTimes: [String: Int64] = [:]
    private var lastAccessTick: Int64 = 0
    private var pendingWrites: [String: Data] = [:]
    private var vaultClearGeneration: Int64 = 0
    private var approxMediaBytes: Int64 = 0
    private var approxThumbBytes: Int64 = 0
    private var sizeInitialized = false

    private let ioQueue = DispatchQueue(label: "com.piks.ios.cache.io", qos: .utility, attributes: .concurrent)

    public init(
        rootDir: URL,
        maxBytesProvider: @escaping @Sendable () -> Int64,
        maxThumbBytesProvider: @escaping @Sendable () -> Int64 = { PiksMediaCache.defaultMaxThumbBytes }
    ) {
        let canonicalRoot = rootDir.resolvingSymlinksInPath().standardizedFileURL
        self.rootDir = canonicalRoot
        self.standardDir = canonicalRoot.appendingPathComponent("standard", isDirectory: true)
        self.vaultDir = canonicalRoot.appendingPathComponent("vault", isDirectory: true)
        self.thumbsDir = canonicalRoot.appendingPathComponent("thumbs", isDirectory: true)
        self.thumbsVaultDir = canonicalRoot.appendingPathComponent("thumbs_vault", isDirectory: true)
        self.thumbsCipherDir = canonicalRoot.appendingPathComponent("thumbs_cipher", isDirectory: true)
        self.maxBytesProvider = maxBytesProvider
        self.maxThumbBytesProvider = maxThumbBytesProvider
        for dir in [standardDir, vaultDir, thumbsDir, thumbsVaultDir, thumbsCipherDir] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    public static func photoThumbKey(_ mediaId: String) -> String { "thumb_\(mediaId)" }
    public static func photoFullKey(_ mediaId: String) -> String { "full_\(mediaId)" }
    public static func videoHeaderKey(_ mediaId: String) -> String { "vhdr_\(mediaId)" }
    public static func videoChunkKey(_ mediaId: String, chunkIndex: Int) -> String { "vchk_\(mediaId)_\(chunkIndex)" }

    private func isThumbKey(_ key: String) -> Bool {
        key.hasPrefix("thumb_")
    }

    private func budget(for key: String) -> Int64 {
        isThumbKey(key) ? maxThumbBytesProvider() : maxBytesProvider()
    }

    private func pendingKey(_ key: String, vault: Bool) -> String {
        if isThumbKey(key) {
            return "\(vault ? "tv" : "ts"):\(key)"
        }
        return "\(vault ? "v" : "s"):\(key)"
    }

    private func cipherPendingKey(_ mediaId: String) -> String {
        "tc:\(mediaId)"
    }

    private func directory(for key: String, vault: Bool) -> URL {
        if isThumbKey(key) {
            return vault ? thumbsVaultDir : thumbsDir
        }
        return vault ? vaultDir : standardDir
    }

    private func fileURL(for key: String, vault: Bool) -> URL {
        let safeName = PiksCryptoEngine.sha256Hex(Data(key.utf8))
        return directory(for: key, vault: vault).appendingPathComponent("\(safeName).bin")
    }

    private func thumbCipherURL(for mediaId: String) -> URL {
        let safeName = PiksCryptoEngine.sha256Hex(Data("tc_\(mediaId)".utf8))
        return thumbsCipherDir.appendingPathComponent("\(safeName).bin")
    }

    public func contains(key: String, vault: Bool) -> Bool {
        guard budget(for: key) > 0 else { return false }
        let pKey = pendingKey(key, vault: vault)
        stateLock.lock()
        let inPending = pendingWrites[pKey] != nil
        stateLock.unlock()
        if inPending { return true }
        let url = fileURL(for: key, vault: vault)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sz = attrs[.size] as? Int64 else { return false }
        return sz > 0
    }

    public func fileForRead(key: String, vault: Bool) -> URL? {
        guard budget(for: key) > 0 else { return nil }
        let url = fileURL(for: key, vault: vault)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sz = attrs[.size] as? Int64, sz > 0 else { return nil }
        touch(url: url)
        return url
    }

    public func get(key: String, vault: Bool) -> Data? {
        guard budget(for: key) > 0 else { return nil }
        let pKey = pendingKey(key, vault: vault)
        stateLock.lock()
        let pending = pendingWrites[pKey]
        stateLock.unlock()
        if let pending { return pending }

        let url = fileURL(for: key, vault: vault)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        touch(url: url)
        return data
    }

    /// Reads raw encrypted PIKS1 thumbnail ciphertext from `thumbs_cipher/` (survives Vault lock).
    public func getThumbCipher(mediaId: String) -> Data? {
        guard maxThumbBytesProvider() > 0 else { return nil }
        let pKey = cipherPendingKey(mediaId)
        stateLock.lock()
        let pending = pendingWrites[pKey]
        stateLock.unlock()
        if let pending { return pending }

        let url = thumbCipherURL(for: mediaId)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        touch(url: url)
        return data
    }

    public func putThumbCipher(mediaId: String, bytes: Data) {
        let maxBytes = maxThumbBytesProvider()
        guard maxBytes > 0, !bytes.isEmpty, Int64(bytes.count) <= maxBytes else { return }
        writeAtomically(
            dir: thumbsCipherDir,
            target: thumbCipherURL(for: mediaId),
            bytes: bytes,
            isThumb: true,
            maxBytes: maxBytes
        )
    }

    public func putThumbCipherAsync(mediaId: String, bytes: Data) {
        let maxBytes = maxThumbBytesProvider()
        guard maxBytes > 0, !bytes.isEmpty, Int64(bytes.count) <= maxBytes else { return }
        let pKey = cipherPendingKey(mediaId)
        stateLock.lock()
        pendingWrites[pKey] = bytes
        stateLock.unlock()

        ioQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self.pendingWrites.removeValue(forKey: pKey)
                self.stateLock.unlock()
            }
            self.putThumbCipher(mediaId: mediaId, bytes: bytes)
        }
    }

    public func put(key: String, bytes: Data, vault: Bool) {
        let isThumb = isThumbKey(key)
        let maxBytes = isThumb ? maxThumbBytesProvider() : maxBytesProvider()
        guard maxBytes > 0, Int64(bytes.count) <= maxBytes else { return }
        writeAtomically(
            dir: directory(for: key, vault: vault),
            target: fileURL(for: key, vault: vault),
            bytes: bytes,
            isThumb: isThumb,
            maxBytes: maxBytes
        )
    }

    private func writeAtomically(dir: URL, target: URL, bytes: Data, isThumb: Bool, maxBytes: Int64) {
        writeLock.lock()
        defer { writeLock.unlock() }

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let oldSize = fileSize(target)
        let tmp = dir.appendingPathComponent("tmp_\(UUID().uuidString).part")
        do {
            try bytes.write(to: tmp, options: [])
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: target)
            }
            touch(url: target)
            if !sizeInitialized {
                let s = computeCurrentStatsLocked()
                approxMediaBytes = s.usedBytes
                approxThumbBytes = s.thumbUsedBytes
                sizeInitialized = true
            } else if isThumb {
                approxThumbBytes = max(0, approxThumbBytes + Int64(bytes.count) - oldSize)
            } else {
                approxMediaBytes = max(0, approxMediaBytes + Int64(bytes.count) - oldSize)
            }
            if isThumb && approxThumbBytes > maxBytes {
                evictThumbsIfNeededLocked(maxBytes: maxBytes)
            } else if !isThumb && approxMediaBytes > maxBytes {
                evictMediaIfNeededLocked(maxBytes: maxBytes)
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    public func putAsync(key: String, bytes: Data, vault: Bool) {
        let maxBytes = budget(for: key)
        guard maxBytes > 0, Int64(bytes.count) <= maxBytes else { return }
        let pKey = pendingKey(key, vault: vault)
        stateLock.lock()
        let gen = vaultClearGeneration
        pendingWrites[pKey] = bytes
        stateLock.unlock()

        ioQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self.pendingWrites.removeValue(forKey: pKey)
                self.stateLock.unlock()
            }
            if vault {
                self.stateLock.lock()
                let stillValid = (self.vaultClearGeneration == gen)
                self.stateLock.unlock()
                if !stillValid { return }
            }
            self.put(key: key, bytes: bytes, vault: vault)
        }
    }

    /// Wipes decrypted Vault plaintext (`vault/` and `thumbs_vault/`), preserving opaque ciphertext in `thumbs_cipher/`.
    public func clearVault() {
        stateLock.lock()
        vaultClearGeneration += 1
        pendingWrites = pendingWrites.filter { !$0.key.hasPrefix("v:") && !$0.key.hasPrefix("tv:") }
        stateLock.unlock()

        writeLock.lock()
        defer { writeLock.unlock() }
        removeDirectoryContents(vaultDir)
        removeDirectoryContents(thumbsVaultDir)
        sizeInitialized = false
    }

    public func clearMediaOnly() {
        stateLock.lock()
        vaultClearGeneration += 1
        pendingWrites = pendingWrites.filter { !$0.key.hasPrefix("s:") && !$0.key.hasPrefix("v:") }
        stateLock.unlock()

        writeLock.lock()
        defer { writeLock.unlock() }
        removeDirectoryContents(standardDir)
        removeDirectoryContents(vaultDir)
        approxMediaBytes = 0
    }

    public func clearThumbCache() {
        stateLock.lock()
        pendingWrites = pendingWrites.filter {
            !$0.key.hasPrefix("ts:") && !$0.key.hasPrefix("tv:") && !$0.key.hasPrefix("tc:")
        }
        stateLock.unlock()

        writeLock.lock()
        defer { writeLock.unlock() }
        removeDirectoryContents(thumbsDir)
        removeDirectoryContents(thumbsVaultDir)
        removeDirectoryContents(thumbsCipherDir)
        approxThumbBytes = 0
    }

    public func clearAll() {
        stateLock.lock()
        vaultClearGeneration += 1
        pendingWrites.removeAll()
        accessTimes.removeAll()
        stateLock.unlock()

        writeLock.lock()
        defer { writeLock.unlock() }
        removeDirectoryContents(standardDir)
        removeDirectoryContents(vaultDir)
        removeDirectoryContents(thumbsDir)
        removeDirectoryContents(thumbsVaultDir)
        removeDirectoryContents(thumbsCipherDir)
        approxMediaBytes = 0
        approxThumbBytes = 0
        sizeInitialized = true
    }

    public func trimToMaxBytes() {
        let maxBytes = maxBytesProvider()
        if maxBytes <= 0 {
            clearMediaOnly()
            return
        }
        writeLock.lock()
        defer { writeLock.unlock() }
        evictMediaIfNeededLocked(maxBytes: maxBytes)
    }

    public func trimThumbToMaxBytes() {
        let maxBytes = maxThumbBytesProvider()
        if maxBytes <= 0 {
            clearThumbCache()
            return
        }
        writeLock.lock()
        defer { writeLock.unlock() }
        evictThumbsIfNeededLocked(maxBytes: maxBytes)
    }

    public func stats() -> MediaCacheStats {
        writeLock.lock()
        defer { writeLock.unlock() }
        return computeCurrentStatsLocked()
    }

    private func accessKey(for url: URL) -> String {
        "\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)"
    }

    private func touch(url: URL) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let key = accessKey(for: url)
        stateLock.lock()
        lastAccessTick = max(now, lastAccessTick + 1)
        accessTimes[key] = lastAccessTick
        stateLock.unlock()
    }

    private func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    private func listFiles(in dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ))?.filter { $0.pathExtension == "bin" } ?? []
    }

    private func computeCurrentStatsLocked() -> MediaCacheStats {
        var stdBytes: Int64 = 0
        var vBytes: Int64 = 0
        var mediaCount = 0
        for f in listFiles(in: standardDir) {
            stdBytes += fileSize(f)
            mediaCount += 1
        }
        for f in listFiles(in: vaultDir) {
            vBytes += fileSize(f)
            mediaCount += 1
        }

        var thumbStdBytes: Int64 = 0
        var thumbVaultBytes: Int64 = 0
        var thumbCipherBytes: Int64 = 0
        var thumbCount = 0
        for f in listFiles(in: thumbsDir) {
            thumbStdBytes += fileSize(f)
            thumbCount += 1
        }
        for f in listFiles(in: thumbsVaultDir) {
            thumbVaultBytes += fileSize(f)
            thumbCount += 1
        }
        for f in listFiles(in: thumbsCipherDir) {
            thumbCipherBytes += fileSize(f)
            thumbCount += 1
        }

        let mediaTotal = stdBytes + vBytes
        let thumbTotal = thumbStdBytes + thumbVaultBytes + thumbCipherBytes
        approxMediaBytes = mediaTotal
        approxThumbBytes = thumbTotal
        sizeInitialized = true

        return MediaCacheStats(
            usedBytes: mediaTotal,
            vaultBytes: vBytes,
            fileCount: mediaCount,
            thumbUsedBytes: thumbTotal,
            thumbCipherBytes: thumbCipherBytes,
            thumbFileCount: thumbCount
        )
    }

    private func evictMediaIfNeededLocked(maxBytes: Int64) {
        approxMediaBytes = evictFilesLocked(
            urls: listFiles(in: standardDir) + listFiles(in: vaultDir),
            maxBytes: maxBytes
        )
        sizeInitialized = true
    }

    private func evictThumbsIfNeededLocked(maxBytes: Int64) {
        approxThumbBytes = evictFilesLocked(
            urls: listFiles(in: thumbsDir) + listFiles(in: thumbsVaultDir) + listFiles(in: thumbsCipherDir),
            maxBytes: maxBytes
        )
        sizeInitialized = true
    }

    private func evictFilesLocked(urls: [URL], maxBytes: Int64) -> Int64 {
        var entries: [(url: URL, size: Int64, lastAccessMs: Int64)] = []
        var total: Int64 = 0

        stateLock.lock()
        let snapshot = accessTimes
        stateLock.unlock()

        for url in urls {
            let sz = fileSize(url)
            let key = accessKey(for: url)
            let mtimeMs: Int64
            if let recorded = snapshot[key] {
                mtimeMs = recorded
            } else if let dt = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) {
                mtimeMs = Int64(dt.timeIntervalSince1970 * 1000)
            } else {
                mtimeMs = 0
            }
            entries.append((url, sz, mtimeMs))
            total += sz
        }

        if total <= maxBytes {
            return total
        }

        let target = Int64(Double(maxBytes) * 0.85)
        entries.sort { $0.lastAccessMs < $1.lastAccessMs }
        for e in entries {
            if total <= target { break }
            if (try? FileManager.default.removeItem(at: e.url)) != nil {
                total -= e.size
                let key = accessKey(for: e.url)
                stateLock.lock()
                accessTimes.removeValue(forKey: key)
                stateLock.unlock()
            }
        }
        return max(0, total)
    }

    private func removeDirectoryContents(_ dir: URL) {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? FileManager.default.removeItem(at: item)
        }
    }
}
