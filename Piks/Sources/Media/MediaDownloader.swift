import Foundation
import Photos
import UIKit
import PiksCore

public struct PreparedShareFile: Sendable {
    public let url: URL
    public let filename: String
    public let mimeType: String
}

/// Downloads and decrypts single or multiple media items to the iOS Photo Library
/// or prepares temporary decrypted files for native UIActivityViewController sharing.
public final class MediaDownloader: @unchecked Sendable {
    private let api: PiksApiClient
    private let vault: VaultManager

    public init(api: PiksApiClient, vault: VaultManager) {
        self.api = api
        self.vault = vault
    }

    public func prepareLocalFile(
        for item: MediaItem,
        onProgress: @escaping @Sendable (_ stage: String, _ percent: Int?) -> Void = { _, _ in }
    ) async throws -> PreparedShareFile {
        let decMeta = item.isEncrypted ? await vault.getDecryptedMetadata(for: item) : nil
        let rawName = decMeta?.filename ?? item.filename ?? "piks_\(item.id).\(item.isVideo ? "mp4" : "jpg")"
        let mime = decMeta?.mimeType ?? item.mimeType ?? (item.isVideo ? "video/mp4" : "image/jpeg")
        let safeName = sanitizeFilename(rawName, isVideo: item.isVideo)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_exports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        pruneOldExports(in: dir)
        let destURL = dir.appendingPathComponent("\(UUID().uuidString)_\(safeName)")

        onProgress("Downloading", 0)
        let blobUrl = api.mediaBlobUrl(mediaId: item.id, download: true)

        if item.isEncrypted {
            guard var fek = vault.unwrapItemFileKey(item) else {
                throw NSError(domain: "MediaDownloader", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unlock Vault to download encrypted media"])
            }
            defer { fek.zeroOut() }

            let encTmp = dir.appendingPathComponent("enc_\(UUID().uuidString).piks1")
            defer { try? FileManager.default.removeItem(at: encTmp) }

            try await api.downloadFileWithProgressDirect(
                mediaId: item.id,
                fallbackUrl: blobUrl,
                destinationURL: encTmp,
                expectedTotalBytes: item.encryptedSizeBytes ?? item.sizeBytes
            ) { read, total in
                if total > 0 {
                    let pct = Int(min(85, (read * 85) / total))
                    onProgress("Downloading", pct)
                }
            }

            onProgress("Decrypting", 85)
            let keyCopy = Data(fek)
            do {
                try await Task.detached(priority: .userInitiated) {
                    var localKey = keyCopy
                    defer { localKey.zeroOut() }
                    _ = try PiksCryptoEngine.decryptStreamPiks1(inputURL: encTmp, outputURL: destURL, fileKey: localKey) { written, total in
                        if total > 0 {
                            let pct = 85 + Int((written * 15) / total)
                            onProgress("Decrypting", min(100, pct))
                        }
                    }
                }.value
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                throw error
            }
        } else {
            do {
                try await api.downloadFileWithProgressDirect(
                    mediaId: item.id,
                    fallbackUrl: blobUrl,
                    destinationURL: destURL,
                    expectedTotalBytes: item.sizeBytes
                ) { read, total in
                    if total > 0 {
                        let pct = Int(min(100, (read * 100) / total))
                        onProgress("Downloading", pct)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                throw error
            }
        }

        return PreparedShareFile(url: destURL, filename: safeName, mimeType: mime)
    }

    public func saveToPhotoLibrary(
        item: MediaItem,
        onProgress: @escaping @Sendable (_ stage: String, _ percent: Int?) -> Void = { _, _ in }
    ) async throws {
        let prepared = try await prepareLocalFile(for: item, onProgress: onProgress)
        defer { try? FileManager.default.removeItem(at: prepared.url) }
        try await saveFileToPhotos(fileURL: prepared.url, isVideo: item.isVideo)
    }

    public func saveFileToPhotos(fileURL: URL, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "MediaDownloader", code: 2, userInfo: [NSLocalizedDescriptionKey: "Photo Library write permission denied"])
        }
        try await PHPhotoLibrary.shared().performChanges {
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }
        }
    }

    private func sanitizeFilename(_ name: String, isVideo: Bool) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        if cleaned.contains(".") { return cleaned }
        return "\(cleaned).\(isVideo ? "mp4" : "jpg")"
    }

    private func pruneOldExports(in dir: URL) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let sorted = urls.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da > db
        }
        let cutoff = Date().addingTimeInterval(-30 * 60)
        for (idx, fileURL) in sorted.enumerated() {
            let mod = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            // Only prune exports older than 30 minutes (or beyond 50 files) so multi-photo share batches never delete themselves!
            if idx >= 50 || mod < cutoff {
                try? fm.removeItem(at: fileURL)
            }
        }
    }
}
