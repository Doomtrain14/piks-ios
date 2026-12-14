import XCTest
@testable import PiksCore

final class StorageSaverAndPlacesTests: XCTestCase {
    func testStorageSaverPhotoDimensionsCapAt16MPAnd4096() {
        let (w1, h1) = StorageSaverPolicy.computeTargetPhotoDimensions(width: 8000, height: 6000)
        XCTAssertLessThanOrEqual(Int64(w1) * Int64(h1), StorageSaverPolicy.maxPhotoPixels + 10_000)
        XCTAssertLessThanOrEqual(max(w1, h1), StorageSaverPolicy.maxPhotoLongEdge)

        let (w2, h2) = StorageSaverPolicy.computeTargetPhotoDimensions(width: 2000, height: 1500)
        XCTAssertEqual(w2, 2000)
        XCTAssertEqual(h2, 1500)
    }

    func testStorageSaverVideoPolicy() {
        XCTAssertTrue(StorageSaverPolicy.shouldTranscodeVideo(width: 3840, height: 2160, durationSec: 10, fileSizeBytes: 5_000_000))
        XCTAssertFalse(StorageSaverPolicy.shouldTranscodeVideo(width: 1920, height: 1080, durationSec: 20, fileSizeBytes: 8_000_000))
        XCTAssertTrue(StorageSaverPolicy.shouldTranscodeVideo(width: 1920, height: 1080, durationSec: 5, fileSizeBytes: 15_000_000))

        let (tw, th) = StorageSaverPolicy.computeTargetVideoDimensions(rawWidth: 3840, rawHeight: 2160)
        XCTAssertEqual(tw, 1920)
        XCTAssertEqual(th, 1080)
        XCTAssertEqual(StorageSaverPolicy.computeTargetVideoBitrateBps(width: 1920, height: 1080), 5_500_000)
    }

    func testBackupSettingsShouldCompressTargets() {
        let photosOnly = BackupSettings(uploadQuality: .storageSaver, storageSaverTarget: .imagesOnly)
        XCTAssertTrue(photosOnly.shouldCompress(mediaType: "photo"))
        XCTAssertFalse(photosOnly.shouldCompress(mediaType: "video"))

        let videosOnly = BackupSettings(uploadQuality: .storageSaver, storageSaverTarget: .videosOnly)
        XCTAssertFalse(videosOnly.shouldCompress(mediaType: "photo"))
        XCTAssertTrue(videosOnly.shouldCompress(mediaType: "video"))

        let original = BackupSettings(uploadQuality: .original, storageSaverTarget: .both)
        XCTAssertFalse(original.shouldCompress(mediaType: "photo"))
        XCTAssertFalse(original.shouldCompress(mediaType: "video"))
    }

    func testPlaceClustererRejectsNullIslandAndClustersNearbyPoints() {
        XCTAssertFalse(PlaceClusterer.isValidCoordinate(lat: 0, lng: 0))
        XCTAssertFalse(PlaceClusterer.isValidCoordinate(lat: 91, lng: 10))
        XCTAssertTrue(PlaceClusterer.isValidCoordinate(lat: 37.7749, lng: -122.4194))

        let p1 = GeotaggedMedia(item: MediaItem(id: "1"), latitude: 37.7749, longitude: -122.4194)
        let p2 = GeotaggedMedia(item: MediaItem(id: "2"), latitude: 37.7750, longitude: -122.4193)
        let p3 = GeotaggedMedia(item: MediaItem(id: "3"), latitude: 35.6762, longitude: 139.6503)

        let clusters = PlaceClusterer.cluster(points: [p1, p2, p3], zoomLevel: 5.0)
        XCTAssertEqual(clusters.count, 2)
        XCTAssertEqual(clusters.map(\.count).sorted(), [1, 2])
    }

