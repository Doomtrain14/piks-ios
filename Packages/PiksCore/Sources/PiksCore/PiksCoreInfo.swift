import Foundation
import argon2

public struct SharedPasteboardFile: Codable, Sendable {
    public let filename: String
    public let mediaType: String
    public let data: Data

    public init(filename: String, mediaType: String, data: Data) {
        self.filename = filename
        self.mediaType = mediaType
        self.data = data
    }
}

public struct SharedPasteboardEnvelope: Codable, Sendable {
    public let createdAtEpochSec: Int64
    public let files: [SharedPasteboardFile]

    public init(createdAtEpochSec: Int64 = Int64(Date().timeIntervalSince1970), files: [SharedPasteboardFile]) {
        self.createdAtEpochSec = createdAtEpochSec
        self.files = files
    }
}

public struct SharedPasteboardChunkFileEntry: Codable, Sendable, Equatable {
    public let fileIndex: Int
    public let filename: String
    public let mediaType: String
    public let fileSize: Int64
    public let chunkCount: Int

    public init(fileIndex: Int, filename: String, mediaType: String, fileSize: Int64, chunkCount: Int) {
        self.fileIndex = fileIndex
        self.filename = filename
        self.mediaType = mediaType
        self.fileSize = fileSize
        self.chunkCount = chunkCount
    }
}

public struct SharedPasteboardChunkManifest: Codable, Sendable, Equatable {
    public let transferId: String
    public let createdAtEpochSec: Int64
    public let chunkSizeBytes: Int
    public let files: [SharedPasteboardChunkFileEntry]

    public var totalChunkCount: Int {
        files.reduce(0) { $0 + $1.chunkCount }
    }

    public init(
        transferId: String = UUID().uuidString,
        createdAtEpochSec: Int64 = Int64(Date().timeIntervalSince1970),
        chunkSizeBytes: Int = PiksCoreInfo.sharedPasteboardChunkSizeBytes,
        files: [SharedPasteboardChunkFileEntry]
    ) {
        self.transferId = transferId
        self.createdAtEpochSec = createdAtEpochSec
        self.chunkSizeBytes = chunkSizeBytes
        self.files = files
    }
}

public struct SharedPasteboardChunkMeta: Codable, Sendable, Equatable {
    public let transferId: String
    public let fileIndex: Int
    public let chunkIndex: Int

    public init(transferId: String, fileIndex: Int, chunkIndex: Int) {
        self.transferId = transferId
        self.fileIndex = fileIndex
        self.chunkIndex = chunkIndex
    }
}

/// Streams shared media files into bounded chunks so multi-video handoffs stay well below
/// iOS Share Extension's ~120 MB Jetsam limit and UIPasteboard's per-item XPC payload limit.
public enum SharedPasteboardChunker {
    public struct SourceFile: Sendable {
        public let fileURL: URL
        public let filename: String
        public let mediaType: String
        public let fileSize: Int64

        public init(fileURL: URL, filename: String, mediaType: String, fileSize: Int64) {
            self.fileURL = fileURL
            self.filename = filename
            self.mediaType = mediaType
            self.fileSize = fileSize
        }
    }

    public static func buildManifest(
        sources: [SourceFile],
        transferId: String = UUID().uuidString,
        chunkSizeBytes: Int = PiksCoreInfo.sharedPasteboardChunkSizeBytes
    ) -> SharedPasteboardChunkManifest {
        let safeChunkSize = max(64 * 1024, chunkSizeBytes)
        let entries: [SharedPasteboardChunkFileEntry] = sources.enumerated().compactMap { idx, src in
            guard src.fileSize > 0 else { return nil }
            let count = Int((src.fileSize + Int64(safeChunkSize) - 1) / Int64(safeChunkSize))
            return SharedPasteboardChunkFileEntry(
                fileIndex: idx,
                filename: src.filename,
                mediaType: src.mediaType,
                fileSize: src.fileSize,
                chunkCount: max(1, count)
            )
        }
        return SharedPasteboardChunkManifest(
            transferId: transferId,
            chunkSizeBytes: safeChunkSize,
            files: entries
        )
    }

