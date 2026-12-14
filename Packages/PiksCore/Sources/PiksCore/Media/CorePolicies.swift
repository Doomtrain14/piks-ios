import Foundation

// MARK: - Storage Saver Policy

public enum StorageSaverPolicy {
    public static let maxPhotoPixels: Int64 = 16_000_000
    public static let maxPhotoLongEdge: Int = 4096
    public static let photoJpegQuality: Double = 0.82
    public static let minSavedRatio: Double = 0.05

    public static let videoMaxShortSide: Int = 1080
    public static let videoSkipBitrateBps: Int64 = 6_500_000
    public static let videoSkipSizeBytes: Int64 = 12 * 1024 * 1024
    public static let videoTargetBitrate1080pBps: Int = 5_500_000
    public static let videoTargetBitrate720pBps: Int = 3_500_000
    public static let videoTargetBitrateSdBps: Int = 2_000_000
    public static let videoStallTimeoutSec: TimeInterval = 30.0

    public static func computeTargetPhotoDimensions(
        width: Int,
        height: Int,
        maxPixels: Int64 = maxPhotoPixels,
        maxLongEdge: Int = maxPhotoLongEdge
    ) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (width, height) }
        var scale = 1.0
        let pixels = Int64(width) * Int64(height)
        if pixels > maxPixels {
            scale = min(scale, sqrt(Double(maxPixels) / Double(pixels)))
        }
        let longest = max(width, height)
        if longest > maxLongEdge {
            scale = min(scale, Double(maxLongEdge) / Double(longest))
        }
        if scale >= 0.999 { return (width, height) }
        let targetW = max(1, Int((Double(width) * scale).rounded()))
        let targetH = max(1, Int((Double(height) * scale).rounded()))
        return (targetW, targetH)
    }

    public static func shouldTranscodeVideo(
        width: Int?,
        height: Int?,
        durationSec: Double?,
        fileSizeBytes: Int64
    ) -> Bool {
        let shortSide = (width != nil && height != nil) ? min(width!, height!) : 0
        if shortSide > videoMaxShortSide { return true }
        if let dur = durationSec, dur > 0.5 {
            let avgBitrateBps = Int64((Double(fileSizeBytes) * 8.0) / dur)
            if avgBitrateBps > videoSkipBitrateBps { return true }
        }
        return fileSizeBytes > videoSkipSizeBytes && shortSide == 0
    }

    public static func computeTargetVideoDimensions(rawWidth: Int, rawHeight: Int) -> (width: Int, height: Int) {
        guard rawWidth > 0, rawHeight > 0 else { return (rawWidth, rawHeight) }
        let shortSide = min(rawWidth, rawHeight)
        if shortSide <= videoMaxShortSide { return (rawWidth, rawHeight) }
        let scale = Double(videoMaxShortSide) / Double(shortSide)
        let targetW = max(2, (Int((Double(rawWidth) * scale).rounded()) / 2) * 2)
        let targetH = max(2, (Int((Double(rawHeight) * scale).rounded()) / 2) * 2)
        return (targetW, targetH)
    }

    public static func computeTargetVideoBitrateBps(width: Int?, height: Int?) -> Int {
        let effectiveShortSide: Int
        if let w = width, let h = height, w > 0, h > 0 {
            effectiveShortSide = min(min(w, h), videoMaxShortSide)
        } else {
            effectiveShortSide = videoMaxShortSide
        }
        if effectiveShortSide >= 1000 { return videoTargetBitrate1080pBps }
        if effectiveShortSide >= 700 { return videoTargetBitrate720pBps }
        return videoTargetBitrateSdBps
    }

    /// Computes Storage Saver percentage using the cross-platform convention where
    /// `uploadedPlaintextBytes` (`EncryptedMediaMetadata.originalSize`) is the post-compression
    /// uploaded plaintext size and `savedBytes` is `preCompression - postCompression`.
    public static func computeSavedPercentage(uploadedPlaintextBytes: Int64, savedBytes: Int64) -> Int {
        guard savedBytes > 0 else { return 0 }
        let totalBeforeCompression = max(0, uploadedPlaintextBytes) + savedBytes
        guard totalBeforeCompression > 0 else { return 0 }
        return min(99, max(0, Int((savedBytes * 100) / totalBeforeCompression)))
    }
}

