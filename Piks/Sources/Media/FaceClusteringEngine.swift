import Foundation
import UIKit
import Vision
import Observation
import PiksCore

public struct PersonCluster: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public let cropPath: String
    public var mediaIds: [String]
    public var embedding: [Float]
    public let embeddingKind: String // "clip" (512-d) or "desc" (64-d)

    public var photoCount: Int { mediaIds.count }
}

private struct PersistedPeopleStore: Codable {
    let version: Int
    let scannedMediaIds: [String]
    let clusters: [PersonCluster]
}

public struct DuplicateGroupUI: Identifiable, Equatable, Sendable {
    public let id: String
    public let reason: String // "exact" | "ml" | "visual"
    public let similarity: Float
    public let items: [MediaItem]
}

/// On-device Apple Vision Face Detection + MobileCLIP/FeaturePrint Clustering (Library -> People)
/// and ML Duplicate Photo Detection. 100% private: never sends biometric data to any server.
@Observable
public final class FaceClusteringEngine: @unchecked Sendable {
    public var people: [PersonCluster] = []
    public var scanning: Bool = false
    public var scannedCount: Int = 0
    public var totalToScan: Int = 0

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let prefetcher: MediaPrefetcher
    @ObservationIgnored private let smartSearch: SmartSearchEngine
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var scannedIds = Set<String>()
    @ObservationIgnored private var clusters: [PersonCluster] = []
    @ObservationIgnored private var scanTask: Task<Void, Never>? = nil

    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private let cropsDir: URL

    public init(api: PiksApiClient, prefetcher: MediaPrefetcher, smartSearch: SmartSearchEngine) {
        self.api = api
        self.prefetcher = prefetcher
        self.smartSearch = smartSearch
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let baseDir = appSupport.appendingPathComponent("PiksPeople", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.storeURL = baseDir.appendingPathComponent("people_clusters_v1.json")
        self.cropsDir = baseDir.appendingPathComponent("crops", isDirectory: true)
        try? FileManager.default.createDirectory(at: cropsDir, withIntermediateDirectories: true)
        loadPersistedStore()
    }

    private func loadPersistedStore() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode(PersistedPeopleStore.self, from: data) else {
            return
        }
        let valid = decoded.clusters.filter {
            FileManager.default.fileExists(atPath: $0.cropPath) && !$0.mediaIds.isEmpty
        }
        lock.withLock {
            scannedIds = Set(decoded.scannedMediaIds)
            clusters = valid
        }
        let sorted = valid.sorted { $0.mediaIds.count > $1.mediaIds.count }
        Task { @MainActor in self.people = sorted }
    }

    private func savePersistedStore() {
        let snap: PersistedPeopleStore = lock.withLock {
            PersistedPeopleStore(
                version: 1,
                scannedMediaIds: Array(scannedIds),
                clusters: clusters
            )
        }
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private func publishPeople() {
        let sorted: [PersonCluster] = lock.withLock {
            clusters.sorted { $0.mediaIds.count > $1.mediaIds.count }
        }
        Task { @MainActor in self.people = sorted }
    }

    public func renamePerson(id: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock {
            if let idx = clusters.firstIndex(where: { $0.id == id }) {
                clusters[idx].name = trimmed
            }
        }
        savePersistedStore()
        publishPeople()
    }

    public func clearAll() {
        scanTask?.cancel()
        lock.withLock {
            scannedIds.removeAll()
            clusters.removeAll()
        }
        try? FileManager.default.removeItem(at: storeURL)
        if let files = try? FileManager.default.contentsOfDirectory(at: cropsDir, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
        Task { @MainActor in
            self.people = []
            self.scanning = false
            self.scannedCount = 0
            self.totalToScan = 0
        }
    }

    public func scanLibrary(items: [MediaItem], forceRescan: Bool = false) {
        guard !items.isEmpty else { return }
        if !forceRescan && scanTask != nil { return }
        scanTask?.cancel()
        scanTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.scanTask = nil }
            if forceRescan {
                self.lock.withLock {
                    self.scannedIds.removeAll()
                    self.clusters.removeAll()
                }
                if let files = try? FileManager.default.contentsOfDirectory(at: self.cropsDir, includingPropertiesForKeys: nil) {
                    for f in files { try? FileManager.default.removeItem(at: f) }
                }
            }
            let pending: [MediaItem] = self.lock.withLock {
                Array(items.filter { !$0.isVideo && !self.scannedIds.contains($0.id) }.prefix(400))
            }
            if pending.isEmpty {
                self.publishPeople()
                return
            }
            await MainActor.run {
                self.scanning = true
                self.scannedCount = 0
                self.totalToScan = pending.count
            }
            var done = 0
            for item in pending {
                if Task.isCancelled { break }
                if let thumb = await self.prefetcher.loadThumbnail(for: item, maxPixelSize: 1024),
                   let cgImg = thumb.cgImage {
                    let boxes = self.detectFaceBoxes(cgImage: cgImg)
                    for (fIdx, box) in boxes.prefix(6).enumerated() {
                        guard let cropCG = self.cropFace(cgImage: cgImg, normalizedBox: box) else { continue }
                        let clipVec = self.smartSearch.encodeFaceCropEmbedding(cgImage: cropCG)
                        let kind = clipVec != nil ? "clip" : "desc"
                        let vec = clipVec ?? self.computeFaceDescriptor(cgImage: cropCG)
                        let threshold: Float = (kind == "clip") ? 0.78 : 0.88
                        self.assignFace(
                            mediaId: item.id,
                            faceIdx: fIdx,
                            cropCG: cropCG,
                            vec: vec,
                            kind: kind,
                            threshold: threshold
                        )
                    }
                }
                self.lock.withLock { _ = self.scannedIds.insert(item.id) }
                done += 1
                if done % 4 == 0 || done == pending.count {
                    self.publishPeople()
                    let doneNow = done
                    await MainActor.run { self.scannedCount = doneNow }
                }
                if done % 12 == 0 {
                    self.savePersistedStore()
                }
            }
            self.savePersistedStore()
            self.publishPeople()
            await MainActor.run { self.scanning = false }
        }
    }