    /// Streams each file in `sources` from disk in `manifest.chunkSizeBytes` pieces inside `autoreleasepool`.
    public static func streamChunks(
        sources: [SourceFile],
        manifest: SharedPasteboardChunkManifest,
        emitChunk: (SharedPasteboardChunkMeta, Data, Int, Int) throws -> Void
    ) throws {
        let totalChunks = max(1, manifest.totalChunkCount)
        var emittedSoFar = 0

        for entry in manifest.files {
            guard entry.fileIndex >= 0 && entry.fileIndex < sources.count else { continue }
            let src = sources[entry.fileIndex]
            let handle = try FileHandle(forReadingFrom: src.fileURL)
            defer { try? handle.close() }

            var chunkIdx = 0
            while true {
                var finished = false
                try autoreleasepool {
                    let data = try handle.read(upToCount: manifest.chunkSizeBytes) ?? Data()
                    if data.isEmpty {
                        finished = true
                        return
                    }
                    emittedSoFar += 1
                    let meta = SharedPasteboardChunkMeta(
                        transferId: manifest.transferId,
                        fileIndex: entry.fileIndex,
                        chunkIndex: chunkIdx
                    )
                    try emitChunk(meta, data, emittedSoFar, totalChunks)
                    chunkIdx += 1
                }
                if finished { break }
            }
        }
    }

    /// Reassembles streamed chunks directly onto disk in `inboxDir` (atomic `.part` -> final rename)
    /// without buffering entire videos in memory.
    public static func reassembleToDirectory(
        manifest: SharedPasteboardChunkManifest,
        inboxDir: URL,
        chunkProvider: (_ fileIndex: Int, _ chunkIndex: Int) -> Data?
    ) -> [URL] {
        try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        var writtenURLs: [URL] = []

        for entry in manifest.files where entry.chunkCount > 0 {
            let fallbackExt = (entry.mediaType == "video") ? "mp4" : "jpg"
            let cleanName = entry.filename.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = cleanName.isEmpty
                ? "shared_\(Int(Date().timeIntervalSince1970))_\(entry.fileIndex).\(fallbackExt)"
                : cleanName
            var dest = inboxDir.appendingPathComponent(baseName)
            if FileManager.default.fileExists(atPath: dest.path) {
                let ext = dest.pathExtension.isEmpty ? fallbackExt : dest.pathExtension
                let stem = (baseName as NSString).deletingPathExtension
                dest = inboxDir.appendingPathComponent("\(stem)_\(UUID().uuidString.prefix(6)).\(ext)")
            }

            let partURL = inboxDir.appendingPathComponent(".\(UUID().uuidString).part")
            FileManager.default.createFile(atPath: partURL.path, contents: nil)

            var allChunksWritten = true
            do {
                let outHandle = try FileHandle(forWritingTo: partURL)
                var totalWritten: Int64 = 0
                for chunkIdx in 0..<entry.chunkCount {
                    var ok = false
                    try autoreleasepool {
                        guard let chunk = chunkProvider(entry.fileIndex, chunkIdx), !chunk.isEmpty else {
                            return
                        }
                        try outHandle.write(contentsOf: chunk)
                        totalWritten += Int64(chunk.count)
                        ok = true
                    }
                    if !ok {
                        allChunksWritten = false
                        break
                    }
                }
                try outHandle.close()

                if allChunksWritten && totalWritten > 0 {
                    try FileManager.default.moveItem(at: partURL, to: dest)
                    writtenURLs.append(dest)
                } else {
                    try? FileManager.default.removeItem(at: partURL)
                }
            } catch {
                try? FileManager.default.removeItem(at: partURL)
            }
        }
        return writtenURLs
    }
}

public enum PiksCoreInfo {
    public static let appGroupIdentifier = "group.com.piks.ios"
    public static let urlScheme = "piks"
    public static let fallbackCloudURL = "https://piks.doomtrain.org"

