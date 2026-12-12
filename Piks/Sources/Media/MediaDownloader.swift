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
        let destURL = dir.appendingPathComponent("\(UUID().uuidString)_\(safeName)")

        onProgress("Downloading", 0)
        let blobUrl = api.mediaBlobUrl(mediaId: item.id, download: true)

        if item.isEncrypted {
            guard var fek = vault.unwrapItemFileKey(item) else {
                throw NSError(domain: "MediaDownloader", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unlock Vault to download encrypted media"])
            }
            defer { fek.zeroOut() }

            let rawBytes = try await api.fetchBytesWithProgressDirect(
                mediaId: item.id,
                fallbackUrl: blobUrl,
                expectedTotalBytes: item.encryptedSizeBytes ?? item.sizeBytes
            ) { read, total in
                if total > 0 {
                    let pct = Int(min(85, (read * 85) / total))
                    onProgress("Downloading", pct)
                }
            }
            onProgress("Decrypting", nil)
            let encTmp = dir.appendingPathComponent("enc_\(UUID().uuidString).piks1")
            try rawBytes.write(to: encTmp)
            defer { try? FileManager.default.removeItem(at: encTmp) }

            _ = try PiksCryptoEngine.decryptStreamPiks1(inputURL: encTmp, outputURL: destURL, fileKey: fek) { written, total in
                if total > 0 {
                    let pct = 85 + Int((written * 15) / total)
                    onProgress("Decrypting", min(100, pct))
                }
            }
        } else {
            let rawBytes = try await api.fetchBytesWithProgressDirect(
                mediaId: item.id,
                fallbackUrl: blobUrl,
                expectedTotalBytes: item.sizeBytes
            ) { read, total in
                if total > 0 {
                    let pct = Int(min(100, (read * 100) / total))
                    onProgress("Downloading", pct)
                }
            }
            try rawBytes.write(to: destURL)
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
}
