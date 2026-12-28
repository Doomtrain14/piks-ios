import Foundation
import Photos
import UniformTypeIdentifiers
import PiksCore

public struct DeviceMediaFolder: Equatable, Identifiable, Sendable {
    public let bucketId: String
    public let displayName: String
    public let relativePath: String
    public let itemCount: Int
    public let coverAssetLocalId: String?

    public var id: String { bucketId }

    public init(
        bucketId: String,
        displayName: String,
        relativePath: String,
        itemCount: Int,
        coverAssetLocalId: String? = nil
    ) {
        self.bucketId = bucketId
        self.displayName = displayName
        self.relativePath = relativePath
        self.itemCount = itemCount
        self.coverAssetLocalId = coverAssetLocalId
    }
}

public struct ScannedDeviceAsset: Equatable, Identifiable, Sendable {
    public let localIdentifier: String
    public let displayName: String
    public let mimeType: String
    public let mediaType: String // "photo" | "video"
    public let fileSize: Int64
    public let dateModifiedSec: Int64
    public let durationSec: Double?

    public var id: String { localIdentifier }

    public init(
        localIdentifier: String,
        displayName: String,
        mimeType: String,
        mediaType: String,
        fileSize: Int64,
        dateModifiedSec: Int64,
        durationSec: Double? = nil
    ) {
        self.localIdentifier = localIdentifier
        self.displayName = displayName
        self.mimeType = mimeType
        self.mediaType = mediaType
        self.fileSize = fileSize
        self.dateModifiedSec = dateModifiedSec
        self.durationSec = durationSec
    }
}