    private func detectFaceBoxes(cgImage: CGImage) -> [CGRect] {
        let req = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([req])
        let results = req.results ?? []
        return results.map(\.boundingBox).filter { $0.width >= 0.05 && $0.height >= 0.05 }
    }

    private func cropFace(cgImage: CGImage, normalizedBox: CGRect) -> CGImage? {
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        // Vision boundingBox uses bottom-left origin; CGImage cropping uses top-left origin
        let bx = normalizedBox.origin.x * w
        let bw = normalizedBox.size.width * w
        let bh = normalizedBox.size.height * h
        let by = (1.0 - normalizedBox.origin.y - normalizedBox.size.height) * h
        let padW = bw * 0.28
        let padH = bh * 0.28
        let rect = CGRect(
            x: max(0, bx - padW),
            y: max(0, by - padH),
            width: min(w - max(0, bx - padW), bw + padW * 2),
            height: min(h - max(0, by - padH), bh + padH * 2)
        ).integral
        guard rect.width >= 16, rect.height >= 16, let cropped = cgImage.cropping(to: rect) else { return nil }
        let target = CGSize(width: 160, height: 160)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.cgImage
    }

    private func assignFace(
        mediaId: String,
        faceIdx: Int,
        cropCG: CGImage,
        vec: [Float],
        kind: String,
        threshold: Float
    ) {
        var matched = false
        lock.withLock {
            var bestIdx = -1
            var bestSim = threshold
            for i in clusters.indices {
                let c = clusters[i]
                guard c.embeddingKind == kind, c.embedding.count == vec.count else { continue }
                var dot: Float = 0
                for k in 0..<vec.count { dot += vec[k] * c.embedding[k] }
                if dot >= bestSim {
                    bestSim = dot
                    bestIdx = i
                }
            }
            if bestIdx >= 0 {
                var ex = clusters[bestIdx]
                if !ex.mediaIds.contains(mediaId) { ex.mediaIds.append(mediaId) }
                let n = Float(max(1, ex.mediaIds.count))
                var avg = [Float](repeating: 0, count: vec.count)
                var sumSq: Float = 0
                for k in 0..<vec.count {
                    let v = (ex.embedding[k] * n + vec[k]) / (n + 1)
                    avg[k] = v
                    sumSq += v * v
                }
                let inv = sumSq > 1e-6 ? 1.0 / sqrt(sumSq) : 0
                for k in 0..<vec.count { avg[k] *= inv }
                ex.embedding = avg
                clusters[bestIdx] = ex
                matched = true
            }
        }
        if matched { return }
        let fname = "face_\(mediaId.prefix(12))_\(faceIdx)_\(UUID().uuidString.prefix(6)).jpg"
        let outURL = cropsDir.appendingPathComponent(fname)
        if let jpg = UIImage(cgImage: cropCG).jpegData(compressionQuality: 0.86),
           (try? jpg.write(to: outURL, options: .atomic)) != nil {
            lock.withLock {
                clusters.append(
                    PersonCluster(
                        id: "person_\(UUID().uuidString.prefix(8))",
                        name: "",
                        cropPath: outURL.path,
                        mediaIds: [mediaId],
                        embedding: vec,
                        embeddingKind: kind
                    )
                )
            }
        }
    }

