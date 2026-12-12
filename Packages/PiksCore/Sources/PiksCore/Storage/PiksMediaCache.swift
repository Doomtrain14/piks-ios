import Foundation

public struct MediaCacheStats: Equatable, Sendable {
    public let usedBytes: Int64
    public let vaultBytes: Int64
    public let fileCount: Int

    public init(usedBytes: Int64 = 0, vaultBytes: Int64 = 0, fileCount: Int = 0) {
        self.usedBytes = usedBytes
        self.vaultBytes = vaultBytes
        self.fileCount = fileCount
    }
}

/// High-throughput LRU disk cache for photos, thumbnails, and streamed video chunks.
/// - Lock-free concurrent disk reads via atomic temp-file renames
/// - Non-blocking `putAsync(...)` backed by a write-behind RAM map
/// - Isolates decrypted vault media in `vault/` for instant wipe on Vault Lock or Logout
public final class PiksMediaCache: @unchecked Sendable {
    private let rootDir: URL
    private let standardDir: URL
    private let vaultDir: URL
    private let maxBytesProvider: @Sendable () -> Int64

    private let stateLock = NSLock()
    private let writeLock = NSLock()
    private var accessTimes: [String: Int64] = [:]
    private var pendingWrites: [String: Data] = [:]
    private var vaultClearGeneration: Int64 = 0
    private var approxTotalBytes: Int64 = 0
    private var sizeInitialized = false

    private let ioQueue = DispatchQueue(label: "com.piks.ios.cache.io", qos: .utility, attributes: .concurrent)

    public init(rootDir: URL, maxBytesProvider: @escaping @Sendable () -> Int64) {
        self.rootDir = rootDir
        self.standardDir = rootDir.appendingPathComponent("standard", isDirectory: true)
        self.vaultDir = rootDir.appendingPathComponent("vault", isDirectory: true)
        self.maxBytesProvider = maxBytesProvider
        try? FileManager.default.createDirectory(at: standardDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
    }

    public static func photoThumbKey(_ mediaId: String) -> String { "thumb_\(mediaId)" }
    public static func photoFullKey(_ mediaId: String) -> String { "full_\(mediaId)" }
    public static func videoHeaderKey(_ mediaId: String) -> String { "vhdr_\(mediaId)" }
    public static func videoChunkKey(_ mediaId: String, chunkIndex: Int) -> String { "vchk_\(mediaId)_\(chunkIndex)" }

    private func pendingKey(_ key: String, vault: Bool) -> String {
        "\(vault ? "v" : "s"):\(key)"
    }

    private func fileURL(for key: String, vault: Bool) -> URL {
        let safeName = PiksCryptoEngine.sha256Hex(Data(key.utf8))
        return (vault ? vaultDir : standardDir).appendingPathComponent("\(safeName).bin")
    }

    public func contains(key: String, vault: Bool) -> Bool {
        guard maxBytesProvider() > 0 else { return false }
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
        guard maxBytesProvider() > 0 else { return nil }
        let url = fileURL(for: key, vault: vault)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sz = attrs[.size] as? Int64, sz > 0 else { return nil }
        touch(path: url.path)
        return url
    }

    public func get(key: String, vault: Bool) -> Data? {
        guard maxBytesProvider() > 0 else { return nil }
        let pKey = pendingKey(key, vault: vault)
        stateLock.lock()
        let pending = pendingWrites[pKey]
        stateLock.unlock()
        if let pending { return pending }

        let url = fileURL(for: key, vault: vault)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        touch(path: url.path)
        return data
    }

    public func put(key: String, bytes: Data, vault: Bool) {
        let maxBytes = maxBytesProvider()
        guard maxBytes > 0, Int64(bytes.count) <= maxBytes else { return }

        writeLock.lock()
        defer { writeLock.unlock() }

        let dir = vault ? vaultDir : standardDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = fileURL(for: key, vault: vault)
        let oldSize = fileSize(target)
        let tmp = dir.appendingPathComponent("tmp_\(UUID().uuidString).part")
        do {
            try bytes.write(to: tmp, options: [])
            if FileManager.default.fileExists(atPath: target.path) {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
            } else {
                try FileManager.default.moveItem(at: tmp, to: target)
            }
            touch(path: target.path)
            if !sizeInitialized {
                approxTotalBytes = computeCurrentStatsLocked().usedBytes
                sizeInitialized = true
            } else {
                approxTotalBytes += Int64(bytes.count) - oldSize
            }
            if approxTotalBytes > maxBytes {
                evictIfNeededLocked(maxBytes: maxBytes)
            }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    public func putAsync(key: String, bytes: Data, vault: Bool) {
        let maxBytes = maxBytesProvider()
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

    public func clearVault() {
        stateLock.lock()
        vaultClearGeneration += 1
        pendingWrites = pendingWrites.filter { !$0.key.hasPrefix("v:") }
        stateLock.unlock()

        writeLock.lock()
        defer { writeLock.unlock() }
        removeDirectoryContents(vaultDir)
        sizeInitialized = false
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
        approxTotalBytes = 0
        sizeInitialized = true
    }

    public func trimToMaxBytes() {
        let maxBytes = maxBytesProvider()
        if maxBytes <= 0 {
            clearAll()
            return
        }
        writeLock.lock()
        defer { writeLock.unlock() }
        evictIfNeededLocked(maxBytes: maxBytes)
    }

    public func stats() -> MediaCacheStats {
        writeLock.lock()
        defer { writeLock.unlock() }
        return computeCurrentStatsLocked()
    }

    private func touch(path: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        stateLock.lock()
        accessTimes[path] = now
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
        var count = 0
        for f in listFiles(in: standardDir) {
            stdBytes += fileSize(f)
            count += 1
        }
        for f in listFiles(in: vaultDir) {
            vBytes += fileSize(f)
            count += 1
        }
        return MediaCacheStats(usedBytes: stdBytes + vBytes, vaultBytes: vBytes, fileCount: count)
    }

    private func evictIfNeededLocked(maxBytes: Int64) {
        var entries: [(url: URL, size: Int64, lastAccessMs: Int64)] = []
        var total: Int64 = 0

        stateLock.lock()
        let snapshot = accessTimes
        stateLock.unlock()

        for url in listFiles(in: standardDir) + listFiles(in: vaultDir) {
            let sz = fileSize(url)
            let mtimeMs: Int64
            if let recorded = snapshot[url.path] {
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
            approxTotalBytes = total
            sizeInitialized = true
            return
        }

        let target = Int64(Double(maxBytes) * 0.85)
        entries.sort { $0.lastAccessMs < $1.lastAccessMs }
        for e in entries {
            if total <= target { break }
            if (try? FileManager.default.removeItem(at: e.url)) != nil {
                total -= e.size
                stateLock.lock()
                accessTimes.removeValue(forKey: e.url.path)
                stateLock.unlock()
            }
        }
        approxTotalBytes = max(0, total)
        sizeInitialized = true
    }

    private func removeDirectoryContents(_ dir: URL) {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? FileManager.default.removeItem(at: item)
        }
    }
}
