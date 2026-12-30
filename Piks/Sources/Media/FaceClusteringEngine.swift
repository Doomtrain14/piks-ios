import Foundation
import UIKit
import Vision
import Observation
import PiksCore

public struct PersonCluster: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var cropPath: String
    public var mediaIds: [String]
    public var embedding: [Float]
    public let embeddingKind: String // "clip" (512-d) or "desc" (64-d)
    public var exemplars: [[Float]]
    public var upperEmbedding: [Float]
    public var customCover: Bool

    public var photoCount: Int { mediaIds.count }

    public init(
        id: String,
        name: String,
        cropPath: String,
        mediaIds: [String],
        embedding: [Float],
        embeddingKind: String = "clip",
        exemplars: [[Float]] = [],
        upperEmbedding: [Float] = [],
        customCover: Bool = false
    ) {
        self.id = id
        self.name = name
        self.cropPath = cropPath
        self.mediaIds = mediaIds
        self.embedding = embedding
        self.embeddingKind = embeddingKind
        self.exemplars = exemplars
        self.upperEmbedding = upperEmbedding
        self.customCover = customCover
    }

    enum CodingKeys: String, CodingKey {
        case id, name, cropPath, mediaIds, embedding, embeddingKind, exemplars, upperEmbedding, customCover
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        cropPath = try c.decode(String.self, forKey: .cropPath)
        mediaIds = try c.decodeIfPresent([String].self, forKey: .mediaIds) ?? []
        embedding = try c.decodeIfPresent([Float].self, forKey: .embedding) ?? []
        embeddingKind = try c.decodeIfPresent(String.self, forKey: .embeddingKind) ?? "clip"
        exemplars = try c.decodeIfPresent([[Float]].self, forKey: .exemplars) ?? []
        upperEmbedding = try c.decodeIfPresent([Float].self, forKey: .upperEmbedding) ?? []
        customCover = try c.decodeIfPresent(Bool.self, forKey: .customCover) ?? false
    }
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
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var scannedIds = Set<String>()
    @ObservationIgnored private var clusters: [PersonCluster] = []
    @ObservationIgnored private var scanTask: Task<Void, Never>? = nil

    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private let cropsDir: URL

    private struct GroupingThresholds {
        let clipFull: Float
        let descFull: Float
        let clipUpper: Float
        let descUpper: Float
        let clipMaskFloor: Float
        let descMaskFloor: Float
        let allowUpperMask: Bool
        let allowConsolidate: Bool
    }

    public init(
        api: PiksApiClient,
        prefetcher: MediaPrefetcher,
        smartSearch: SmartSearchEngine,
        settings: SettingsStore
    ) {
        self.api = api
        self.prefetcher = prefetcher
        self.smartSearch = smartSearch
        self.settings = settings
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

    /// Renames a person cluster. If another cluster already has the same name (case-insensitive),
    /// merges both clusters into one (combining photos + diverse face exemplars for masks/accessories)
    /// and returns the resulting merged cluster.
    @discardableResult
    public func renamePerson(id: String, name: String) -> PersonCluster? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: PersonCluster? = nil
        var cropToDelete: String? = nil

        lock.withLock {
            guard let idx = clusters.firstIndex(where: { $0.id == id }) else { return }
            let current = clusters[idx]
            let existingIdx: Int? = trimmed.isEmpty
                ? nil
                : clusters.firstIndex(where: { $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame })

            if let targetIdx = existingIdx {
                var target = clusters[targetIdx]
                var mergedMedia = target.mediaIds
                for mid in current.mediaIds where !mergedMedia.contains(mid) { mergedMedia.append(mid) }
                let sameKind = target.embeddingKind == current.embeddingKind
                let exA = target.exemplars.isEmpty ? [target.embedding] : target.exemplars
                let exB = current.exemplars.isEmpty ? [current.embedding] : current.exemplars
                target.name = trimmed
                target.mediaIds = mergedMedia
                target.exemplars = combineExemplars(exA, exB, sameKind: sameKind)
                if !target.customCover && current.customCover {
                    cropToDelete = target.cropPath
                    target.cropPath = current.cropPath
                    target.customCover = true
                } else if current.cropPath != target.cropPath {
                    cropToDelete = current.cropPath
                }
                if sameKind && target.embedding.count == current.embedding.count {
                    target.embedding = averageNormalized(target.embedding, current.embedding)
                }
                if !target.upperEmbedding.isEmpty && target.upperEmbedding.count == current.upperEmbedding.count {
                    target.upperEmbedding = averageNormalized(target.upperEmbedding, current.upperEmbedding)
                } else if target.upperEmbedding.isEmpty {
                    target.upperEmbedding = current.upperEmbedding
                }
                clusters[targetIdx] = target
                clusters.remove(at: idx)
                result = target
            } else {
                clusters[idx].name = trimmed
                result = clusters[idx]
            }
        }
        if let del = cropToDelete {
            try? FileManager.default.removeItem(atPath: del)
        }
        savePersistedStore()
        publishPeople()
        return result
    }

    /// Sets the user's chosen cover photo for a person from one of their photos.
    /// Automatically crops around the matching face (or center square fallback) and writes a
    /// fresh unique JPEG filename so UI previews in People and Search update immediately.
    @discardableResult
    public func setPersonCoverFromMedia(personId: String, item: MediaItem) async -> PersonCluster? {
        guard let thumb = await prefetcher.loadThumbnail(for: item, maxPixelSize: 1024),
              let cgImg = thumb.cgImage else {
            return nil
        }

        let targetSnapshot: PersonCluster? = lock.withLock {
            clusters.first(where: { $0.id == personId })
        }
        guard let target = targetSnapshot else { return nil }

        let boxes = detectFaceBoxes(cgImage: cgImg)
        let chosenCG: CGImage?
        if boxes.count == 1 {
            chosenCG = cropFace(cgImage: cgImg, normalizedBox: boxes[0])
        } else if boxes.count > 1 {
            let exList = target.exemplars.isEmpty ? [target.embedding] : target.exemplars
            var bestCrop: CGImage? = nil
            var bestScore: Float = -2
            for box in boxes.prefix(6) {
                guard let cImg = cropFace(cgImage: cgImg, normalizedBox: box) else { continue }
                let score: Float
                if target.embeddingKind == "clip", let vec = smartSearch.encodeFaceCropEmbedding(cgImage: cImg) {
                    score = exList.filter { $0.count == vec.count }.map { cosine(vec, $0) }.max() ?? -1
                } else {
                    let vec = computeFaceDescriptor(cgImage: cImg)
                    score = exList.filter { $0.count == vec.count }.map { cosine(vec, $0) }.max() ?? -1
                }
                if score > bestScore {
                    bestScore = score
                    bestCrop = cImg
                }
            }
            chosenCG = bestCrop ?? cropCenterSquare(cgImage: cgImg)
        } else {
            chosenCG = cropCenterSquare(cgImage: cgImg)
        }

        guard let finalCG = chosenCG,
              let jpg = UIImage(cgImage: finalCG).jpegData(compressionQuality: 0.88) else {
            return nil
        }

        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        let newURL = cropsDir.appendingPathComponent("cover_\(personId)_\(ts).jpg")
        guard (try? jpg.write(to: newURL, options: .atomic)) != nil else { return nil }

        var oldCropToDelete: String? = nil
        var updatedCluster: PersonCluster? = nil
        lock.withLock {
            if let idx = clusters.firstIndex(where: { $0.id == personId }) {
                let oldPath = clusters[idx].cropPath
                if oldPath != newURL.path { oldCropToDelete = oldPath }
                clusters[idx].cropPath = newURL.path
                clusters[idx].customCover = true
                updatedCluster = clusters[idx]
            }
        }
        if let del = oldCropToDelete {
            try? FileManager.default.removeItem(atPath: del)
        }
        savePersistedStore()
        publishPeople()
        return updatedCluster
    }

    private func cropCenterSquare(cgImage: CGImage) -> CGImage? {
        let side = min(cgImage.width, cgImage.height)
        let rect = CGRect(
            x: (cgImage.width - side) / 2,
            y: (cgImage.height - side) / 2,
            width: side,
            height: side
        )
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        let target = CGSize(width: 160, height: 160)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: target))
        }.cgImage
    }

    private func resolveThresholds() -> GroupingThresholds {
        let strictness = settings.faceGroupingStrictness
        let matchAccessories = settings.faceMatchAccessories
        switch strictness {
        case .strict:
            return GroupingThresholds(
                clipFull: 0.84,
                descFull: 0.91,
                clipUpper: 0.87,
                descUpper: 0.93,
                clipMaskFloor: 0.75,
                descMaskFloor: 0.83,
                allowUpperMask: matchAccessories,
                allowConsolidate: false
            )
        case .balanced:
            return GroupingThresholds(
                clipFull: 0.78,
                descFull: 0.88,
                clipUpper: 0.83,
                descUpper: 0.90,
                clipMaskFloor: 0.70,
                descMaskFloor: 0.79,
                allowUpperMask: matchAccessories,
                allowConsolidate: false
            )
        case .relaxed:
            return GroupingThresholds(
                clipFull: 0.72,
                descFull: 0.83,
                clipUpper: 0.77,
                descUpper: 0.86,
                clipMaskFloor: 0.62,
                descMaskFloor: 0.72,
                allowUpperMask: true,
                allowConsolidate: true
            )
        }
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
            let thresholds = self.resolveThresholds()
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
                        // Upper-face crop (top 58%: eyes, brows, forehead, hair) stays consistent under face masks
                        let upperRect = CGRect(
                            x: 0,
                            y: 0,
                            width: cropCG.width,
                            height: max(16, Int(Double(cropCG.height) * 0.58))
                        )
                        let upperVec: [Float]
                        if let upperCG = cropCG.cropping(to: upperRect) {
                            upperVec = (kind == "clip" ? self.smartSearch.encodeFaceCropEmbedding(cgImage: upperCG) : nil)
                                ?? self.computeFaceDescriptor(cgImage: upperCG)
                        } else {
                            upperVec = []
                        }
                        self.assignFace(
                            mediaId: item.id,
                            faceIdx: fIdx,
                            cropCG: cropCG,
                            vec: vec,
                            upperVec: upperVec,
                            kind: kind,
                            thresholds: thresholds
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
            if thresholds.allowConsolidate {
                self.consolidateSimilarClusters(thresholds: thresholds)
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
        upperVec: [Float],
        kind: String,
        thresholds: GroupingThresholds
    ) {
        let fullThresh: Float = (kind == "clip") ? thresholds.clipFull : thresholds.descFull
        let upperThresh: Float = (kind == "clip") ? thresholds.clipUpper : thresholds.descUpper
        let maskFloor: Float = (kind == "clip") ? thresholds.clipMaskFloor : thresholds.descMaskFloor

        var matched = false
        lock.withLock {
            var bestIdx = -1
            var bestScore: Float = -1
            for i in clusters.indices {
                let c = clusters[i]
                guard c.embeddingKind == kind, c.embedding.count == vec.count else { continue }
                let exList = c.exemplars.isEmpty ? [c.embedding] : c.exemplars
                var maxFull = cosine(vec, c.embedding)
                for ex in exList where ex.count == vec.count {
                    maxFull = max(maxFull, cosine(vec, ex))
                }
                let upperSim: Float = (thresholds.allowUpperMask && !upperVec.isEmpty && c.upperEmbedding.count == upperVec.count)
                    ? cosine(upperVec, c.upperEmbedding)
                    : 0
                let isMatch = maxFull >= fullThresh || (thresholds.allowUpperMask && upperSim >= upperThresh && maxFull >= maskFloor)
                let combined = max(maxFull, upperSim * 0.96)
                if isMatch && combined > bestScore {
                    bestScore = combined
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
                var nextEx = ex.exemplars.isEmpty ? [ex.embedding] : ex.exemplars
                if nextEx.count < 6 && nextEx.allSatisfy({ $0.count == vec.count && cosine(vec, $0) < 0.90 }) {
                    nextEx.append(vec)
                }
                ex.exemplars = nextEx
                if !upperVec.isEmpty && ex.upperEmbedding.count == upperVec.count {
                    ex.upperEmbedding = averageNormalized(ex.upperEmbedding, upperVec)
                } else if ex.upperEmbedding.isEmpty {
                    ex.upperEmbedding = upperVec
                }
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
                        embeddingKind: kind,
                        exemplars: [vec],
                        upperEmbedding: upperVec
                    )
                )
            }
        }
    }

    private func consolidateSimilarClusters(thresholds: GroupingThresholds) {
        lock.withLock {
            var changed = true
            var passes = 0
            while changed && passes < 4 {
                changed = false
                passes += 1
                outer: for i in clusters.indices {
                    for j in (i + 1)..<clusters.count {
                        let a = clusters[i]
                        let b = clusters[j]
                        guard a.embeddingKind == b.embeddingKind, a.embedding.count == b.embedding.count else { continue }
                        if !a.name.isEmpty && !b.name.isEmpty && a.name.caseInsensitiveCompare(b.name) != .orderedSame {
                            continue
                        }
                        let thresh: Float = (a.embeddingKind == "clip") ? (thresholds.clipFull + 0.02) : (thresholds.descFull + 0.02)
                        let exA = a.exemplars.isEmpty ? [a.embedding] : a.exemplars
                        let exB = b.exemplars.isEmpty ? [b.embedding] : b.exemplars
                        var maxSim: Float = 0
                        for va in exA {
                            for vb in exB where va.count == vb.count {
                                maxSim = max(maxSim, cosine(va, vb))
                            }
                        }
                        let upperSim: Float = (thresholds.allowUpperMask && !a.upperEmbedding.isEmpty && a.upperEmbedding.count == b.upperEmbedding.count)
                            ? cosine(a.upperEmbedding, b.upperEmbedding)
                            : 0
                        let upperThresh: Float = (a.embeddingKind == "clip") ? (thresholds.clipUpper + 0.03) : (thresholds.descUpper + 0.03)
                        let maskFloor: Float = (a.embeddingKind == "clip") ? (thresholds.clipMaskFloor + 0.03) : (thresholds.descMaskFloor + 0.03)
                        if maxSim >= thresh || (thresholds.allowUpperMask && upperSim >= upperThresh && maxSim >= maskFloor) {
                            let keepA = a.mediaIds.count >= b.mediaIds.count || (!a.name.isEmpty && b.name.isEmpty)
                            var primary = keepA ? a : b
                            let secondary = keepA ? b : a
                            if primary.name.isEmpty { primary.name = secondary.name }
                            for mid in secondary.mediaIds where !primary.mediaIds.contains(mid) {
                                primary.mediaIds.append(mid)
                            }
                            primary.embedding = averageNormalized(primary.embedding, secondary.embedding)
                            primary.exemplars = combineExemplars(exA, exB, sameKind: true)
                            if !primary.upperEmbedding.isEmpty && primary.upperEmbedding.count == secondary.upperEmbedding.count {
                                primary.upperEmbedding = averageNormalized(primary.upperEmbedding, secondary.upperEmbedding)
                            } else if primary.upperEmbedding.isEmpty {
                                primary.upperEmbedding = secondary.upperEmbedding
                            }
                            clusters[i] = primary
                            clusters.remove(at: j)
                            changed = true
                            break outer
                        }
                    }
                }
            }
        }
    }

    private func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0
        for i in 0..<min(a.count, b.count) { dot += a[i] * b[i] }
        return dot
    }

    private func averageNormalized(_ a: [Float], _ b: [Float]) -> [Float] {
        let count = min(a.count, b.count)
        var out = [Float](repeating: 0, count: count)
        var sumSq: Float = 0
        for i in 0..<count {
            let v = (a[i] + b[i]) * 0.5
            out[i] = v
            sumSq += v * v
        }
        let inv = sumSq > 1e-6 ? 1.0 / sqrt(sumSq) : 0
        for i in 0..<count { out[i] *= inv }
        return out
    }

    private func combineExemplars(_ a: [[Float]], _ b: [[Float]], sameKind: Bool) -> [[Float]] {
        if !sameKind { return Array(a.prefix(6)) }
        var out = Array(a.prefix(6))
        for v in b {
            if out.count >= 6 { break }
            if out.allSatisfy({ $0.count == v.count && cosine($0, v) < 0.90 }) {
                out.append(v)
            }
        }
        return out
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
