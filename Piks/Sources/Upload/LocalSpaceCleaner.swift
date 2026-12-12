import Foundation
import Photos
import PiksCore

public struct ReclaimableLocalItem: Equatable, Identifiable, Sendable {
    public let assetLocalId: String
    public let displayName: String
    public let sizeBytes: Int64
    public var id: String { assetLocalId }
}

public struct LocalCleanupScanResult: Equatable, Sendable {
    public let items: [ReclaimableLocalItem]
    public let totalReclaimableBytes: Int64
    public let scannedCount: Int

    public init(items: [ReclaimableLocalItem] = [], totalReclaimableBytes: Int64 = 0, scannedCount: Int = 0) {
        self.items = items
        self.totalReclaimableBytes = totalReclaimableBytes
        self.scannedCount = scannedCount
    }
}

public struct LocalCleanupProgress: Equatable, Sendable {
    public let processed: Int
    public let total: Int
    public let freedBytes: Int64
}

public struct LocalCleanupSummary: Equatable, Sendable {
    public let deletedCount: Int
    public let freedBytes: Int64
    public let failedCount: Int
}

/// Scans backed-up PhotoKit assets still occupying local iPhone storage and deletes them in batches.
public final class LocalSpaceCleaner: @unchecked Sendable {
    private let db: PiksDatabase

    public init(db: PiksDatabase) {
        self.db = db
    }

    public func scanReclaimable() -> LocalCleanupScanResult {
        let entries = db.getAllBackedUpEntries()
        guard !entries.isEmpty else { return LocalCleanupScanResult() }

        let ids = entries.map(\.assetLocalId)
        let byId = Dictionary(uniqueKeysWithValues: entries.map { ($0.assetLocalId, $0) })
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)

        var items: [ReclaimableLocalItem] = []
        var totalBytes: Int64 = 0
        fetched.enumerateObjects { asset, _, _ in
            if let entry = byId[asset.localIdentifier] {
                let resources = PHAssetResource.assetResources(for: asset)
                let name = resources.first?.originalFilename ?? asset.localIdentifier
                let sz = (resources.first?.value(forKey: "fileSize") as? Int64) ?? entry.fileSize
                items.append(ReclaimableLocalItem(assetLocalId: asset.localIdentifier, displayName: name, sizeBytes: max(0, sz)))
                totalBytes += max(0, sz)
            }
        }
        return LocalCleanupScanResult(items: items, totalReclaimableBytes: totalBytes, scannedCount: entries.count)
    }

    public func deleteItems(
        _ items: [ReclaimableLocalItem],
        onProgress: @escaping @Sendable (LocalCleanupProgress) -> Void
    ) async -> LocalCleanupSummary {
        guard !items.isEmpty else {
            return LocalCleanupSummary(deletedCount: 0, freedBytes: 0, failedCount: 0)
        }
        let batchSize = 50
        var deleted = 0
        var failed = 0
        var freed: Int64 = 0

        for start in stride(from: 0, to: items.count, by: batchSize) {
            let batch = Array(items[start..<min(start + batchSize, items.count)])
            let batchIds = batch.map(\.assetLocalId)
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: batchIds, options: nil)
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(fetched)
                }
                deleted += batch.count
                freed += batch.reduce(0) { $0 + $1.sizeBytes }
            } catch {
                failed += batch.count
            }
            onProgress(LocalCleanupProgress(processed: deleted + failed, total: items.count, freedBytes: freed))
        }
        return LocalCleanupSummary(deletedCount: deleted, freedBytes: freed, failedCount: failed)
    }
}