    /// Configurable Piks Cloud endpoint (overridable via `PiksCloudURL` Info.plist / `PIKS_CLOUD_URL` build setting).
    /// Never displayed anywhere in the app UI.
    public static var defaultCloudURL: String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "PiksCloudURL") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw.contains("$(") {
            return fallbackCloudURL
        }
        return SettingsStore.normalizeServerUrl(raw)
    }

    public static func isCloudServerURL(_ raw: String) -> Bool {
        let clean = SettingsStore.normalizeServerUrl(raw)
        return clean.isEmpty || clean.caseInsensitiveCompare(defaultCloudURL) == .orderedSame
    }

    public static func displayServerLabel(for raw: String) -> String {
        let clean = SettingsStore.normalizeServerUrl(raw)
        return isCloudServerURL(clean) ? "Piks Cloud" : clean
    }
    public static let sharedPasteboardBundleType = "com.piks.shared.bundle"
    public static let sharedPasteboardChunkManifestType = "com.piks.shared.chunk-manifest"
    public static let sharedPasteboardChunkMetaType = "com.piks.shared.chunk-meta"
    public static let sharedPasteboardChunkDataType = "com.piks.shared.chunk-data"
    public static let sharedPasteboardPrefsType = "com.piks.shared.prefs"
    public static let sharedPasteboardMetaType = "com.piks.shared.meta"
    public static let sharedPasteboardBlobType = "com.piks.shared.blob"
    public static let sharedPasteboardSingleBundleMaxBytes: Int64 = 10 * 1024 * 1024
    public static let sharedPasteboardChunkSizeBytes: Int = 4 * 1024 * 1024

    /// Discovers the active App Group identifier signed into this binary (checking
    /// `embedded.mobileprovision`, `Info.plist`, default `group.com.piks.ios`, and
    /// derived `group.<baseBundleId>` for re-signed builds). Returns `nil` when the
    /// signing profile has no App Group entitlement.
    public static func resolveAppGroupIdentifier() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []

        // 1. Exact App Groups from embedded.mobileprovision (handles AltStore/SideStore/Xcode custom IDs)
        for groupId in provisionedAppGroupIdentifiers() {
            if !candidates.contains(groupId) {
                candidates.append(groupId)
            }
        }

        // 2. Explicit Info.plist override, canonical ID, and bundle-derived ID
        if let plistGroup = Bundle.main.object(forInfoDictionaryKey: "PiksAppGroupIdentifier") as? String,
           !plistGroup.isEmpty, !candidates.contains(plistGroup) {
            candidates.append(plistGroup)
        }
        if !candidates.contains(appGroupIdentifier) {
            candidates.append(appGroupIdentifier)
        }
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            let baseId = bundleId
                .replacingOccurrences(of: ".ShareExtension", with: "")
                .replacingOccurrences(of: ".PiksShareExtension", with: "")
            let derived = "group.\(baseId)"
            if !candidates.contains(derived) {
                candidates.append(derived)
            }
        }

        for groupId in candidates {
            if fm.containerURL(forSecurityApplicationGroupIdentifier: groupId) != nil {
                return groupId
            }
        }
        return nil
    }

    /// Resolves the shared App Group container URL when an App Group entitlement is active.
    public static func resolveSharedContainerURL() -> URL? {
        guard let groupId = resolveAppGroupIdentifier() else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId)
    }

    private static func provisionedAppGroupIdentifiers() -> [String] {
        var provisionURLs: [URL] = []
        let mainProv = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        provisionURLs.append(mainProv)
        // Inside an .appex inside PlugIns/, also inspect parent .app's mobileprovision
        let parentApp = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        provisionURLs.append(parentApp.appendingPathComponent("embedded.mobileprovision"))

        var result: [String] = []
        for url in provisionURLs {
            guard let raw = try? Data(contentsOf: url),
                  let text = String(data: raw, encoding: .isoLatin1),
                  let start = text.range(of: "<plist"),
                  let end = text.range(of: "</plist>", range: start.lowerBound..<text.endIndex) else {
                continue
            }
            let plistString = String(text[start.lowerBound..<end.upperBound])
            guard let plistData = plistString.data(using: .utf8),
                  let obj = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  let entitlements = obj["Entitlements"] as? [String: Any],
                  let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
                continue
            }
            for g in groups where !g.isEmpty && !result.contains(g) {
                result.append(g)
            }
        }
        return result
    }

    /// Verifies Argon2id linking and returns raw 32-byte derived key.
    public static func argon2idSmoke(passphrase: String, salt: Data) throws -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        let pwdBytes = Array(passphrase.utf8)
        let saltBytes = Array(salt)
        let rc = pwdBytes.withUnsafeBufferPointer { pwdPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                argon2id_hash_raw(
                    2,
                    4096,
                    1,
                    pwdPtr.baseAddress,
                    pwdBytes.count,
                    saltPtr.baseAddress,
                    saltBytes.count,
                    &out,
                    out.count
                )
            }
        }
        guard rc == ARGON2_OK.rawValue else {
            throw NSError(domain: "PiksCore.Argon2", code: Int(rc))
        }
        return Data(out)
    }
}
