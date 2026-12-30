import Foundation
import CoreML
import Vision
import UIKit
import CoreImage
import CoreVideo
import Network
import Observation
import PiksCore

public enum SmartSearchModelState: Equatable, Sendable {
    case notDownloaded
    case downloading(progress: Double, stage: String)
    case compiling
    case ready
    case failed(String)
}

public struct SmartSearchHit: Equatable, Sendable {
    public let mediaId: String
    public let score: Float
    public let matchedOcr: Bool
}

/// On-device uncensored Smart Search engine powered by Apple CoreML MobileCLIP-S0
/// (1.5ms/photo on Apple Neural Engine) + Apple Vision offline OCR + zero-knowledge
/// AES-256-GCM cross-device encrypted embedding sync (`SearchKey = HKDF(MK, "piks-search-index-v1")`).
@Observable
public final class SmartSearchEngine: @unchecked Sendable {
    // Bumped to v2 so stale v0.1.41 embeddings are automatically upgraded with clean 32ARGB multi-crop vectors + QR detection
    public static let modelId = "mobileclip-s0-v2"
    public static let ocrOnlyModelId = "ocr-only-v1"

    private static let hfCoreMLBase = "https://huggingface.co/apple/coreml-mobileclip/resolve/main"
    private static let hfTokenizerURL = "https://huggingface.co/Xenova/mobileclip_s0/resolve/main/tokenizer.json"