// MARK: - Media MIME & Type Resolver

public enum MediaMimeResolver {
    public struct ResolvedMediaKind: Equatable, Sendable {
        public let mimeType: String
        public let mediaType: String // "photo" | "video"
    }

    public static func resolve(pathExtension rawExt: String, fallbackMediaType: String? = nil) -> ResolvedMediaKind {
        let ext = rawExt.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        switch ext {
        // Videos
        case "mp4", "m4v": return ResolvedMediaKind(mimeType: "video/mp4", mediaType: "video")
        case "mov": return ResolvedMediaKind(mimeType: "video/quicktime", mediaType: "video")
        case "mkv": return ResolvedMediaKind(mimeType: "video/x-matroska", mediaType: "video")
        case "webm": return ResolvedMediaKind(mimeType: "video/webm", mediaType: "video")
        case "avi": return ResolvedMediaKind(mimeType: "video/x-msvideo", mediaType: "video")
        case "3gp", "3gpp": return ResolvedMediaKind(mimeType: "video/3gpp", mediaType: "video")
        // Photos
        case "heic": return ResolvedMediaKind(mimeType: "image/heic", mediaType: "photo")
        case "heif": return ResolvedMediaKind(mimeType: "image/heif", mediaType: "photo")
        case "webp": return ResolvedMediaKind(mimeType: "image/webp", mediaType: "photo")
        case "gif": return ResolvedMediaKind(mimeType: "image/gif", mediaType: "photo")
        case "png": return ResolvedMediaKind(mimeType: "image/png", mediaType: "photo")
        case "jpg", "jpeg": return ResolvedMediaKind(mimeType: "image/jpeg", mediaType: "photo")
        case "avif": return ResolvedMediaKind(mimeType: "image/avif", mediaType: "photo")
        case "bmp": return ResolvedMediaKind(mimeType: "image/bmp", mediaType: "photo")
        case "tif", "tiff": return ResolvedMediaKind(mimeType: "image/tiff", mediaType: "photo")
        case "dng": return ResolvedMediaKind(mimeType: "image/x-adobe-dng", mediaType: "photo")
        default:
            if fallbackMediaType == "video" {
                return ResolvedMediaKind(mimeType: "video/mp4", mediaType: "video")
            }
            return ResolvedMediaKind(mimeType: "image/jpeg", mediaType: "photo")
        }
    }

    public static func resolve(url: URL, fallbackMediaType: String? = nil) -> ResolvedMediaKind {
        resolve(pathExtension: url.pathExtension, fallbackMediaType: fallbackMediaType)
    }
}

// MARK: - Local Space Cleanup Safety Policy

public enum LocalCleanupPolicy {
    /// Returns true only when a local PhotoKit asset is verified unmodified since its recorded backup.
    /// Prevents deleting locally edited photos or videos that have not been re-backed-up.
    public static func isSafeToDelete(
        recordedFileSize: Int64,
        recordedDateModifiedSec: Int64,
        backedUpAtMs: Int64,
        currentFileSize: Int64?,
        currentDateModifiedSec: Int64?
    ) -> Bool {
        if recordedDateModifiedSec > 0 {
            guard let curMod = currentDateModifiedSec, curMod > 0 else { return false }
            if curMod != recordedDateModifiedSec { return false }
        }
        if backedUpAtMs > 0, let curMod = currentDateModifiedSec, curMod > 0 {
            let backedUpSec = backedUpAtMs / 1000
            if curMod > backedUpSec + 1 { return false }
        }
        if recordedFileSize > 0, let curSize = currentFileSize, curSize > 0 {
            if curSize != recordedFileSize { return false }
        }
        return true
    }
}