    func testPlaceClustererComputesBoundedInitialCameraAndColocation() {
        let spotA = GeotaggedMedia(item: MediaItem(id: "a"), latitude: 14.5528, longitude: 121.0214)
        let spotB = GeotaggedMedia(item: MediaItem(id: "b"), latitude: 14.5535, longitude: 121.0220)
        let regional = GeotaggedMedia(item: MediaItem(id: "c"), latitude: 15.1450, longitude: 120.5887)
        let tokyo = GeotaggedMedia(item: MediaItem(id: "d"), latitude: 35.6762, longitude: 139.6503)

        let fewTarget = PlaceClusterer.computeCameraTarget(points: [spotA, spotB], initial: true)
        XCTAssertNotNil(fewTarget)
        XCTAssertEqual(fewTarget!.zoom, PlaceClusterer.initialMaxZoom, accuracy: 0.001)

        let regionalTarget = PlaceClusterer.computeCameraTarget(points: [spotA, regional], initial: true)
        XCTAssertNotNil(regionalTarget)
        XCTAssertGreaterThanOrEqual(regionalTarget!.zoom, PlaceClusterer.initialMinZoom)
        XCTAssertLessThan(regionalTarget!.zoom, PlaceClusterer.initialMaxZoom)

        let globalTarget = PlaceClusterer.computeCameraTarget(points: [spotA, spotB, tokyo], initial: true)
        XCTAssertNotNil(globalTarget)
        XCTAssertGreaterThanOrEqual(globalTarget!.zoom, PlaceClusterer.initialMinZoom)
        XCTAssertEqual(globalTarget!.latitude, 14.553, accuracy: 0.05)

        let fitAllTarget = PlaceClusterer.computeCameraTarget(points: [spotA, spotB, tokyo], initial: false)
        XCTAssertNotNil(fitAllTarget)
        XCTAssertLessThan(fitAllTarget!.zoom, PlaceClusterer.initialMinZoom)

        let nearby = GeotaggedMedia(item: MediaItem(id: "n"), latitude: 14.5580, longitude: 121.0260)
        let tight = PlaceCluster(id: "tight", latitude: 14.554, longitude: 121.023, items: [spotA, spotB, nearby])
        let wide = PlaceCluster(id: "wide", latitude: 14.85, longitude: 120.80, items: [spotA, regional])
        XCTAssertTrue(PlaceClusterer.isColocated(tight))
        XCTAssertFalse(PlaceClusterer.isColocated(wide))

        let rep = PlaceClusterer.representativeCoordinate(
            PlaceCluster(id: "rep", latitude: 14.554, longitude: 121.023, items: [nearby, spotA, spotB])
        )
        XCTAssertEqual(rep.latitude, spotA.latitude, accuracy: 0.001)
        XCTAssertEqual(rep.longitude, spotA.longitude, accuracy: 0.001)
    }

