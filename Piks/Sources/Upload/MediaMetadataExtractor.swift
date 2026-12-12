import Foundation
import ImageIO
import AVFoundation
import UIKit
import PiksCore

public struct ExtractedMediaMetadata: Sendable {
    public let width: Int?
    public let height: Int?
    public let durationSec: Double?
    public let takenAtIso: String
    public let exif: MediaExifInfo?
    public let thumbnailJpeg: Data?
}

public enum MediaMetadataExtractor {
    public static func extract(
        fileURL: URL,
        mediaType: String,
        generateThumbnail: Bool,
        fallbackTimestampMs: Int64
    ) async -> ExtractedMediaMetadata {
        let fallbackDate = Date(timeIntervalSince1970: Double(fallbackTimestampMs) / 1000.0)
        let isoFmt = ISO8601DateFormatter()
        isoFmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if mediaType == "video" {
            return await extractVideo(
                fileURL: fileURL,
                generateThumbnail: generateThumbnail,
                fallbackIso: isoFmt.string(from: fallbackDate)
            )
        } else {
            return extractPhoto(
                fileURL: fileURL,
                generateThumbnail: generateThumbnail,
                fallbackIso: isoFmt.string(from: fallbackDate)
            )
        }
    }

    private static func extractPhoto(
        fileURL: URL,
        generateThumbnail: Bool,
        fallbackIso: String
    ) -> ExtractedMediaMetadata {
        var width: Int?
        var height: Int?
        var takenAt = fallbackIso
        var exifInfo: MediaExifInfo?
        var thumbData: Data?

        if let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil) {
            if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                let rawW = props[kCGImagePropertyPixelWidth] as? Int
                let rawH = props[kCGImagePropertyPixelHeight] as? Int
                let orient = props[kCGImagePropertyOrientation] as? Int
                if let orient, [5, 6, 7, 8].contains(orient) {
                    width = rawH
                    height = rawW
                } else {
                    width = rawW
                    height = rawH
                }

                let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
                let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
                let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any]

                if let dtRaw = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
                    ?? tiff?[kCGImagePropertyTIFFDateTime] as? String,
                   let parsed = parseExifDate(dtRaw) {
                    let f = ISO8601DateFormatter()
                    f.formatOptions = [.withInternetDateTime]
                    takenAt = f.string(from: parsed)
                }

                let make = tiff?[kCGImagePropertyTIFFMake] as? String
                let model = tiff?[kCGImagePropertyTIFFModel] as? String
                let lens = exif?[kCGImagePropertyExifLensModel] as? String
                let focal = (exif?[kCGImagePropertyExifFocalLength] as? Double).map { String(format: "%.1fmm", $0) }
                let fnum = (exif?[kCGImagePropertyExifFNumber] as? Double).map { String(format: "f/%.1f", $0) }
                let isoArr = exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int]
                let iso = isoArr?.first
                let exp = (exif?[kCGImagePropertyExifExposureTime] as? Double).map { val -> String in
                    if val > 0 && val < 1 { return "1/\(Int((1.0 / val).rounded()))s" }
                    return String(format: "%.2fs", val)
                }

                var lat: Double?
                var lng: Double?
                if let rawLat = gps?[kCGImagePropertyGPSLatitude] as? Double,
                   let rawLng = gps?[kCGImagePropertyGPSLongitude] as? Double {
                    let latRef = (gps?[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
                    let lngRef = (gps?[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
                    let signedLat = latRef.uppercased() == "S" ? -abs(rawLat) : abs(rawLat)
                    let signedLng = lngRef.uppercased() == "W" ? -abs(rawLng) : abs(rawLng)
                    if PlaceClusterer.isValidCoordinate(lat: signedLat, lng: signedLng) {
                        lat = signedLat
                        lng = signedLng
                    }
                }

                if make != nil || model != nil || lens != nil || focal != nil || fnum != nil || iso != nil || exp != nil || lat != nil {
                    exifInfo = MediaExifInfo(
                        cameraMake: make,
                        cameraModel: model,
                        lensModel: lens,
                        focalLength: focal,
                        aperture: fnum,
                        iso: iso,
                        exposureTime: exp,
                        latitude: lat,
                        longitude: lng,
                        orientation: orient
                    )
                }
            }

            if generateThumbnail {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 512,
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                    thumbData = UIImage(cgImage: cg).jpegData(compressionQuality: 0.78)
                }
            }
        }

        return ExtractedMediaMetadata(
            width: width,
            height: height,
            durationSec: nil,
            takenAtIso: takenAt,
            exif: exifInfo,
            thumbnailJpeg: thumbData
        )
    }

    private static func extractVideo(
        fileURL: URL,
        generateThumbnail: Bool,
        fallbackIso: String
    ) async -> ExtractedMediaMetadata {
        let asset = AVURLAsset(url: fileURL)
        var width: Int?
        var height: Int?
        var durationSec: Double?
        var takenAt = fallbackIso
        var exifInfo: MediaExifInfo?
        var thumbData: Data?

        if let dur = try? await asset.load(.duration) {
            let secs = CMTimeGetSeconds(dur)
            if secs.isFinite && secs > 0 { durationSec = secs }
        }
        if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
            if let natural = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let transformed = natural.applying(transform)
                width = Int(abs(transformed.width).rounded())
                height = Int(abs(transformed.height).rounded())
            }
        }
        if let creation = try? await asset.load(.creationDate),
           let date = try? await creation.load(.dateValue) {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            takenAt = f.string(from: date)
        }
        if let commonMeta = try? await asset.load(.commonMetadata) {
            for item in commonMeta where item.commonKey == .commonKeyLocation {
                if let locStr = try? await item.load(.stringValue),
                   let (lat, lng) = parseIso6709(locStr) {
                    exifInfo = MediaExifInfo(latitude: lat, longitude: lng)
                }
            }
        }
        if generateThumbnail {
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 512, height: 512)
            if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) {
                thumbData = UIImage(cgImage: cg).jpegData(compressionQuality: 0.78)
            }
        }

        return ExtractedMediaMetadata(
            width: width,
            height: height,
            durationSec: durationSec,
            takenAtIso: takenAt,
            exif: exifInfo,
            thumbnailJpeg: thumbData
        )
    }

    private static func parseExifDate(_ raw: String) -> Date? {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return fmt.date(from: raw)
    }

    private static func parseIso6709(_ raw: String) -> (Double, Double)? {
        // Format: +37.7749-122.4194+010.000/
        let pattern = #"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let r1 = Range(match.range(at: 1), in: raw),
              let r2 = Range(match.range(at: 2), in: raw),
              let lat = Double(raw[r1]),
              let lng = Double(raw[r2]),
              PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else {
            return nil
        }
        return (lat, lng)
    }
}