// MARK: - Date Range Filter Bounds

public enum DateRangeFilterFormatter {
    public static func isoStartOfDay(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.contains("T") ? trimmed : "\(trimmed)T00:00:00.000Z"
    }

    public static func isoEndOfDay(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.contains("T") ? trimmed : "\(trimmed)T23:59:59.999Z"
    }
}

// MARK: - Place Clustering

public struct GeotaggedMedia: Equatable, Sendable {
    public let item: MediaItem
    public let latitude: Double
    public let longitude: Double

    public init(item: MediaItem, latitude: Double, longitude: Double) {
        self.item = item
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct PlaceCameraTarget: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let zoom: Double

    public init(latitude: Double, longitude: Double, zoom: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.zoom = zoom
    }
}

public struct PlaceCluster: Equatable, Identifiable, Sendable {
    public let id: String
    public let latitude: Double
    public let longitude: Double
    public let items: [GeotaggedMedia]

    public init(id: String, latitude: Double, longitude: Double, items: [GeotaggedMedia]) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.items = items
    }

    public var coverItem: MediaItem { items[0].item }
    public var count: Int { items.count }
}

public enum PlaceClusterer {
    public static let initialMinZoom: Double = 5.5
    public static let initialMaxZoom: Double = 11.0
    public static let fitAllMinZoom: Double = 2.0

    public static func isValidCoordinate(lat: Double?, lng: Double?) -> Bool {
        guard let lat, let lng, lat.isFinite, lng.isFinite else { return false }
        guard lat >= -90.0 && lat <= 90.0 && lng >= -180.0 && lng <= 180.0 else { return false }
        if lat == 0.0 && lng == 0.0 { return false }
        return true
    }

    public static func isColocated(_ cluster: PlaceCluster) -> Bool {
        guard cluster.items.count > 1 else { return true }
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLng = Double.greatestFiniteMagnitude
        var maxLng = -Double.greatestFiniteMagnitude
        for p in cluster.items {
            if p.latitude < minLat { minLat = p.latitude }
            if p.latitude > maxLat { maxLat = p.latitude }
            if p.longitude < minLng { minLng = p.longitude }
            if p.longitude > maxLng { maxLng = p.longitude }
        }
        return (maxLat - minLat) <= 0.015 && (maxLng - minLng) <= 0.015
    }

    public static func representativeCoordinate(_ cluster: PlaceCluster) -> (latitude: Double, longitude: Double) {
        guard cluster.items.count > 1 else { return (cluster.latitude, cluster.longitude) }
        var best = cluster.items[0]
        var bestCount = -1
        for candidate in cluster.items {
            var nearby = 0
            for other in cluster.items {
                if abs(other.latitude - candidate.latitude) <= 0.0015 &&
                    abs(other.longitude - candidate.longitude) <= 0.0015 {
                    nearby += 1
                }
            }
            if nearby > bestCount {
                bestCount = nearby
                best = candidate
            }
        }
        return (best.latitude, best.longitude)
    }

    private static func mercatorLatRad(_ lat: Double) -> Double {
        let clamped = min(85.0, max(-85.0, lat))
        return log(tan(.pi / 4.0 + clamped * .pi / 360.0))
    }

