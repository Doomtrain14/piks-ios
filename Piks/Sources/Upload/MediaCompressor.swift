import Foundation
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import UIKit
import PiksCore

public struct CompressedMediaResult: Sendable {
    public let fileURL: URL
    public let mimeType: String
    public let displayName: String
    public let width: Int?
    public let height: Int?
    public let savedBytes: Int64
}

/// On-device Storage Saver media compressor matching Android's MediaCompressor 1:1.
public final class MediaCompressor: @unchecked Sendable {
    public init() {}

    public func compress(
        fileURL: URL,
        mediaType: String,
        displayName: String,
        mimeType: String,
        originalSize: Int64,
        onProgress: @escaping @Sendable (Int) -> Void = { _ in }
    ) async -> CompressedMediaResult? {
        if mediaType == "video" {
            return await compressVideo(
                fileURL: fileURL,
                displayName: displayName,
                originalSize: originalSize,
                onProgress: onProgress
            )
        } else {
            return compressPhoto(
                fileURL: fileURL,
                displayName: displayName,
                mimeType: mimeType,
                originalSize: originalSize,
                onProgress: onProgress
            )
        }
    }

    private func compressPhoto(
        fileURL: URL,
        displayName: String,
        mimeType: String,
        originalSize: Int64,
        onProgress: (Int) -> Void
    ) -> CompressedMediaResult? {
        // Never re-encode animated GIFs
        if mimeType.lowercased() == "image/gif" { return nil }
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return nil
        }
        let rawW = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let orient = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        let isRotated = [5, 6, 7, 8].contains(orient)
        let effW = isRotated ? rawH : rawW
        let effH = isRotated ? rawW : rawH
        let (targetW, targetH) = StorageSaverPolicy.computeTargetPhotoDimensions(width: effW, height: effH)
        let maxEdge = max(targetW, targetH)

        onProgress(30)
        let decodeOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxEdge),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, decodeOpts as CFDictionary) else {
            return nil
        }

        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_compress", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let outURL = outDir.appendingPathComponent("photo_\(UUID().uuidString).jpg")

        guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        // Preserve EXIF/GPS metadata while resetting both top-level and nested TIFF orientation to 1 (baked in by transform)
        var outProps = props
        outProps[kCGImagePropertyOrientation] = 1
        if var tiffDict = outProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiffDict[kCGImagePropertyTIFFOrientation] = 1
            outProps[kCGImagePropertyTIFFDictionary] = tiffDict
        }
        outProps[kCGImageDestinationLossyCompressionQuality] = StorageSaverPolicy.photoJpegQuality
        CGImageDestinationAddImage(dest, cgImage, outProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: outURL)
            return nil
        }
        onProgress(100)

        let newSize = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
        let saved = originalSize - newSize
        guard newSize > 0, Double(saved) / Double(max(1, originalSize)) >= StorageSaverPolicy.minSavedRatio else {
            try? FileManager.default.removeItem(at: outURL)
            return nil
        }

        let baseName = (displayName as NSString).deletingPathExtension
        let nextName = "\(baseName).jpg"
        return CompressedMediaResult(
            fileURL: outURL,
            mimeType: "image/jpeg",
            displayName: nextName,
            width: cgImage.width,
            height: cgImage.height,
            savedBytes: saved
        )
    }

    private func compressVideo(
        fileURL: URL,
        displayName: String,
        originalSize: Int64,
        onProgress: @escaping @Sendable (Int) -> Void
    ) async -> CompressedMediaResult? {
        let asset = AVURLAsset(url: fileURL)
        let durSec: Double? = (try? await asset.load(.duration)).map(CMTimeGetSeconds)
        var width: Int?
        var height: Int?
        if let track = (try? await asset.loadTracks(withMediaType: .video))?.first,
           let nat = try? await track.load(.naturalSize),
           let tr = try? await track.load(.preferredTransform) {
            let t = nat.applying(tr)
            width = Int(abs(t.width).rounded())
            height = Int(abs(t.height).rounded())
        }

        guard StorageSaverPolicy.shouldTranscodeVideo(
            width: width,
            height: height,
            durationSec: durSec,
            fileSizeBytes: originalSize
        ) else {
            return nil
        }

        let preset: String
        let shortSide = min(width ?? 1080, height ?? 1080)
        if shortSide >= 1000 {
            preset = AVAssetExportPreset1920x1080
        } else if shortSide >= 700 {
            preset = AVAssetExportPreset1280x720
        } else {
            preset = AVAssetExportPresetMediumQuality
        }

        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { return nil }
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_compress", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let outURL = outDir.appendingPathComponent("video_\(UUID().uuidString).mp4")
        export.outputURL = outURL
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true

        // Progress + 30s stall watchdog matching Android StorageSaverPolicy.VIDEO_STALL_TIMEOUT_MS
        let progressTask = Task {
            var lastProgress: Float = -1
            var lastChange = Date()
            while !Task.isCancelled && (export.status == .exporting || export.status == .waiting) {
                let p = export.progress
                if p != lastProgress {
                    lastProgress = p
                    lastChange = Date()
                    onProgress(Int((p * 100).rounded()))
                } else if Date().timeIntervalSince(lastChange) > StorageSaverPolicy.videoStallTimeoutSec {
                    export.cancelExport()
                    break
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }

        await export.export()
        progressTask.cancel()

        guard export.status == .completed else {
            try? FileManager.default.removeItem(at: outURL)
            return nil
        }

        let newSize = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0
        let saved = originalSize - newSize
        guard newSize > 0, Double(saved) / Double(max(1, originalSize)) >= StorageSaverPolicy.minSavedRatio else {
            try? FileManager.default.removeItem(at: outURL)
            return nil
        }

        let (tw, th) = StorageSaverPolicy.computeTargetVideoDimensions(rawWidth: width ?? 1920, rawHeight: height ?? 1080)
        let baseName = (displayName as NSString).deletingPathExtension
        return CompressedMediaResult(
            fileURL: outURL,
            mimeType: "video/mp4",
            displayName: "\(baseName).mp4",
            width: tw,
            height: th,
            savedBytes: saved
        )
    }
}