/// PhotoKit-backed device album discovery, unbacked-up asset scanning, and live change observer.
public final class DeviceMediaScanner: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onLibraryChanged: @Sendable () -> Void
    private var observing = false

    public init(onLibraryChanged: @escaping @Sendable () -> Void) {
        self.onLibraryChanged = onLibraryChanged
        super.init()
    }

    deinit {
        stopObserving()
    }

    public func startObserving() {
        guard !observing else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        PHPhotoLibrary.shared().register(self)
        observing = true
    }

    public func stopObserving() {
        guard observing else { return }
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        observing = false
    }

    public func photoLibraryDidChange(_ changeInstance: PHChange) {
        onLibraryChanged()
    }

    public static func discoverFolders() -> [DeviceMediaFolder] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }

        var folders: [DeviceMediaFolder] = []
        var seen = Set<String>()

        let latestOpts = PHFetchOptions()
        latestOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let smartSubtypes: [PHAssetCollectionSubtype] = [
            .smartAlbumUserLibrary,
            .smartAlbumFavorites,
            .smartAlbumScreenshots,
            .smartAlbumSelfPortraits,
            .smartAlbumVideos,
        ]
        for subtype in smartSubtypes {
            let res = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            res.enumerateObjects { col, _, _ in
                guard seen.insert(col.localIdentifier).inserted else { return }
                let fetched = PHAsset.fetchAssets(in: col, options: latestOpts)
                let count = fetched.count
                if count > 0 || subtype == .smartAlbumUserLibrary {
                    folders.append(DeviceMediaFolder(
                        bucketId: col.localIdentifier,
                        displayName: col.localizedTitle ?? "Recents",
                        relativePath: "Photos / Smart Album",
                        itemCount: count,
                        coverAssetLocalId: fetched.firstObject?.localIdentifier
                    ))
                }
            }
        }

        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userAlbums.enumerateObjects { col, _, _ in
            guard seen.insert(col.localIdentifier).inserted else { return }
            let fetched = PHAsset.fetchAssets(in: col, options: latestOpts)
            let count = fetched.count
            if count > 0 {
                folders.append(DeviceMediaFolder(
                    bucketId: col.localIdentifier,
                    displayName: col.localizedTitle ?? "Album",
                    relativePath: "Photos / Album",
                    itemCount: count,
                    coverAssetLocalId: fetched.firstObject?.localIdentifier
                ))
            }
        }
        return folders
    }

    public static func scanUnbackedUpAssets(
        enabledBucketIds: [String],
        includeVideos: Bool,
        alreadyBackedUpIds: Set<String>,
        limit: Int = 200
    ) -> [ScannedDeviceAsset] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited, !enabledBucketIds.isEmpty else { return [] }

        let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: enabledBucketIds, options: nil)
        let fetchOpts = PHFetchOptions()
        fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if !includeVideos {
            fetchOpts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }

        var results: [ScannedDeviceAsset] = []
        var seenAssets = Set<String>()

        collections.enumerateObjects { col, _, stopCols in
            let assets = PHAsset.fetchAssets(in: col, options: fetchOpts)
            assets.enumerateObjects { asset, _, stopAssets in
                if results.count >= limit {
                    stopAssets.pointee = true
                    stopCols.pointee = true
                    return
                }
                guard asset.mediaType == .image || (includeVideos && asset.mediaType == .video) else { return }
                let lid = asset.localIdentifier
                guard !alreadyBackedUpIds.contains(lid), seenAssets.insert(lid).inserted else { return }

                let resources = PHAssetResource.assetResources(for: asset)
                let primary = resources.first(where: { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }) ?? resources.first
                let filename = primary?.originalFilename ?? (asset.mediaType == .video ? "video.mp4" : "photo.jpg")
                let mime = primary.flatMap { UTType($0.uniformTypeIdentifier)?.preferredMIMEType }
                    ?? (asset.mediaType == .video ? "video/mp4" : "image/jpeg")
                let modSec = Int64((asset.modificationDate ?? asset.creationDate ?? Date()).timeIntervalSince1970)

                results.append(ScannedDeviceAsset(
                    localIdentifier: lid,
                    displayName: filename,
                    mimeType: mime,
                    mediaType: asset.mediaType == .video ? "video" : "photo",
                    fileSize: 0,
                    dateModifiedSec: modSec,
                    durationSec: asset.mediaType == .video && asset.duration > 0 ? asset.duration : nil
                ))
            }
        }
        return results
    }

    public static func listAssetsInFolder(
        bucketId: String,
        includeVideos: Bool = true,
        limit: Int = 500
    ) -> [ScannedDeviceAsset] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }

        let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [bucketId], options: nil)
        guard let col = collections.firstObject else { return [] }

        let fetchOpts = PHFetchOptions()
        fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if !includeVideos {
            fetchOpts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }

        var results: [ScannedDeviceAsset] = []
        let assets = PHAsset.fetchAssets(in: col, options: fetchOpts)
        assets.enumerateObjects { asset, _, stop in
            if results.count >= limit {
                stop.pointee = true
                return
            }
            guard asset.mediaType == .image || (includeVideos && asset.mediaType == .video) else { return }
            let lid = asset.localIdentifier
            let resources = PHAssetResource.assetResources(for: asset)
            let primary = resources.first(where: { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }) ?? resources.first
            let filename = primary?.originalFilename ?? (asset.mediaType == .video ? "video.mp4" : "photo.jpg")
            let mime = primary.flatMap { UTType($0.uniformTypeIdentifier)?.preferredMIMEType }
                ?? (asset.mediaType == .video ? "video/mp4" : "image/jpeg")
            let modSec = Int64((asset.modificationDate ?? asset.creationDate ?? Date()).timeIntervalSince1970)
            results.append(ScannedDeviceAsset(
                localIdentifier: lid,
                displayName: filename,
                mimeType: mime,
                mediaType: asset.mediaType == .video ? "video" : "photo",
                fileSize: 0,
                dateModifiedSec: modSec,
                durationSec: asset.mediaType == .video && asset.duration > 0 ? asset.duration : nil
            ))
        }
        return results
    }

    public static func listAssetIdsByFolder(bucketIds: [String]) -> [String: Set<String>] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited, !bucketIds.isEmpty else { return [:] }
        var map: [String: Set<String>] = [:]
        let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: bucketIds, options: nil)
        collections.enumerateObjects { col, _, _ in
            var ids = Set<String>()
            let assets = PHAsset.fetchAssets(in: col, options: nil)
            assets.enumerateObjects { asset, _, _ in
                if asset.mediaType == .image || asset.mediaType == .video {
                    ids.insert(asset.localIdentifier)
                }
            }
            map[col.localIdentifier] = ids
        }
        return map
    }
}