    private static func fitZoomForPoints(
        _ points: [GeotaggedMedia],
        viewWidthPt: Double,
        viewHeightPt: Double,
        minZoom: Double,
        maxZoom: Double
    ) -> PlaceCameraTarget {
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLng = Double.greatestFiniteMagnitude
        var maxLng = -Double.greatestFiniteMagnitude
        for p in points {
            if p.latitude < minLat { minLat = p.latitude }
            if p.latitude > maxLat { maxLat = p.latitude }
            if p.longitude < minLng { minLng = p.longitude }
            if p.longitude > maxLng { maxLng = p.longitude }
        }
        let centerLat = (minLat + maxLat) / 2.0
        let centerLng = (minLng + maxLng) / 2.0
        if points.count <= 1 || ((maxLat - minLat) < 1e-5 && (maxLng - minLng) < 1e-5) {
            return PlaceCameraTarget(latitude: centerLat, longitude: centerLng, zoom: maxZoom)
        }
        let availW = max(120.0, viewWidthPt - 112.0)
        let availH = max(120.0, viewHeightPt - 162.0)
        let latFrac = abs(mercatorLatRad(maxLat) - mercatorLatRad(minLat)) / .pi
        let lngFrac = abs(maxLng - minLng) / 360.0
        let latZoom = latFrac > 1e-7 ? log2(availH / (512.0 * latFrac)) : maxZoom
        let lngZoom = lngFrac > 1e-7 ? log2(availW / (512.0 * lngFrac)) : maxZoom
        let zoom = min(maxZoom, max(minZoom, min(latZoom, lngZoom)))
        return PlaceCameraTarget(latitude: centerLat, longitude: centerLng, zoom: zoom)
    }

    public static func computeCameraTarget(
        points: [GeotaggedMedia],
        viewWidthPt: Double = 390.0,
        viewHeightPt: Double = 640.0,
        initial: Bool = true
    ) -> PlaceCameraTarget? {
        guard !points.isEmpty else { return nil }
        let minZ = initial ? initialMinZoom : fitAllMinZoom
        let maxZ = initialMaxZoom
        let full = fitZoomForPoints(points, viewWidthPt: viewWidthPt, viewHeightPt: viewHeightPt, minZoom: fitAllMinZoom, maxZoom: maxZ)
        if !initial || full.zoom >= minZ {
            return PlaceCameraTarget(latitude: full.latitude, longitude: full.longitude, zoom: min(maxZ, max(minZ, full.zoom)))
        }
        var bestGroup: [GeotaggedMedia] = [points[0]]
        for anchor in points {
            let nearby = points.filter {
                abs($0.latitude - anchor.latitude) <= 3.0 && abs($0.longitude - anchor.longitude) <= 3.0
            }
            if nearby.count > bestGroup.count {
                bestGroup = nearby
            }
        }
        return fitZoomForPoints(bestGroup, viewWidthPt: viewWidthPt, viewHeightPt: viewHeightPt, minZoom: minZ, maxZoom: maxZ)
    }

    public static func cluster(points: [GeotaggedMedia], zoomLevel: Double) -> [PlaceCluster] {
        guard !points.isEmpty else { return [] }
        let clampedZoom = min(20.0, max(1.0, zoomLevel))
        let cellDeg = min(30.0, max(0.00025, 360.0 / (pow(2.0, clampedZoom) * 4.5)))

        struct CellKey: Hashable { let gx: Int64; let gy: Int64 }
        var order: [CellKey] = []
        var buckets: [CellKey: [GeotaggedMedia]] = [:]

        for pt in points {
            guard isValidCoordinate(lat: pt.latitude, lng: pt.longitude) else { continue }
            let key = CellKey(
                gx: Int64(floor((pt.longitude + 180.0) / cellDeg)),
                gy: Int64(floor((pt.latitude + 90.0) / cellDeg))
            )
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(pt)
        }

        return order.compactMap { cell in
            guard let list = buckets[cell], !list.isEmpty else { return nil }
            let avgLat = list.reduce(0.0) { $0 + $1.latitude } / Double(list.count)
            let avgLng = list.reduce(0.0) { $0 + $1.longitude } / Double(list.count)
            return PlaceCluster(
                id: "\(cell.gx)_\(cell.gy)_\(list[0].item.id)",
                latitude: avgLat,
                longitude: avgLng,
                items: list
            )
        }
    }
}

// MARK: - Memories ("On This Day")