    private func computeFaceDescriptor(cgImage: CGImage) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 8 * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return [Float](repeating: 0, count: 64)
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        var vec = [Float](repeating: 0, count: 64)
        var mean: Float = 0
        for i in 0..<64 {
            let r = Float(bytes[i * 4])
            let g = Float(bytes[i * 4 + 1])
            let b = Float(bytes[i * 4 + 2])
            let luma = r * 0.299 + g * 0.587 + b * 0.114
            vec[i] = luma
            mean += luma
        }
        mean /= 64.0
        var sumSq: Float = 0
        for i in 0..<64 {
            vec[i] -= mean
            sumSq += vec[i] * vec[i]
        }
        let inv = sumSq > 1e-6 ? 1.0 / sqrt(sumSq) : 0
        for i in 0..<64 { vec[i] *= inv }
        return vec
    }

    // MARK: - ML Duplicate Photo Detection (Exact Hash + MobileCLIP + Vision FeaturePrint)

    public func scanDuplicates(knownItems: [MediaItem]) async -> [DuplicateGroupUI] {
        var itemMap: [String: MediaItem] = [:]
        for m in knownItems { itemMap[m.id] = m }

        var groups: [DuplicateGroupUI] = []
        var usedIds = Set<String>()

        // 1. Server exact hash duplicates (works on encrypted blind-index hashes too)
        if let resp = try? await api.getDuplicates() {
            for dto in resp.groups where dto.items.count > 1 {
                let sorted = dto.items.sorted { $0.effectiveSizeBytes > $1.effectiveSizeBytes }
                for m in sorted {
                    itemMap[m.id] = m
                    usedIds.insert(m.id)
                }
                groups.append(DuplicateGroupUI(id: dto.id, reason: "exact", similarity: 1.0, items: sorted))
            }
        }

        // 2. MobileCLIP-S0 ML cosine-similarity near-duplicates (>= 0.945)
        let mlPairs = smartSearch.findMlDuplicatePairs(minCosine: 0.945)
        if !mlPairs.isEmpty {
            var parent: [String: String] = [:]
            var simMap: [String: Float] = [:]
            func find(_ x: String) -> String {
                var cur = x
                while let p = parent[cur], p != cur { cur = p }
                return cur
            }
            for (a, b, sim) in mlPairs where !usedIds.contains(a) && !usedIds.contains(b) {
                let ra = find(a)
                let rb = find(b)
                if ra != rb { parent[rb] = ra }
                simMap[ra] = max(simMap[ra] ?? sim, sim)
            }
            var buckets: [String: [String]] = [:]
            for (a, b, _) in mlPairs where !usedIds.contains(a) && !usedIds.contains(b) {
                let r = find(a)
                var list = buckets[r] ?? []
                if !list.contains(a) { list.append(a) }
                if !list.contains(b) { list.append(b) }
                buckets[r] = list
            }
            for (root, ids) in buckets where ids.count > 1 {
                var resolved: [MediaItem] = []
                for id in ids {
                    if let cached = itemMap[id] {
                        resolved.append(cached)
                    } else if let fetched = try? await api.getMedia(id: id) {
                        itemMap[id] = fetched
                        resolved.append(fetched)
                    }
                }
                resolved.sort { $0.effectiveSizeBytes > $1.effectiveSizeBytes }
                if resolved.count > 1 {
                    for m in resolved { usedIds.insert(m.id) }
                    groups.append(
                        DuplicateGroupUI(
                            id: "ml_\(resolved[0].id)",
                            reason: "ml",
                            similarity: simMap[root] ?? 0.95,
                            items: resolved
                        )
                    )
                }
            }
        }

        // 3. Apple Vision neural FeaturePrint fallback across remaining photos (works even without CLIP!)
        let remaining = Array(knownItems.filter { !$0.isVideo && !usedIds.contains($0.id) }.prefix(80))
        if remaining.count >= 2 {
            var prints: [(MediaItem, VNFeaturePrintObservation)] = []
            for item in remaining {
                if let img = await prefetcher.loadThumbnail(for: item, maxPixelSize: 512),
                   let cg = img.cgImage {
                    let req = VNGenerateImageFeaturePrintRequest()
                    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                    if (try? handler.perform([req])) != nil, let obs = req.results?.first {
                        prints.append((item, obs))
                    }
                }
            }
            var localUsed = Set<String>()
            for i in 0..<prints.count {
                let (a, fpA) = prints[i]
                if localUsed.contains(a.id) { continue }
                var cluster = [a]
                var minDist: Float = 1.0
                for j in (i + 1)..<prints.count {
                    let (b, fpB) = prints[j]
                    if localUsed.contains(b.id) { continue }
                    var dist: Float = 1.0
                    if (try? fpA.computeDistance(&dist, to: fpB)) != nil, dist <= 0.34 {
                        cluster.append(b)
                        minDist = min(minDist, dist)
                    }
                }
                if cluster.count > 1 {
                    cluster.sort { $0.effectiveSizeBytes > $1.effectiveSizeBytes }
                    for m in cluster { localUsed.insert(m.id) }
                    groups.append(
                        DuplicateGroupUI(
                            id: "vis_\(cluster[0].id)",
                            reason: "ml",
                            similarity: max(0.90, min(0.99, 1.0 - minDist * 0.25)),
                            items: cluster
                        )
                    )
                }
            }
        }

        return groups.sorted { g1, g2 in
            let s1 = g1.items.dropFirst().reduce(Int64(0)) { $0 + $1.effectiveSizeBytes }
            let s2 = g2.items.dropFirst().reduce(Int64(0)) { $0 + $1.effectiveSizeBytes }
            return s1 > s2
        }
    }
}