    private static let downloadSpecs: [(remote: String, relativePath: String, approxBytes: Int64)] = [
        ("\(hfCoreMLBase)/mobileclip_s0_image.mlpackage/Manifest.json", "mobileclip_s0_image.mlpackage/Manifest.json", 1_000),
        ("\(hfCoreMLBase)/mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/model.mlmodel", "mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/model.mlmodel", 155_000),
        ("\(hfCoreMLBase)/mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 23_830_000),
        ("\(hfCoreMLBase)/mobileclip_s0_text.mlpackage/Manifest.json", "mobileclip_s0_text.mlpackage/Manifest.json", 1_000),
        ("\(hfCoreMLBase)/mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/model.mlmodel", "mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/model.mlmodel", 60_000),
        ("\(hfCoreMLBase)/mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/weights/weight.bin", 89_000_000),
        (hfTokenizerURL, "tokenizer.json", 2_330_000),
    ]

    public var modelState: SmartSearchModelState = .notDownloaded
    public var indexedCount: Int = 0
    public var vectorIndexedCount: Int = 0
    public var indexSizeBytes: Int64 = 0
    public var indexingActive: Bool = false
    public var indexingTotal: Int = 0
    public var indexingCompleted: Int = 0
    public var lastError: String? = nil
    public var lastQuerySummary: String? = nil

    @ObservationIgnored public var onModelReady: (@Sendable () -> Void)? = nil

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let vault: VaultManager
    @ObservationIgnored private let db: PiksDatabase
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let prefetcher: MediaPrefetcher
    @ObservationIgnored private let diagnostics: DiagnosticLogger?
    @ObservationIgnored private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    @ObservationIgnored private let modelDir: URL
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var imageModel: MLModel? = nil
    @ObservationIgnored private var textModel: MLModel? = nil
    @ObservationIgnored private var tokenizer: ClipBpeTokenizer? = nil
    @ObservationIgnored private var downloadTask: Task<Void, Never>? = nil
    @ObservationIgnored private var indexingTask: Task<Void, Never>? = nil
    @ObservationIgnored private var cachedEntries: [LocalSearchIndexEntity]? = nil
    @ObservationIgnored private var humanFaceProtoVecs: (pos: [[Float]], neg: [[Float]])? = nil

    public init(
        api: PiksApiClient,
        vault: VaultManager,
        db: PiksDatabase,
        settings: SettingsStore,
        prefetcher: MediaPrefetcher,
        diagnostics: DiagnosticLogger? = nil
    ) {
        self.api = api
        self.vault = vault
        self.db = db
        self.settings = settings
        self.prefetcher = prefetcher
        self.diagnostics = diagnostics
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.modelDir = appSupport.appendingPathComponent("Piks/SmartSearch/mobileclip-s0", isDirectory: true)
        self.indexedCount = db.getSearchIndexCount()
        self.vectorIndexedCount = db.getVectorIndexedCount(forModelId: Self.modelId)
        self.indexSizeBytes = db.getSearchIndexSizeBytes()
        if areCompiledModelsPresent() {
            self.modelState = .ready
        }
    }

    public func refreshIndexStats() {
        let count = db.getSearchIndexCount()
        let vec = db.getVectorIndexedCount(forModelId: Self.modelId)
        let bytes = db.getSearchIndexSizeBytes()
        Task { @MainActor in
            self.indexedCount = count
            self.vectorIndexedCount = vec
            self.indexSizeBytes = bytes
        }
    }

    public func enforceIndexStorageLimit() {
        let capMb = settings.maxSearchIndexSizeMb
        let maxBytes = Int64(capMb) * 1024 * 1024
        if maxBytes > 0 {
            let removed = db.trimSearchIndexToMaxBytes(maxBytes)
            if removed > 0 {
                lock.withLock { cachedEntries = nil }
            }
        }
        refreshIndexStats()
    }

    private var compiledImageURL: URL { modelDir.appendingPathComponent("mobileclip_s0_image.mlmodelc", isDirectory: true) }
    private var compiledTextURL: URL { modelDir.appendingPathComponent("mobileclip_s0_text.mlmodelc", isDirectory: true) }
    private var tokenizerURL: URL { modelDir.appendingPathComponent("tokenizer.json") }

    public func areCompiledModelsPresent() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: compiledImageURL.path)
            && fm.fileExists(atPath: compiledTextURL.path)
            && fm.fileExists(atPath: tokenizerURL.path)
    }

    public func modelDiskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: modelDir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    public func startModelDownloadIfNeeded(forceOnCellular: Bool = false) {
        if areCompiledModelsPresent() {
            Task { @MainActor in self.modelState = .ready }
            return
        }
        let alreadyRunning = lock.withLock { downloadTask != nil }
        if alreadyRunning { return }

        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.lock.withLock { self.downloadTask = nil } }
            await self.downloadAndCompileModels(forceOnCellular: forceOnCellular)
        }
        lock.withLock { downloadTask = task }
    }

    private func downloadAndCompileModels(forceOnCellular: Bool) async {
        if settings.smartSearchWifiOnly && !forceOnCellular {
            let onWifi = await checkIsOnWifi()
            if !onWifi {
                await MainActor.run {
                    self.modelState = .failed("Waiting for Wi-Fi (or disable Wi-Fi only)")
                }
                return
            }
        }

        let fm = FileManager.default
        let totalApprox = Self.downloadSpecs.reduce(Int64(0)) { $0 + $1.approxBytes }
        var downloadedSoFar: Int64 = 0

        do {
            try fm.createDirectory(at: modelDir, withIntermediateDirectories: true)
            let session = URLSession(configuration: .default)

            for (idx, spec) in Self.downloadSpecs.enumerated() {
                if Task.isCancelled { return }
                let destURL = modelDir.appendingPathComponent(spec.relativePath)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                if fm.fileExists(atPath: destURL.path),
                   let attrs = try? fm.attributesOfItem(atPath: destURL.path),
                   let sz = attrs[.size] as? Int64, sz > 200 {
                    downloadedSoFar += spec.approxBytes
                    let p = min(0.92, Double(downloadedSoFar) / Double(max(1, totalApprox)))
                    await MainActor.run {
                        self.modelState = .downloading(progress: p, stage: "Downloading model (\(idx + 1)/\(Self.downloadSpecs.count))…")
                    }
                    continue
                }

                guard let url = URL(string: spec.remote) else { continue }
                await MainActor.run {
                    let p = min(0.92, Double(downloadedSoFar) / Double(max(1, totalApprox)))
                    self.modelState = .downloading(progress: p, stage: "Downloading model (\(idx + 1)/\(Self.downloadSpecs.count))…")
                }

                let (tempFile, response) = try await session.download(from: url)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(domain: "SmartSearch", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "Model download failed (HTTP \(http.statusCode))",
                    ])
                }
                if fm.fileExists(atPath: destURL.path) { try? fm.removeItem(at: destURL) }
                try fm.moveItem(at: tempFile, to: destURL)
                downloadedSoFar += spec.approxBytes
            }

            await MainActor.run { self.modelState = .compiling }

            let imgPkg = modelDir.appendingPathComponent("mobileclip_s0_image.mlpackage", isDirectory: true)
            let txtPkg = modelDir.appendingPathComponent("mobileclip_s0_text.mlpackage", isDirectory: true)

            let compiledImgTmp = try await MLModel.compileModel(at: imgPkg)
            if fm.fileExists(atPath: compiledImageURL.path) { try? fm.removeItem(at: compiledImageURL) }
            try fm.moveItem(at: compiledImgTmp, to: compiledImageURL)

            let compiledTxtTmp = try await MLModel.compileModel(at: txtPkg)
            if fm.fileExists(atPath: compiledTextURL.path) { try? fm.removeItem(at: compiledTextURL) }
            try fm.moveItem(at: compiledTxtTmp, to: compiledTextURL)

            // Clean up raw .mlpackage weights once .mlmodelc is compiled to halve disk usage!
            try? fm.removeItem(at: imgPkg)
            try? fm.removeItem(at: txtPkg)

            await MainActor.run {
                self.lastError = nil
                self.modelState = .ready
            }
            diagnostics?.log("SmartSearch", "CoreML MobileCLIP-S0 compiled and ready")
            onModelReady?()
        } catch {
            diagnostics?.log("SmartSearch", "Model download/compile failed: \(error.localizedDescription)")
            await MainActor.run {
                self.lastError = error.localizedDescription
                self.modelState = .failed(error.localizedDescription)
            }
        }
    }

    private func ensureModelsLoaded() throws -> (MLModel, MLModel, ClipBpeTokenizer) {
        if let existing = lock.withLock({ () -> (MLModel, MLModel, ClipBpeTokenizer)? in
            if let im = imageModel, let tm = textModel, let tok = tokenizer { return (im, tm, tok) }
            return nil
        }) {
            return existing
        }
        guard areCompiledModelsPresent() else {
            throw NSError(domain: "SmartSearch", code: 2, userInfo: [NSLocalizedDescriptionKey: "Smart Search model is not downloaded yet"])
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all // Apple Neural Engine + GPU + CPU
        let im = try MLModel(contentsOf: compiledImageURL, configuration: config)
        let tm = try MLModel(contentsOf: compiledTextURL, configuration: config)
        let tok = try ClipBpeTokenizer(tokenizerJsonURL: tokenizerURL)
        lock.withLock {
            self.imageModel = im
            self.textModel = tm
            self.tokenizer = tok
        }
        return (im, tm, tok)
    }

    // MARK: - Indexing (MobileCLIP-S0 Vision + Apple Vision OCR + Encrypted Server Sync)

    public func indexLibrary(items: [MediaItem]) {
        guard settings.smartSearchEnabled, !items.isEmpty else { return }
        let alreadyIndexing = lock.withLock { indexingTask != nil }
        if alreadyIndexing { return }

        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.lock.withLock { self.indexingTask = nil }
                Task { @MainActor in self.indexingActive = false }
            }
            await self.syncEncryptedIndexFromServer()

            let useClip = self.areCompiledModelsPresent()
            let alreadyIndexed = self.db.getIndexedMediaIds(forModelId: Self.modelId)
            // Index BOTH photos and videos (using video poster thumbnails — zero full-video download!)
            let pending = items.filter { !alreadyIndexed.contains($0.id) }
            guard !pending.isEmpty else {
                self.enforceIndexStorageLimit()
                await self.pushUnsyncedEntriesToServer()
                return
            }

            await MainActor.run {
                self.indexingActive = true
                self.indexingTotal = pending.count
                self.indexingCompleted = 0
            }

            var loadedImageModel: MLModel? = nil
            if useClip {
                do {
                    loadedImageModel = try self.ensureModelsLoaded().0
                } catch {
                    self.diagnostics?.log("SmartSearch", "Failed loading CoreML models: \(error.localizedDescription)")
                    await MainActor.run { self.lastError = "Model load failed: \(error.localizedDescription)" }
                }
            }

            let iso = ISO8601DateFormatter()
            var completed = 0
            var loggedEncodeError = false
            for item in pending {
                if Task.isCancelled || !self.settings.smartSearchEnabled { break }
                if item.isEncrypted && !self.vault.isUnlocked() { break }

                // Decode at full available thumbnail resolution (no artificial 384px shrink!) so small QR codes & text stay sharp
                if let thumbImg = await self.prefetcher.loadThumbnail(for: item, maxPixelSize: 1024),
                   let cgImg = thumbImg.cgImage {
                    var vecData: Data? = nil
                    if let im = loadedImageModel {
                        do {
                            vecData = try self.encodeImage(cgImage: cgImg, model: im)
                        } catch {
                            if !loggedEncodeError {
                                loggedEncodeError = true
                                self.diagnostics?.log("SmartSearch", "Image encode failed: \(error.localizedDescription)")
                                await MainActor.run { self.lastError = "Encode failed: \(error.localizedDescription)" }
                            }
                        }
                    }
                    let ocr = self.extractOcrAndBarcodeText(cgImage: cgImg)
                    // Never tag an entry with mobileclip-s0-v1 unless a valid 512-byte vector was produced!
                    let actualModelId = (vecData != nil && vecData?.count == 512) ? Self.modelId : Self.ocrOnlyModelId
                    let entry = LocalSearchIndexEntity(
                        mediaId: item.id,
                        modelId: actualModelId,
                        embeddingInt8: vecData,
                        ocrText: ocr,
                        updatedAt: iso.string(from: Date()),
                        syncedToServer: false
                    )
                    self.db.upsertSearchIndex(entry)
                    self.lock.withLock { self.cachedEntries = nil }
                }

                completed += 1
                let countNow = self.db.getSearchIndexCount()
                let vecNow = self.db.getVectorIndexedCount(forModelId: Self.modelId)
                let sizeNow = self.db.getSearchIndexSizeBytes()
                let doneNow = completed
                await MainActor.run {
                    self.indexingCompleted = doneNow
                    self.indexedCount = countNow
                    self.vectorIndexedCount = vecNow
                    self.indexSizeBytes = sizeNow
                }

                if completed % 25 == 0 {
                    self.enforceIndexStorageLimit()
                    await self.pushUnsyncedEntriesToServer()
                }
            }
            self.enforceIndexStorageLimit()
            await self.pushUnsyncedEntriesToServer()
        }
        lock.withLock { indexingTask = task }
    }

    public func stopIndexing() {
        let t = lock.withLock { () -> Task<Void, Never>? in
            let cur = indexingTask
            indexingTask = nil
            return cur
        }
        t?.cancel()
    }

    // MARK: - Cross-Device Zero-Knowledge Encrypted Search Index Sync

    public func syncEncryptedIndexFromServer() async {
        guard settings.smartSearchEnabled, let mk = vault.getMasterKeyCopy() else { return }
        var mkCopy = mk
        defer { mkCopy.zeroOut() }
        var searchKey = PiksCryptoEngine.deriveSearchSubkey(masterKey: mkCopy)
        defer { searchKey.zeroOut() }

        var cursor = settings.smartSearchLastSyncIso
        var pages = 0
        while pages < 10 {
            pages += 1
            guard let resp = try? await api.getSearchIndex(since: cursor.isEmpty ? nil : cursor, limit: 500) else {
                break
            }
            if resp.entries.isEmpty {
                settings.setSmartSearchLastSyncIso(resp.serverTime)
                break
            }
            for enc in resp.entries {
                guard let dec = try? PiksCryptoEngine.decryptSearchPayload(
                    searchKey: searchKey,
                    encryptedBlobB64: enc.encryptedBlobB64,
                    ivB64: enc.ivB64
                ) else { continue }
                let vecData = dec.vecB64.flatMap { try? PiksCryptoEngine.fromBase64($0) }
                db.upsertSearchIndex(LocalSearchIndexEntity(
                    mediaId: enc.mediaId,
                    modelId: dec.model,
                    embeddingInt8: vecData,
                    ocrText: dec.ocr ?? "",
                    updatedAt: enc.updatedAt,
                    syncedToServer: true
                ))
                cursor = enc.updatedAt
            }
            lock.withLock { cachedEntries = nil }
            enforceIndexStorageLimit()
            settings.setSmartSearchLastSyncIso(resp.hasMore ? cursor : resp.serverTime)
            if !resp.hasMore { break }
        }
    }

    public func pushUnsyncedEntriesToServer() async {
        guard settings.smartSearchEnabled, let mk = vault.getMasterKeyCopy() else { return }
        var mkCopy = mk
        defer { mkCopy.zeroOut() }
        var searchKey = PiksCryptoEngine.deriveSearchSubkey(masterKey: mkCopy)
        defer { searchKey.zeroOut() }

        while true {
            let batch = db.getUnsyncedSearchIndexEntries(limit: 50)
            guard !batch.isEmpty else { break }
            var encrypted: [EncryptedSearchIndexEntry] = []
            encrypted.reserveCapacity(batch.count)
            for row in batch {
                let payload = DecryptedSearchPayload(
                    v: 1,
                    model: row.modelId,
                    vecB64: row.embeddingInt8.map { PiksCryptoEngine.toBase64($0) },
                    ocr: row.ocrText.isEmpty ? nil : row.ocrText
                )
                guard let (blob, iv) = try? PiksCryptoEngine.encryptSearchPayload(searchKey: searchKey, payload: payload) else {
                    continue
                }
                encrypted.append(EncryptedSearchIndexEntry(
                    mediaId: row.mediaId,
                    modelId: row.modelId,
                    encryptedBlobB64: blob,
                    ivB64: iv,
                    updatedAt: row.updatedAt
                ))
            }
            guard !encrypted.isEmpty else { break }
            do {
                _ = try await api.putSearchIndexBatch(entries: encrypted)
                db.markSearchIndexSynced(mediaIds: batch.map(\.mediaId))
            } catch {
                break
            }
        }
    }

    // MARK: - Search (Uncensored Cosine Similarity + On-Device OCR)

    public func search(query: String, limit: Int = 80) async -> [SmartSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.smartSearchEnabled, !trimmed.isEmpty else { return [] }

        let entries: [LocalSearchIndexEntity] = lock.withLock {
            if let c = cachedEntries { return c }
            let loaded = db.getAllSearchIndexEntries()
            cachedEntries = loaded
            return loaded
        }
        guard !entries.isEmpty else { return [] }

        let queryUnit: [Float]? = {
            guard areCompiledModelsPresent() else { return nil }
            do {
                let (_, tm, tok) = try ensureModelsLoaded()
                return try encodeEnsembledText(query: trimmed, model: tm, tokenizer: tok)
            } catch {
                diagnostics?.log("SmartSearch", "Text query encode failed: \(error.localizedDescription)")
                Task { @MainActor in self.lastError = "Search encode failed: \(error.localizedDescription)" }
                return nil
            }
        }()

        let lowerQuery = trimmed.lowercased()
        let queryWords = lowerQuery.split(separator: " ").map(String.init).filter { $0.count >= 2 }

        var allVisualScores: [(mediaId: String, sim: Float)] = []
        var ocrScores: [String: Float] = [:]

        for entry in entries {
            if let qVec = queryUnit, let emb = entry.embeddingInt8, emb.count == 512 {
                let sim = PiksCryptoEngine.cosineSimilarityInt8(queryUnit: qVec, quantizedInt8: emb)
                allVisualScores.append((entry.mediaId, sim))
            }

            if !entry.ocrText.isEmpty {
                let lowerOcr = entry.ocrText.lowercased()
                if lowerOcr.contains(lowerQuery) {
                    ocrScores[entry.mediaId] = 0.80
                } else if !queryWords.isEmpty && queryWords.allSatisfy({ lowerOcr.contains($0) }) {
                    ocrScores[entry.mediaId] = 0.60
                }
            }
        }

        // Primary high-confidence visual cutoff + adaptive z-score fallback for subjective/adjective/adult queries
        // (e.g. "sexy", "bikini", "lingerie", "cozy") whose raw MobileCLIP-S0 cosine peaks below 0.175.
        let topVisual = allVisualScores.map(\.sim).max() ?? 0
        var scoreById: [String: (score: Float, matchedOcr: Bool)] = [:]
        if topVisual >= 0.175 {
            let adaptiveFloor = max(Float(0.175), topVisual - 0.10)
            for (mid, sim) in allVisualScores where sim >= adaptiveFloor {
                scoreById[mid] = (sim, false)
            }
        } else if topVisual >= 0.10 && allVisualScores.count >= 5 {
            let countF = Float(allVisualScores.count)
            let mean = allVisualScores.reduce(Float(0)) { $0 + $1.sim } / countF
            let variance = allVisualScores.reduce(Float(0)) { $0 + ($1.sim - mean) * ($1.sim - mean) } / countF
            let std = max(sqrt(variance), 0.012)
            let zFloor = max(Float(0.10), min(topVisual - 0.004, max(mean + 1.8 * std, topVisual - 0.045)))
            let relativeMatches = allVisualScores
                .filter { $0.sim >= zFloor }
                .sorted { $0.sim > $1.sim }
                .prefix(25)
            for (mid, sim) in relativeMatches {
                scoreById[mid] = (sim, false)
            }
        }
        for (mid, ocrBoost) in ocrScores {
            let cur = scoreById[mid]?.score ?? 0
            scoreById[mid] = (max(cur, 0.25) + ocrBoost, true)
        }

        let hits = scoreById
            .map { SmartSearchHit(mediaId: $0.key, score: $0.value.score, matchedOcr: $0.value.matchedOcr) }
            .sorted { $0.score > $1.score }
        let summary = "'\(trimmed)' → \(hits.count) hits (top \(String(format: "%.2f", topVisual)), \(allVisualScores.count) vectors)"
        diagnostics?.log("SmartSearch", "Query \(summary)")
        Task { @MainActor in self.lastQuerySummary = summary }
        return Array(hits.prefix(limit))
    }

    public func clearLocalIndexOnly() {
        stopIndexing()
        lock.withLock { cachedEntries = nil }
        db.clearSearchIndex()
        settings.setSmartSearchLastSyncIso("")
        refreshIndexStats()
    }

    public func deleteModelAndIndex(alsoClearServer: Bool = true) async {
        stopIndexing()
        let dl = lock.withLock { () -> Task<Void, Never>? in
            let t = downloadTask
            downloadTask = nil
            imageModel = nil
            textModel = nil
            tokenizer = nil
            cachedEntries = nil
            humanFaceProtoVecs = nil
            return t
        }
        dl?.cancel()
        try? FileManager.default.removeItem(at: modelDir)
        db.clearSearchIndex()
        settings.setSmartSearchLastSyncIso("")
        if alsoClearServer {
            try? await api.deleteSearchIndex()
        }
        await MainActor.run {
            self.indexedCount = 0
            self.vectorIndexedCount = 0
            self.indexSizeBytes = 0
            self.indexingActive = false
            self.indexingCompleted = 0
            self.indexingTotal = 0
            self.lastError = nil
            self.modelState = .notDownloaded
        }
    }

    // MARK: - Public Helpers for People (Face Clustering) & ML Duplicate Detection

    /// Zero-shot on-device MobileCLIP-S0 verifier that distinguishes real human photographs
    /// from plastic action figures, collectible figurines, dolls, statues, mannequins, and cartoons.
    /// Returns true when MobileCLIP is not downloaded (letting Vision quality/landmark checks decide).
    public func isRealHumanFace(faceVec: [Float], contextCGImage: CGImage) -> Bool {
        guard areCompiledModelsPresent(), faceVec.count == 512 else { return true }
        guard let protos = getOrComputeHumanFacePrototypes() else { return true }
        let ctxVec = encodeFaceCropEmbedding(cgImage: contextCGImage) ?? faceVec

        func maxDot(_ v: [Float], _ list: [[Float]]) -> Float {
            var best: Float = -1
            for p in list where p.count == 512 {
                var d: Float = 0
                for i in 0..<512 { d += v[i] * p[i] }
                if d > best { best = d }
            }
            return best
        }

        let posFace = maxDot(faceVec, protos.pos)
        let negFace = maxDot(faceVec, protos.neg)
        let posCtx = maxDot(ctxVec, protos.pos)
        let negCtx = maxDot(ctxVec, protos.neg)

        let humanScore = 0.45 * posFace + 0.55 * posCtx
        let nonHumanScore = 0.45 * negFace + 0.55 * negCtx

        if nonHumanScore > humanScore { return false }
        if negCtx > posCtx + 0.012 { return false }
        return true
    }

    private func getOrComputeHumanFacePrototypes() -> (pos: [[Float]], neg: [[Float]])? {
        if let cached = lock.withLock({ humanFaceProtoVecs }) { return cached }
        guard let (_, tm, tok) = try? ensureModelsLoaded() else { return nil }
        let posPrompts = [
            "a real photograph of a human person",
            "a candid photo of a real person's face",
            "a real human portrait photograph",
        ]
        let negPrompts = [
            "a plastic action figure toy",
            "a collectible anime figurine or doll",
            "a statue sculpture or mannequin",
            "a cartoon drawing anime illustration or poster",
            "a stuffed toy plush doll or pet animal",
        ]
        let pos = posPrompts.compactMap { try? encodeSingleText(query: $0, model: tm, tokenizer: tok) }.filter { $0.count == 512 }
        let neg = negPrompts.compactMap { try? encodeSingleText(query: $0, model: tm, tokenizer: tok) }.filter { $0.count == 512 }
        guard !pos.isEmpty, !neg.isEmpty else { return nil }
        let pair = (pos: pos, neg: neg)
        lock.withLock { humanFaceProtoVecs = pair }
        return pair
    }

    /// Encodes a cropped face CGImage with MobileCLIP-S0 if compiled models are on device.
    public func encodeFaceCropEmbedding(cgImage: CGImage) -> [Float]? {
        guard areCompiledModelsPresent() else { return nil }
        guard let model = try? ensureModelsLoaded().0 else { return nil }
        let inputName = model.modelDescription.inputDescriptionsByName.keys.first(where: { $0 == "image" })
            ?? model.modelDescription.inputDescriptionsByName.keys.first
            ?? "image"
        guard let pb = try? makeRenderedARGBPixelBuffer(cgImage: cgImage, size: 256, aspectFit: false),
              let provider = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: pb)]),
              let out = try? model.prediction(from: provider) else {
            return nil
        }
        let arr = out.featureValue(for: "final_emb_1")?.multiArrayValue
            ?? out.featureNames.compactMap { out.featureValue(for: $0)?.multiArrayValue }.first
        guard let arr else { return nil }
        let raw = extractFloatArray(arr)
        guard raw.count == 512 else { return nil }
        var sumSq: Float = 0
        for v in raw { sumSq += v * v }
        let norm = max(sqrt(sumSq), 1e-8)
        return raw.map { $0 / norm }
    }

    /// Finds visually near-duplicate photo pairs from local MobileCLIP-S0 int8 embeddings.
    public func findMlDuplicatePairs(minCosine: Float = 0.945) -> [(String, String, Float)] {
        let entries: [LocalSearchIndexEntity] = lock.withLock {
            if let c = cachedEntries { return c }
            let loaded = db.getAllSearchIndexEntries()
            cachedEntries = loaded
            return loaded
        }.filter { $0.modelId == Self.modelId && $0.embeddingInt8?.count == 512 }

        guard entries.count >= 2 else { return [] }
        let vecs: [(String, [Float])] = entries.compactMap { entry in
            guard let data = entry.embeddingInt8, data.count == 512 else { return nil }
            var f = [Float](repeating: 0, count: 512)
            var sumSq: Float = 0
            data.withUnsafeBytes { raw in
                let ptr = raw.bindMemory(to: Int8.self)
                for i in 0..<512 {
                    let v = Float(ptr[i])
                    f[i] = v
                    sumSq += v * v
                }
            }
            let inv = sumSq > 1e-6 ? 1.0 / sqrt(sumSq) : 0
            for i in 0..<512 { f[i] *= inv }
            return (entry.mediaId, f)
        }

        var pairs: [(String, String, Float)] = []
        for i in 0..<vecs.count {
            let (idA, vecA) = vecs[i]
            for j in (i + 1)..<vecs.count {
                let (idB, vecB) = vecs[j]
                var dot: Float = 0
                for k in 0..<512 { dot += vecA[k] * vecB[k] }
                if dot >= minCosine {
                    pairs.append((idA, idB, min(1.0, dot)))
                    if pairs.count >= 200 { return pairs }
                }
            }
        }
        return pairs
    }

    // MARK: - CoreML Inference & Vision OCR/Barcode Helpers

    /// Multi-crop CLIP image encoder matching Apple's official `MobileCLIPExplore` `32ARGB` pipeline:
    /// encodes BOTH the full aspect-fit frame (so tall screenshots / off-center QR codes are never chopped off)
    /// AND the center square crop (for close-up detail), then averages & normalizes the 512-dim embedding.
    private func encodeImage(cgImage: CGImage, model: MLModel) throws -> Data {
        let inputName = model.modelDescription.inputDescriptionsByName.keys.first(where: { $0 == "image" })
            ?? model.modelDescription.inputDescriptionsByName.keys.first
            ?? "image"

        let aspectRatio = max(CGFloat(cgImage.width), CGFloat(cgImage.height)) / max(1, min(CGFloat(cgImage.width), CGFloat(cgImage.height)))
        let buffers: [CVPixelBuffer]
        if aspectRatio > 1.15 {
            // Non-square photo or tall screenshot: encode full letterboxed view + center crop
            let fitPB = try makeRenderedARGBPixelBuffer(cgImage: cgImage, size: 256, aspectFit: true)
            let cropPB = try makeRenderedARGBPixelBuffer(cgImage: cgImage, size: 256, aspectFit: false)
            buffers = [fitPB, cropPB]
        } else {
            let pb = try makeRenderedARGBPixelBuffer(cgImage: cgImage, size: 256, aspectFit: false)
            buffers = [pb]
        }

        var accum = [Float](repeating: 0, count: 512)
        var used = 0
        for pb in buffers {
            let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: pb)])
            let out = try model.prediction(from: provider)
            let arr = out.featureValue(for: "final_emb_1")?.multiArrayValue
                ?? out.featureNames.compactMap { out.featureValue(for: $0)?.multiArrayValue }.first
            guard let arr else { continue }
            let raw = extractFloatArray(arr)
            guard raw.count == 512 else { continue }
            var sumSq: Float = 0
            for v in raw { sumSq += v * v }
            let norm = max(sqrt(sumSq), 1e-8)
            for i in 0..<512 { accum[i] += raw[i] / norm }
            used += 1
        }
        guard used > 0 else {
            throw NSError(domain: "SmartSearch", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing image embedding output"])
        }
        return PiksCryptoEngine.quantizeEmbeddingToInt8(accum)
    }

    private func encodeEnsembledText(query: String, model: MLModel, tokenizer: ClipBpeTokenizer) throws -> [Float] {
        let words = query.split(separator: " ")
        var prompts = [query, "a photo of \(query)"]
        if words.count == 1 {
            // Works naturally for both adjectives ("a sexy photo", "a cozy photo") and nouns ("a qr photo", "a kid photo")
            prompts.append("a \(query) photo")
        } else if words.count == 2 {
            prompts.append("a photo of a \(query)")
        }
        var accum = [Float](repeating: 0, count: 512)
        var used = 0
        for p in prompts {
            let vec = try encodeSingleText(query: p, model: model, tokenizer: tokenizer)
            if vec.count == 512 {
                for i in 0..<512 { accum[i] += vec[i] }
                used += 1
            }
        }
        guard used > 0 else {
            throw NSError(domain: "SmartSearch", code: 4, userInfo: [NSLocalizedDescriptionKey: "Text embedding empty"])
        }
        var sumSq: Float = 0
        for v in accum { sumSq += v * v }
        let norm = max(sqrt(sumSq), 1e-8)
        return accum.map { $0 / norm }
    }

    private func encodeSingleText(query: String, model: MLModel, tokenizer: ClipBpeTokenizer) throws -> [Float] {
        let tokenIds = tokenizer.tokenize(query)
        let mlArray = try MLMultiArray(shape: [1, NSNumber(value: ClipBpeTokenizer.contextLength)], dataType: .int32)
        for i in 0..<ClipBpeTokenizer.contextLength {
            mlArray[[0, NSNumber(value: i)]] = NSNumber(value: tokenIds[i])
        }
        let inputName = model.modelDescription.inputDescriptionsByName.keys.first(where: { $0 == "text" })
            ?? model.modelDescription.inputDescriptionsByName.keys.first
            ?? "text"
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(multiArray: mlArray),
        ])
        let out = try model.prediction(from: provider)
        let arr = out.featureValue(for: "final_emb_1")?.multiArrayValue
            ?? out.featureNames.compactMap { out.featureValue(for: $0)?.multiArrayValue }.first
        guard let arr else {
            throw NSError(domain: "SmartSearch", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing text embedding output"])
        }
        let floats = extractFloatArray(arr)
        var sumSq: Float = 0
        for v in floats { sumSq += v * v }
        let norm = max(sqrt(sumSq), 1e-8)
        return floats.map { $0 / norm }
    }

    private func extractFloatArray(_ arr: MLMultiArray) -> [Float] {
        // Use subscript indexing so Apple Neural Engine stride padding & Float16/Float32 outputs are always read accurately.
        if arr.shape.count == 2 {
            let dim = arr.shape[1].intValue
            var result = [Float](repeating: 0, count: dim)
            for i in 0..<dim {
                result[i] = arr[[0, NSNumber(value: i)]].floatValue
            }
            return result
        }
        let count = arr.count
        var result = [Float](repeating: 0, count: count)
        for i in 0..<count {
            result[i] = arr[i].floatValue
        }
        return result
    }

    /// Renders a CGImage into an IOSurface-backed 256x256 `kCVPixelFormatType_32ARGB` pixel buffer
    /// (matching Apple's official MobileCLIPExplore reference pipeline byte-for-byte).
    private func makeRenderedARGBPixelBuffer(cgImage: CGImage, size: Int, aspectFit: Bool) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            size,
            size,
            kCVPixelFormatType_32ARGB,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else {
            throw NSError(domain: "SmartSearch", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate ARGB pixel buffer"])
        }

        let target = CGFloat(size)
        var ci = CIImage(cgImage: cgImage)
        let w = ci.extent.width
        let h = ci.extent.height
        if aspectFit {
            let scale = min(target / max(1, w), target / max(1, h))
            ci = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let dx = (target - ci.extent.width) / 2.0 - ci.extent.origin.x
            let dy = (target - ci.extent.height) / 2.0 - ci.extent.origin.y
            ci = ci.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            let bg = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: target, height: target))
            ci = ci.composited(over: bg)
        } else {
            let side = min(w, h)
            let cropRect = CGRect(
                x: ci.extent.origin.x + (w - side) / 2.0,
                y: ci.extent.origin.y + (h - side) / 2.0,
                width: side,
                height: side
            )
            ci = ci.cropped(to: cropRect)
            ci = ci.transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))
            let scale = target / max(1, side)
            ci = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        ciContext.render(ci, to: pb, bounds: CGRect(x: 0, y: 0, width: target, height: target), colorSpace: CGColorSpaceCreateDeviceRGB())
        return pb
    }

    private func extractOcrAndBarcodeText(cgImage: CGImage) -> String {
        let textReq = VNRecognizeTextRequest()
        textReq.recognitionLevel = .accurate
        textReq.usesLanguageCorrection = true
        let barcodeReq = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        var parts: [String] = []
        var foundBarcodes: [VNBarcodeObservation] = []
        do {
            try handler.perform([textReq, barcodeReq])
            let lines = (textReq.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty {
                parts.append(lines.joined(separator: " "))
            }
            foundBarcodes = barcodeReq.results ?? []
        } catch {
            // Best-effort offline Vision extraction
        }

        // Second pass for small QR codes in screenshots/receipts: 2x lanczos upscale + slight contrast boost
        if foundBarcodes.isEmpty && min(cgImage.width, cgImage.height) < 700 {
            let ci = CIImage(cgImage: cgImage)
                .transformed(by: CGAffineTransform(scaleX: 2.0, y: 2.0))
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.25])
            if let upscaled = ciContext.createCGImage(ci, from: ci.extent) {
                let retryReq = VNDetectBarcodesRequest()
                let retryHandler = VNImageRequestHandler(cgImage: upscaled, options: [:])
                try? retryHandler.perform([retryReq])
                foundBarcodes = retryReq.results ?? []
            }
        }

        if !foundBarcodes.isEmpty {
            var hasQr = false
            var payloads: [String] = []
            for b in foundBarcodes {
                if b.symbology == .qr || b.symbology == .microQR { hasQr = true }
                if let payload = b.payloadStringValue, !payload.isEmpty {
                    payloads.append(payload)
                }
            }
            parts.append(hasQr ? "qr qrcode qr code barcode" : "barcode")
            if !payloads.isEmpty {
                parts.append(payloads.joined(separator: " "))
            }
        }
        let joined = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.count > 1500 ? String(joined.prefix(1500)) : joined
    }

    private func checkIsOnWifi() async -> Bool {
        await withCheckedContinuation { cont in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "com.piks.ios.smartsearch.net")
            let once = NSLock()
            var resumed = false
            monitor.pathUpdateHandler = { path in
                let shouldResume = once.withLock { () -> Bool in
                    if resumed { return false }
                    resumed = true
                    return true
                }
                if shouldResume {
                    let ok = path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
                    monitor.cancel()
                    cont.resume(returning: ok)
                }
            }
            monitor.start(queue: queue)
        }
    }
}