public enum MemoriesHelper {
    public static func buildMemoriesFromItems(
        _ items: [MediaItem],
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> [MemoryYearGroup] {
        let todayComps = calendar.dateComponents([.year, .month, .day], from: today)
        guard let tYear = todayComps.year, let tMonth = todayComps.month, let tDay = todayComps.day else {
            return []
        }

        var grouped: [Int: [MediaItem]] = [:]
        for item in items {
            guard let taken = FormatUtils.parseIsoDate(item.takenAt) else { continue }
            let comps = calendar.dateComponents([.year, .month, .day], from: taken)
            guard let y = comps.year, let m = comps.month, let d = comps.day else { continue }
            if y < tYear && m == tMonth && d == tDay {
                grouped[y, default: []].append(item)
            }
        }
        return grouped.keys.sorted(by: >).map { year in
            MemoryYearGroup(year: year, yearsAgo: tYear - year, items: grouped[year] ?? [])
        }
    }

    public static func formatYearsAgo(_ yearsAgo: Int) -> String {
        yearsAgo == 1 ? "1 year ago" : "\(yearsAgo) years ago"
    }
}

// MARK: - Photo Edit Params & Matrix

public enum CropAspectPreset: String, CaseIterable, Identifiable, Sendable {
    case free = "Free"
    case square = "1:1"
    case fourThree = "4:3"
    case threeFour = "3:4"
    case threeTwo = "3:2"
    case twoThree = "2:3"
    case sixteenNine = "16:9"
    case nineSixteen = "9:16"

    public var id: String { rawValue }
    public var label: String { rawValue }
    public var ratio: Float? {
        switch self {
        case .free: return nil
        case .square: return 1.0
        case .fourThree: return 4.0 / 3.0
        case .threeFour: return 3.0 / 4.0
        case .threeTwo: return 3.0 / 2.0
        case .twoThree: return 2.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        case .nineSixteen: return 9.0 / 16.0
        }
    }
}

public enum PhotoFilterPreset: String, CaseIterable, Identifiable, Sendable {
    case original = "Original"
    case vivid = "Vivid"
    case warm = "Warm"
    case cool = "Cool"
    case noir = "Noir"
    case mono = "Mono"
    case sepia = "Sepia"
    case fade = "Fade"
    case cinema = "Cinema"
    case golden = "Golden"

    public var id: String { rawValue }
    public var label: String { rawValue }
}

public struct NormalizedCropRect: Equatable, Sendable {
    public static let minCropSpan: Float = 0.12

    public var left: Float
    public var top: Float
    public var right: Float
    public var bottom: Float

    public init(left: Float = 0, top: Float = 0, right: Float = 1, bottom: Float = 1) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Float { max(Self.minCropSpan, right - left) }
    public var height: Float { max(Self.minCropSpan, bottom - top) }
    public var isFullFrame: Bool {
        left <= 0.002 && top <= 0.002 && right >= 0.998 && bottom >= 0.998
    }

    public static func forAspectRatio(imageAspect: Float, targetAspect: Float?) -> NormalizedCropRect {
        guard let targetAspect, imageAspect.isFinite, imageAspect > 0 else {
            return NormalizedCropRect()
        }
        if imageAspect > targetAspect {
            let fracW = min(1, max(minCropSpan, targetAspect / imageAspect))
            let padX = (1 - fracW) / 2
            return NormalizedCropRect(left: padX, top: 0, right: 1 - padX, bottom: 1)
        } else {
            let fracH = min(1, max(minCropSpan, imageAspect / targetAspect))
            let padY = (1 - fracH) / 2
            return NormalizedCropRect(left: 0, top: padY, right: 1, bottom: 1 - padY)
        }
    }
}

public struct PhotoEditParams: Equatable, Sendable {
    public var rotationDegrees: Int // 0, 90, 180, 270
    public var straightenDegrees: Float // -45 .. +45
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var exposure: Float   // -100 .. +100 (-1..+1 EV)
    public var brightness: Float // -50 .. +50
    public var contrast: Float   // 0.5 .. 1.5
    public var saturation: Float // 0 .. 2
    public var warmth: Float     // -50 .. +50
    public var tint: Float       // -50 .. +50
    public var fade: Float       // 0 .. 100
    public var vignette: Float   // 0 .. 100
    public var sharpen: Float    // 0 .. 100
    public var filter: PhotoFilterPreset
    public var filterIntensity: Float // 0 .. 1
    public var crop: NormalizedCropRect

