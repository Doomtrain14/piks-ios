import Foundation
import CoreML
import Vision
import UIKit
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
    public static let modelId = "mobileclip-s0-v1"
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
    public var indexingActive: Bool = false
    public var indexingTotal: Int = 0
    public var indexingCompleted: Int = 0

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let vault: VaultManager
    @ObservationIgnored private let db: PiksDatabase
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let prefetcher: MediaPrefetcher
    @ObservationIgnored private let modelDir: URL
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var imageModel: MLModel? = nil
    @ObservationIgnored private var textModel: MLModel? = nil
    @ObservationIgnored private var tokenizer: ClipBpeTokenizer? = nil
    @ObservationIgnored private var downloadTask: Task<Void, Never>? = nil
    @ObservationIgnored private var indexingTask: Task<Void, Never>? = nil
    @ObservationIgnored private var cachedEntries: [LocalSearchIndexEntity]? = nil

    public init(
        api: PiksApiClient,
        vault: VaultManager,
        db: PiksDatabase,
        settings: SettingsStore,
        prefetcher: MediaPrefetcher
    ) {
        self.api = api
        self.vault = vault
        self.db = db
        self.settings = settings
        self.prefetcher = prefetcher
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.modelDir = appSupport.appendingPathComponent("Piks/SmartSearch/mobileclip-s0", isDirectory: true)
        self.indexedCount = db.getSearchIndexCount()
        if areCompiledModelsPresent() {
            self.modelState = .ready
        }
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

            await MainActor.run { self.modelState = .ready }
        } catch {
            await MainActor.run {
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
            let targetModelId = useClip ? Self.modelId : Self.ocrOnlyModelId
            let alreadyIndexed = self.db.getIndexedMediaIds(forModelId: Self.modelId)
            let pending = items.filter { !$0.isVideo && !alreadyIndexed.contains($0.id) }
            guard !pending.isEmpty else {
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
                loadedImageModel = try? self.ensureModelsLoaded().0
            }

            let iso = ISO8601DateFormatter()
            var completed = 0
            for item in pending {
                if Task.isCancelled || !self.settings.smartSearchEnabled { break }
                if item.isEncrypted && !self.vault.isUnlocked() { break }

                if let thumbImg = await self.prefetcher.loadThumbnail(for: item, maxPixelSize: 384),
                   let cgImg = thumbImg.cgImage {
                    var vecData: Data? = nil
                    if let im = loadedImageModel {
                        vecData = try? self.encodeImage(cgImage: cgImg, model: im)
                    }
                    let ocr = self.extractOcrText(cgImage: cgImg)
                    let actualModelId = vecData != nil ? Self.modelId : targetModelId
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
                let doneNow = completed
                await MainActor.run {
                    self.indexingCompleted = doneNow
                    self.indexedCount = countNow
                }

                if completed % 25 == 0 {
                    await self.pushUnsyncedEntriesToServer()
                }
            }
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
            let countNow = db.getSearchIndexCount()
            await MainActor.run { self.indexedCount = countNow }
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
            guard areCompiledModelsPresent(),
                  let (_, tm, tok) = try? ensureModelsLoaded() else { return nil }
            return try? encodeText(query: trimmed, model: tm, tokenizer: tok)
        }()

        let lowerQuery = trimmed.lowercased()
        let queryWords = lowerQuery.split(separator: " ").map(String.init).filter { $0.count >= 2 }

        var hits: [SmartSearchHit] = []
        for entry in entries {
            var score: Float = 0
            var matchedOcr = false

            if let qVec = queryUnit, let emb = entry.embeddingInt8, emb.count == 512 {
                let sim = PiksCryptoEngine.cosineSimilarityInt8(queryUnit: qVec, quantizedInt8: emb)
                if sim >= 0.21 {
                    score = sim
                }
            }

            if !entry.ocrText.isEmpty {
                let lowerOcr = entry.ocrText.lowercased()
                if lowerOcr.contains(lowerQuery) {
                    matchedOcr = true
                    score = max(score, 0.25) + 0.55
                } else if !queryWords.isEmpty && queryWords.allSatisfy({ lowerOcr.contains($0) }) {
                    matchedOcr = true
                    score = max(score, 0.22) + 0.35
                }
            }

            if score > 0 {
                hits.append(SmartSearchHit(mediaId: entry.mediaId, score: score, matchedOcr: matchedOcr))
            }
        }

        hits.sort { $0.score > $1.score }
        return Array(hits.prefix(limit))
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
            self.indexingActive = false
            self.indexingCompleted = 0
            self.indexingTotal = 0
            self.modelState = .notDownloaded
        }
    }

    // MARK: - CoreML Inference & Vision OCR Helpers

    private func encodeImage(cgImage: CGImage, model: MLModel) throws -> Data {
        let pixelBuffer = try makeCenterCroppedPixelBuffer(cgImage: cgImage, size: 256)
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "image": MLFeatureValue(pixelBuffer: pixelBuffer),
        ])
        let out = try model.prediction(from: provider)
        guard let arr = out.featureValue(for: "final_emb_1")?.multiArrayValue else {
            throw NSError(domain: "SmartSearch", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing image embedding output"])
        }
        return PiksCryptoEngine.quantizeEmbeddingToInt8(extractFloatArray(arr))
    }

    private func encodeText(query: String, model: MLModel, tokenizer: ClipBpeTokenizer) throws -> [Float] {
        let tokenIds = tokenizer.tokenize(query)
        let mlArray = try MLMultiArray(shape: [1, NSNumber(value: ClipBpeTokenizer.contextLength)], dataType: .int32)
        let dst = mlArray.dataPointer.assumingMemoryBound(to: Int32.self)
        for i in 0..<ClipBpeTokenizer.contextLength {
            dst[i] = tokenIds[i]
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "text": MLFeatureValue(multiArray: mlArray),
        ])
        let out = try model.prediction(from: provider)
        guard let arr = out.featureValue(for: "final_emb_1")?.multiArrayValue else {
            throw NSError(domain: "SmartSearch", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing text embedding output"])
        }
        let floats = extractFloatArray(arr)
        var sumSq: Float = 0
        for v in floats { sumSq += v * v }
        let norm = max(sqrt(sumSq), 1e-8)
        return floats.map { $0 / norm }
    }

    private func extractFloatArray(_ arr: MLMultiArray) -> [Float] {
        let count = arr.count
        var result = [Float](repeating: 0, count: count)
        if arr.dataType == .float32 {
            let ptr = arr.dataPointer.assumingMemoryBound(to: Float.self)
            for i in 0..<count { result[i] = ptr[i] }
        } else {
            for i in 0..<count { result[i] = arr[i].floatValue }
        }
        return result
    }

    private func makeCenterCroppedPixelBuffer(cgImage: CGImage, size: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            size,
            size,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else {
            throw NSError(domain: "SmartSearch", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate pixel buffer"])
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pb),
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            throw NSError(domain: "SmartSearch", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
        }

        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        let side = min(srcW, srcH)
        let cropRect = CGRect(
            x: (srcW - side) / 2.0,
            y: (srcH - side) / 2.0,
            width: side,
            height: side
        )
        let cropped = cgImage.cropping(to: cropRect) ?? cgImage
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: size, height: size))
        return pb
    }

    private func extractOcrText(cgImage: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([req])
            let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.count > 1500 ? String(joined.prefix(1500)) : joined
        } catch {
            return ""
        }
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