    func testMemoriesHelperGroupsPreviousYearsOnSameMonthDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12))!

        let items = [
            MediaItem(id: "a", takenAt: "2024-06-15T10:00:00Z"),
            MediaItem(id: "b", takenAt: "2024-06-15T18:30:00Z"),
            MediaItem(id: "c", takenAt: "2022-06-15T08:00:00Z"),
            MediaItem(id: "d", takenAt: "2026-06-15T09:00:00Z"), // same year, excluded
            MediaItem(id: "e", takenAt: "2023-06-16T09:00:00Z"), // wrong day, excluded
        ]

        let groups = MemoriesHelper.buildMemoriesFromItems(items, today: today, calendar: cal)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].year, 2024)
        XCTAssertEqual(groups[0].yearsAgo, 2)
        XCTAssertEqual(groups[0].items.count, 2)
        XCTAssertEqual(groups[1].year, 2022)
        XCTAssertEqual(groups[1].yearsAgo, 4)
    }

    func testPhotoEditParamsTransformationsAndColorMatrix() {
        var params = PhotoEditParams()
        XCTAssertFalse(params.hasChanges)

        params = params.rotatedRight()
        XCTAssertEqual(params.rotationDegrees, 90)
        XCTAssertTrue(params.hasChanges)

        let cropped = NormalizedCropRect.forAspectRatio(imageAspect: 2.0, targetAspect: 1.0)
        XCTAssertEqual(cropped.left, 0.25, accuracy: 0.001)
        XCTAssertEqual(cropped.right, 0.75, accuracy: 0.001)

        let matrix = PhotoEditParams().buildColorMatrixValues()
        XCTAssertEqual(matrix.count, 20)
        XCTAssertEqual(matrix[0], 1.0, accuracy: 0.001)
        XCTAssertEqual(matrix[6], 1.0, accuracy: 0.001)
        XCTAssertEqual(matrix[12], 1.0, accuracy: 0.001)
        XCTAssertEqual(matrix[18], 1.0, accuracy: 0.001)

        // New editing capabilities: straighten auto-scale, filters, flipV, autoEnhance
        XCTAssertEqual(PhotoEditParams.straightenAutoScale(angleDegrees: 0, width: 1000, height: 1000), 1.0, accuracy: 0.001)
        XCTAssertEqual(PhotoEditParams.straightenAutoScale(angleDegrees: 45, width: 1000, height: 1000), 1.4142, accuracy: 0.01)

        let sepiaFull = PhotoEditParams(filter: .sepia, filterIntensity: 1.0)
        XCTAssertTrue(sepiaFull.hasChanges)
        let sepiaZero = PhotoEditParams(filter: .sepia, filterIntensity: 0.0)
        XCTAssertFalse(sepiaZero.hasChanges)
        XCTAssertEqual(sepiaZero.buildColorMatrixValues()[0], 1.0, accuracy: 0.001)

        let flippedV = PhotoEditParams().toggledFlipVertical()
        XCTAssertTrue(flippedV.flipVertical)
        XCTAssertTrue(flippedV.hasChanges)

        let enhanced = PhotoEditParams().autoEnhanced()
        XCTAssertTrue(enhanced.hasChanges)
        XCTAssertGreaterThan(enhanced.buildColorMatrixValues()[0], 1.0)
    }

    func testSettingsNormalizationHelpers() {
        XCTAssertEqual(SettingsStore.normalizeServerUrl("piks.example.com/"), "https://piks.example.com")
        XCTAssertEqual(SettingsStore.normalizeServerUrl("http://192.168.1.5:3000///"), "http://192.168.1.5:3000")
        XCTAssertEqual(SettingsStore.normalizeServerUrl("Https://Piks.Doomtrain.Org/"), "https://piks.doomtrain.org")
        XCTAssertEqual(SettingsStore.normalizeServerUrl("HTTP://Piks.Example.COM:8080/SubPath/"), "http://piks.example.com:8080/SubPath")
        XCTAssertEqual(SettingsStore.normalizeAccountKey("Https://piks.doomtrain.org/|u1"), "https://piks.doomtrain.org|u1")
        XCTAssertEqual(SettingsStore.normalizeAccentHex("448aff"), "#448AFF")
        XCTAssertNil(SettingsStore.normalizeAccentHex("#ZZZZZZ"))
    }

    func testVaultKdfParamsDefaultsAndConcurrentDateFormatting() throws {
        let minimalJson = Data(#"{}"#.utf8)
        let decoded = try JSONDecoder().decode(VaultKdfParams.self, from: minimalJson)
        XCTAssertEqual(decoded.algorithm, "argon2id")
        XCTAssertEqual(decoded.timeCost, 3)
        XCTAssertEqual(decoded.memoryKiB, 32768)
        XCTAssertEqual(decoded.parallelism, 1)

        DispatchQueue.concurrentPerform(iterations: 64) { i in
            let iso = i % 2 == 0 ? "2025-07-04T15:30:00.123Z" : "2025-07-04T15:30:00Z"
            let day = FormatUtils.dayKey(fromIso: iso)
            XCTAssertEqual(FormatUtils.formatDayKeyString(day).count, 10)
            XCTAssertFalse(FormatUtils.formatDayHeader(day).isEmpty)
        }
    }

    func testLocalCleanupPolicyRejectsEditedOrSizeChangedAssets() {
        // Exact unmodified match is safe to delete
        XCTAssertTrue(LocalCleanupPolicy.isSafeToDelete(
            recordedFileSize: 4_000_000,
            recordedDateModifiedSec: 1_700_000_000,
            backedUpAtMs: 1_700_000_100_000,
            currentFileSize: 4_000_000,
            currentDateModifiedSec: 1_700_000_000
        ))

        // Modified timestamp changed after backup -> reject
        XCTAssertFalse(LocalCleanupPolicy.isSafeToDelete(
            recordedFileSize: 4_000_000,
            recordedDateModifiedSec: 1_700_000_000,
            backedUpAtMs: 1_700_000_100_000,
            currentFileSize: 4_000_000,
            currentDateModifiedSec: 1_700_000_500
        ))

        // File size changed in-place -> reject
        XCTAssertFalse(LocalCleanupPolicy.isSafeToDelete(
            recordedFileSize: 4_000_000,
            recordedDateModifiedSec: 1_700_000_000,
            backedUpAtMs: 1_700_000_100_000,
            currentFileSize: 4_250_000,
            currentDateModifiedSec: 1_700_000_000
        ))

        // Missing modification date when backup recorded one -> reject
        XCTAssertFalse(LocalCleanupPolicy.isSafeToDelete(
            recordedFileSize: 4_000_000,
            recordedDateModifiedSec: 1_700_000_000,
            backedUpAtMs: 1_700_000_100_000,
            currentFileSize: 4_000_000,
            currentDateModifiedSec: nil
        ))

        // Legacy row (dateModifiedSec == 0) edited after backedUpAtMs -> reject
        XCTAssertFalse(LocalCleanupPolicy.isSafeToDelete(
            recordedFileSize: 4_000_000,
            recordedDateModifiedSec: 0,
            backedUpAtMs: 1_700_000_100_000,
            currentFileSize: 4_000_000,
            currentDateModifiedSec: 1_700_000_500
        ))
    }

    func testDateRangeFilterFormatterIncludesFullEndDate() {
        XCTAssertNil(DateRangeFilterFormatter.isoStartOfDay(""))
        XCTAssertNil(DateRangeFilterFormatter.isoEndOfDay("   "))
        XCTAssertEqual(DateRangeFilterFormatter.isoStartOfDay("2026-06-15"), "2026-06-15T00:00:00.000Z")
        XCTAssertEqual(DateRangeFilterFormatter.isoEndOfDay("2026-06-15"), "2026-06-15T23:59:59.999Z")
        XCTAssertEqual(DateRangeFilterFormatter.isoStartOfDay("2026-06-15T08:00:00Z"), "2026-06-15T08:00:00Z")
        XCTAssertEqual(DateRangeFilterFormatter.isoEndOfDay("2026-06-15T18:00:00Z"), "2026-06-15T18:00:00Z")
    }

    func testMediaMimeResolverHandlesHeicWebpGifAndVideos() {
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "HEIC"), .init(mimeType: "image/heic", mediaType: "photo"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "heif"), .init(mimeType: "image/heif", mediaType: "photo"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "webp"), .init(mimeType: "image/webp", mediaType: "photo"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "gif"), .init(mimeType: "image/gif", mediaType: "photo"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "png"), .init(mimeType: "image/png", mediaType: "photo"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "mov"), .init(mimeType: "video/quicktime", mediaType: "video"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "webm"), .init(mimeType: "video/webm", mediaType: "video"))
        XCTAssertEqual(MediaMimeResolver.resolve(pathExtension: "unknown", fallbackMediaType: "video"), .init(mimeType: "video/mp4", mediaType: "video"))
    }

    func testStorageSaverComputeSavedPercentageMatchesCrossPlatformContract() {
        // 10 MB pre-compression -> 4 MB uploaded plaintext + 6 MB saved => 60% saved
        XCTAssertEqual(StorageSaverPolicy.computeSavedPercentage(uploadedPlaintextBytes: 4_000_000, savedBytes: 6_000_000), 60)
        XCTAssertEqual(StorageSaverPolicy.computeSavedPercentage(uploadedPlaintextBytes: 4_000_000, savedBytes: 0), 0)
        XCTAssertEqual(StorageSaverPolicy.computeSavedPercentage(uploadedPlaintextBytes: 4_000_000, savedBytes: -100), 0)
    }
}