    public init(
        rotationDegrees: Int = 0,
        straightenDegrees: Float = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        exposure: Float = 0,
        brightness: Float = 0,
        contrast: Float = 1,
        saturation: Float = 1,
        warmth: Float = 0,
        tint: Float = 0,
        fade: Float = 0,
        vignette: Float = 0,
        sharpen: Float = 0,
        filter: PhotoFilterPreset = .original,
        filterIntensity: Float = 1,
        crop: NormalizedCropRect = NormalizedCropRect()
    ) {
        self.rotationDegrees = rotationDegrees
        self.straightenDegrees = straightenDegrees
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.exposure = exposure
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.warmth = warmth
        self.tint = tint
        self.fade = fade
        self.vignette = vignette
        self.sharpen = sharpen
        self.filter = filter
        self.filterIntensity = filterIntensity
        self.crop = crop
    }

    public var hasColorChanges: Bool {
        exposure != 0 ||
            brightness != 0 ||
            contrast != 1 ||
            saturation != 1 ||
            warmth != 0 ||
            tint != 0 ||
            fade != 0 ||
            (filter != .original && filterIntensity > 0.001)
    }

    public var hasChanges: Bool {
        (rotationDegrees % 360) != 0 ||
            abs(straightenDegrees) > 0.05 ||
            flipHorizontal ||
            flipVertical ||
            hasColorChanges ||
            vignette > 0.05 ||
            sharpen > 0.05 ||
            !crop.isFullFrame
    }

    public func rotatedRight() -> PhotoEditParams {
        var next = self
        next.rotationDegrees = (rotationDegrees + 90) % 360
        next.crop = NormalizedCropRect()
        return next
    }

    public func rotatedLeft() -> PhotoEditParams {
        var next = self
        next.rotationDegrees = (rotationDegrees + 270) % 360
        next.crop = NormalizedCropRect()
        return next
    }

    public func toggledFlip() -> PhotoEditParams {
        var next = self
        next.flipHorizontal = !flipHorizontal
        next.crop = NormalizedCropRect(
            left: 1 - crop.right,
            top: crop.top,
            right: 1 - crop.left,
            bottom: crop.bottom
        )
        return next
    }

    public func toggledFlipVertical() -> PhotoEditParams {
        var next = self
        next.flipVertical = !flipVertical
        next.crop = NormalizedCropRect(
            left: crop.left,
            top: 1 - crop.bottom,
            right: crop.right,
            bottom: 1 - crop.top
        )
        return next
    }

    public func autoEnhanced() -> PhotoEditParams {
        var next = self
        next.exposure = 12
        next.brightness = 6
        next.contrast = 1.12
        next.saturation = 1.16
        next.warmth = 5
        next.sharpen = 20
        return next
    }

    public static func straightenAutoScale(angleDegrees: Float, width: Float, height: Float) -> Float {
        guard abs(angleDegrees) >= 0.05, width > 0, height > 0 else { return 1 }
        let rad = Double(abs(angleDegrees)) * .pi / 180.0
        let c = Float(abs(cos(rad)))
        let s = Float(abs(sin(rad)))
        let aspect = width / height
        return max(1, max(c + s / aspect, c + s * aspect))
    }

    private static let identity4x5: [Float] = [
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
    ]

