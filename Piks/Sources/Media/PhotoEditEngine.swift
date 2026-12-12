import Foundation
import UIKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import PiksCore

/// CoreImage-backed photo editing engine matching Android's PhotoEditEngine 1:1.
public enum PhotoEditEngine {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public static func render(image: UIImage, params: PhotoEditParams, applyCrop: Bool = true) -> UIImage? {
        guard let normalizedCg = normalizeOrientation(image) else { return nil }
        var ciImg = CIImage(cgImage: normalizedCg)

        // 1. Rotation (clockwise degrees)
        let rot = ((params.rotationDegrees % 360) + 360) % 360
        switch rot {
        case 90: ciImg = ciImg.oriented(.right)
        case 180: ciImg = ciImg.oriented(.down)
        case 270: ciImg = ciImg.oriented(.left)
        default: break
        }

        // Normalize origin to (0, 0)
        ciImg = ciImg.transformed(by: CGAffineTransform(translationX: -ciImg.extent.origin.x, y: -ciImg.extent.origin.y))

        // 2. Horizontal flip
        if params.flipHorizontal {
            let w = ciImg.extent.width
            ciImg = ciImg.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0))
        }

        // 3. Crop (in UIKit top-left normalized coords -> CoreImage bottom-left coords)
        if applyCrop && !params.crop.isFullFrame {
            let ext = ciImg.extent
            let cropX = ext.origin.x + CGFloat(params.crop.left) * ext.width
            let cropW = CGFloat(params.crop.width) * ext.width
            let cropH = CGFloat(params.crop.height) * ext.height
            let cropY = ext.origin.y + (1.0 - CGFloat(params.crop.bottom)) * ext.height
            let cropRect = CGRect(x: cropX, y: cropY, width: max(1, cropW), height: max(1, cropH)).intersection(ext)
            if !cropRect.isEmpty {
                ciImg = ciImg.cropped(to: cropRect)
                ciImg = ciImg.transformed(by: CGAffineTransform(translationX: -ciImg.extent.origin.x, y: -ciImg.extent.origin.y))
            }
        }

        // 4. 4x5 Color Matrix (matching Android PhotoEditEngine.buildColorMatrixValues)
        let m = params.buildColorMatrixValues()
        if let filter = CIFilter(name: "CIColorMatrix") {
            filter.setValue(ciImg, forKey: kCIInputImageKey)
            filter.setValue(CIVector(x: CGFloat(m[0]), y: CGFloat(m[1]), z: CGFloat(m[2]), w: CGFloat(m[3])), forKey: "inputRVector")
            filter.setValue(CIVector(x: CGFloat(m[5]), y: CGFloat(m[6]), z: CGFloat(m[7]), w: CGFloat(m[8])), forKey: "inputGVector")
            filter.setValue(CIVector(x: CGFloat(m[10]), y: CGFloat(m[11]), z: CGFloat(m[12]), w: CGFloat(m[13])), forKey: "inputBVector")
            filter.setValue(CIVector(x: CGFloat(m[15]), y: CGFloat(m[16]), z: CGFloat(m[17]), w: CGFloat(m[18])), forKey: "inputAVector")
            filter.setValue(
                CIVector(
                    x: CGFloat(m[4] / 255.0),
                    y: CGFloat(m[9] / 255.0),
                    z: CGFloat(m[14] / 255.0),
                    w: CGFloat(m[19] / 255.0)
                ),
                forKey: "inputBiasVector"
            )
            if let out = filter.outputImage {
                ciImg = out
            }
        }

        guard let cgOut = ciContext.createCGImage(ciImg, from: ciImg.extent) else { return nil }
        return UIImage(cgImage: cgOut, scale: 1.0, orientation: .up)
    }

    /// Exports the edited JPEG while preserving original EXIF (DateTimeOriginal, GPS, Make/Model/Lens/ISO/Exposure)
    /// when `originalBytesForExif` is provided, matching Android's PhotoEditEngine 1:1.
    public static func exportJpeg(
        image: UIImage,
        params: PhotoEditParams,
        originalBytesForExif: Data? = nil,
        quality: CGFloat = 0.92
    ) -> Data? {
        guard let rendered = render(image: image, params: params, applyCrop: true) else { return nil }
        guard let cgImage = rendered.cgImage else {
            return rendered.jpegData(compressionQuality: quality)
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return rendered.jpegData(compressionQuality: quality)
        }

        var props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyOrientation: 1, // Rotation & flip are already baked into output pixels
        ]

        if let origBytes = originalBytesForExif,
           let src = CGImageSourceCreateWithData(origBytes as CFData, nil),
           let srcProps = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            if let srcExif = srcProps[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                var keptExif: [CFString: Any] = [:]
                let exifKeys: [CFString] = [
                    kCGImagePropertyExifDateTimeOriginal,
                    kCGImagePropertyExifDateTimeDigitized,
                    kCGImagePropertyExifOffsetTimeOriginal,
                    kCGImagePropertyExifSubsecTimeOriginal,
                    kCGImagePropertyExifLensMake,
                    kCGImagePropertyExifLensModel,
                    kCGImagePropertyExifISOSpeedRatings,
                    kCGImagePropertyExifExposureTime,
                    kCGImagePropertyExifFNumber,
                    kCGImagePropertyExifFocalLength,
                    kCGImagePropertyExifFocalLenIn35mmFilm,
                    kCGImagePropertyExifWhiteBalance,
                    kCGImagePropertyExifFlash,
                ]
                for key in exifKeys {
                    if let val = srcExif[key] { keptExif[key] = val }
                }
                if !keptExif.isEmpty {
                    props[kCGImagePropertyExifDictionary] = keptExif
                }
            }
            if let srcTiff = srcProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                var keptTiff: [CFString: Any] = [
                    kCGImagePropertyTIFFOrientation: 1,
                ]
                let tiffKeys: [CFString] = [
                    kCGImagePropertyTIFFMake,
                    kCGImagePropertyTIFFModel,
                    kCGImagePropertyTIFFDateTime,
                    kCGImagePropertyTIFFSoftware,
                ]
                for key in tiffKeys {
                    if let val = srcTiff[key] { keptTiff[key] = val }
                }
                props[kCGImagePropertyTIFFDictionary] = keptTiff
            }
            if let srcGps = srcProps[kCGImagePropertyGPSDictionary] as? [CFString: Any], !srcGps.isEmpty {
                props[kCGImagePropertyGPSDictionary] = srcGps
            }
        }

        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return rendered.jpegData(compressionQuality: quality)
        }
        return mutableData as Data
    }

    /// Downsamples a full-resolution photo for fast interactive editor previews.
    public static func downsampleForPreview(_ image: UIImage, maxDimension: CGFloat = 1200) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let targetSize = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private static func normalizeOrientation(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return normalized.cgImage
    }
}