    public static func presetMatrixValues(_ preset: PhotoFilterPreset) -> [Float] {
        switch preset {
        case .original: return identity4x5
        case .vivid:
            return [
                1.22, -0.06, -0.04, 0, -6,
                -0.04, 1.20, -0.04, 0, -6,
                -0.04, -0.06, 1.24, 0, -6,
                0, 0, 0, 1, 0,
            ]
        case .warm:
            return [
                1.14, 0.04, 0, 0, 6,
                0, 1.04, 0, 0, 2,
                0, 0, 0.86, 0, -4,
                0, 0, 0, 1, 0,
            ]
        case .cool:
            return [
                0.88, 0, 0.03, 0, -3,
                0, 1.02, 0.04, 0, 2,
                0.02, 0.05, 1.16, 0, 6,
                0, 0, 0, 1, 0,
            ]
        case .noir:
            return [
                0.30, 0.88, 0.12, 0, -34,
                0.30, 0.88, 0.12, 0, -34,
                0.30, 0.88, 0.12, 0, -34,
                0, 0, 0, 1, 0,
            ]
        case .mono:
            return [
                0.26, 0.72, 0.10, 0, -8,
                0.26, 0.72, 0.10, 0, -8,
                0.26, 0.72, 0.10, 0, -8,
                0, 0, 0, 1, 0,
            ]
        case .sepia:
            return [
                0.393, 0.769, 0.189, 0, 0,
                0.349, 0.686, 0.168, 0, 0,
                0.272, 0.534, 0.131, 0, 0,
                0, 0, 0, 1, 0,
            ]
        case .fade:
            return [
                0.90, 0.04, 0.02, 0, 22,
                0.02, 0.90, 0.04, 0, 20,
                0.04, 0.02, 0.88, 0, 24,
                0, 0, 0, 1, 0,
            ]
        case .cinema:
            return [
                1.14, 0.03, -0.05, 0, -10,
                -0.02, 1.06, 0.04, 0, -4,
                -0.04, 0.08, 1.10, 0, 4,
                0, 0, 0, 1, 0,
            ]
        case .golden:
            return [
                1.18, 0.08, -0.02, 0, 10,
                0.03, 1.06, -0.02, 0, 4,
                -0.04, -0.02, 0.82, 0, -6,
                0, 0, 0, 1, 0,
            ]
        }
    }

    private static func multiply4x5(_ a: [Float], _ b: [Float]) -> [Float] {
        var out = Array(repeating: Float(0), count: 20)
        for row in 0..<4 {
            let r = row * 5
            for col in 0..<4 {
                out[r + col] =
                    a[r + 0] * b[0 * 5 + col] +
                    a[r + 1] * b[1 * 5 + col] +
                    a[r + 2] * b[2 * 5 + col] +
                    a[r + 3] * b[3 * 5 + col]
            }
            out[r + 4] =
                a[r + 0] * b[4] +
                a[r + 1] * b[9] +
                a[r + 2] * b[14] +
                a[r + 3] * b[19] +
                a[r + 4]
        }
        return out
    }

    /// Builds a 4x5 RGBA color matrix (20 floats, bias normalized to 0..255 scale matching Android ColorMatrix).
    public func buildColorMatrixValues() -> [Float] {
        let c = min(1.5, max(0.5, contrast))
        let b = (min(50, max(-50, brightness)) / 50) * 70
        let s = min(2, max(0, saturation))
        let w = min(50, max(-50, warmth)) / 50
        let t = min(50, max(-50, tint)) / 50
        let expGain = Float(pow(2.0, Double(min(100, max(-100, exposure))) / 100.0))
        let fadeNorm = min(100, max(0, fade)) / 100

        let invS = 1 - s
        let lr = 0.2126 * invS
        let lg = 0.7152 * invS
        let lb = 0.0722 * invS
        let satM: [Float] = [
            lr + s, lg, lb, 0, 0,
            lr, lg + s, lb, 0, 0,
            lr, lg, lb + s, 0, 0,
            0, 0, 0, 1, 0,
        ]

        let warmR = min(1.28, max(0.75, 1 + w * 0.14 + t * 0.08))
        let tintG = min(1.20, max(0.80, 1 - t * 0.12))
        let warmB = min(1.28, max(0.75, 1 - w * 0.14 + t * 0.08))
        let fadeScale = 1 - fadeNorm * 0.22
        let fadeLift = fadeNorm * 36
        let gain = c * expGain * fadeScale
        let offset = (128 * (1 - c) + b) * fadeScale + fadeLift
        let toneM: [Float] = [
            gain * warmR, 0, 0, 0, offset,
            0, gain * tintG, 0, 0, offset,
            0, 0, gain * warmB, 0, offset,
            0, 0, 0, 1, 0,
        ]

        let adjusted = Self.multiply4x5(toneM, satM)
        let intensity = min(1, max(0, filterIntensity))
        if filter != .original && intensity > 0.001 {
            let preset = Self.presetMatrixValues(filter)
            let blended = (0..<20).map { i in
                Self.identity4x5[i] + (preset[i] - Self.identity4x5[i]) * intensity
            }
            return Self.multiply4x5(blended, adjusted)
        }
        return adjusted
    }
}

// MARK: - Format Utils

public enum FormatUtils {
    private static let formatterLock = NSLock()
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let ymdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let sameYearDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d"
        return f
    }()
    private static let fullDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d, yyyy"
        return f
    }()
    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy · h:mm a"
        return f
    }()
    private static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM yyyy"
        return f
    }()
    private static let monthBreakFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(bytes)
        var idx = 0
        while v >= 1024.0 && idx < units.count - 1 {
            v /= 1024.0
            idx += 1
        }
        return idx == 0 ? "\(bytes) B" : String(format: "%.1f %@", v, units[idx])
    }

    public static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    public static func parseIsoDate(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        return formatterLock.withLock {
            if let d = isoFractional.date(from: iso) { return d }
            if let d = isoPlain.date(from: iso) { return d }
            return ymdFormatter.date(from: String(iso.prefix(10)))
        }
    }

    public static func dayKey(fromIso iso: String, calendar: Calendar = .current) -> Date {
        let d = parseIsoDate(iso) ?? Date()
        return calendar.startOfDay(for: d)
    }

    public static func formatDayKeyString(_ date: Date) -> String {
        formatterLock.withLock { ymdFormatter.string(from: date) }
    }

    public static func formatMonthYear(_ date: Date) -> String {
        formatterLock.withLock { monthYearFormatter.string(from: date) }
    }

    public static func formatMonthBreakHeader(_ date: Date) -> String {
        formatterLock.withLock { monthBreakFormatter.string(from: date) }
    }

    public static func formatDayHeader(_ date: Date, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: Date())
        let day = calendar.startOfDay(for: date)
        if day == today { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return "Yesterday"
        }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
        return formatterLock.withLock {
            sameYear ? sameYearDayFormatter.string(from: day) : fullDayFormatter.string(from: day)
        }
    }

    public static func formatDateTime(_ iso: String) -> String {
        guard let date = parseIsoDate(iso) else { return iso }
        return formatterLock.withLock { dateTimeFormatter.string(from: date) }
    }

    public static func initials(_ name: String) -> String {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        if parts.isEmpty { return "U" }
        if parts.count == 1 { return String(parts[0].prefix(2)).uppercased() }
        return "\(parts.first!.prefix(1))\(parts.last!.prefix(1))".uppercased()
    }

    public static func daysRemainingInTrash(deletedAtIso: String?, retentionDays: Int, now: Date = Date()) -> Int {
        guard let deleted = parseIsoDate(deletedAtIso) else { return retentionDays }
        let expiresAt = deleted.addingTimeInterval(Double(retentionDays) * 86400.0)
        let remSec = expiresAt.timeIntervalSince(now)
        return max(0, Int(ceil(remSec / 86400.0)))
    }
}
