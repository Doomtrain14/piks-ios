import UIKit
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import ImageIO
import PiksCore

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 0, height: 290)

        let rootView = ShareExtensionRootView(
            extensionContext: extensionContext,
            onDismiss: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            },
            onOpenMainApp: { [weak self] host, completion in
                self?.openMainApp(host: host, completion: completion)
            }
        )
        let host = UIHostingController(rootView: rootView)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
    }

    private func openMainApp(host: String, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "\(PiksCoreInfo.urlScheme)://\(host)") else {
            completion(false)
            return
        }
        var completed = false
        let finishOnce: (Bool) -> Void = { opened in
            DispatchQueue.main.async {
                guard !completed else { return }
                completed = true
                completion(opened)
            }
        }

        // Safety timeout so the Share Extension never hangs if the host blocks app launches
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            finishOnce(false)
        }

        let tryResponderOpen: () -> Void = { [weak self] in
            var responder: UIResponder? = self
            while let current = responder {
                if let app = current as? UIApplication {
                    app.open(url, options: [:]) { opened in
                        finishOnce(opened)
                    }
                    return
                }
                responder = current.next
            }
            finishOnce(false)
        }

        if let ctx = extensionContext {
            ctx.open(url) { opened in
                if opened {
                    finishOnce(true)
                } else {
                    DispatchQueue.main.async { tryResponderOpen() }
                }
            }
        } else {
            tryResponderOpen()
        }
    }
}

private struct SharedPreviewItem: Identifiable {
    let id = UUID()
    let fileURL: URL
    let filename: String
    let mimeType: String
    let mediaType: String // "photo" | "video"
    let fileSize: Int64
    let thumbnail: UIImage?
}

private struct ShareExtensionRootView: View {
    let extensionContext: NSExtensionContext?
    let onDismiss: () -> Void
    let onOpenMainApp: (String, @escaping (Bool) -> Void) -> Void

    @State private var loading = true
    @State private var items: [SharedPreviewItem] = []
    @State private var isStaging = false
    @State private var stagingProgressText: String? = nil
    @State private var queued = false
    @State private var statusNotice: String? = nil
    @State private var errorMessage: String? = nil
    @State private var stagingSessionDir: URL? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        ProgressView("Preparing shared media...")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else if items.isEmpty {
                        Text(errorMessage ?? "No supported photos or videos found.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(items) { item in
                                    ZStack(alignment: .bottomTrailing) {
                                        if let img = item.thumbnail {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFill()
                                        } else {
                                            Color.secondary.opacity(0.2)
                                            Image(systemName: item.mediaType == "video" ? "video.fill" : "photo")
                                                .foregroundStyle(.secondary)
                                        }
                                        if item.mediaType == "video" {
                                            Image(systemName: "play.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.white)
                                                .padding(4)
                                                .background(.black.opacity(0.65))
                                                .clipShape(Circle())
                                                .padding(4)
                                        }
                                    }
                                    .frame(width: 76, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(items.count) item\(items.count == 1 ? "" : "s") · \(FormatUtils.formatBytes(items.reduce(0) { $0 + $1.fileSize }))")
                                .font(.subheadline.weight(.semibold))
                            Text("Choose encryption, quality, and target album in Piks before confirming upload.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if let err = errorMessage {
                            Text(err).font(.caption).foregroundStyle(.red)
                        }

                        if queued {
                            Label(statusNotice ?? "Staged in Piks queue!", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                        }

                        Button {
                            Task { await stageIntoSharedInbox() }
                        } label: {
                            HStack(spacing: 8) {
                                if isStaging {
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.85)
                                } else {
                                    Image(systemName: queued ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                                }
                                Text(
                                    isStaging
                                        ? (stagingProgressText ?? "Staging for Piks…")
                                        : (queued ? "Ready in Piks" : "Send to Piks Queue")
                                )
                                    .fontWeight(.semibold)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color(red: 0x44 / 255.0, green: 0x8A / 255.0, blue: 1.0).opacity((queued || isStaging) ? 0.65 : 1.0))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(queued || isStaging)
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Share to Piks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        cleanupStagingIfNotQueued()
                        onDismiss()
                    }
                    .disabled(isStaging)
                }
            }
            .task {
                pruneStaleStagingDirectories()
                await loadSharedAttachments()
            }
        }
    }

    private func pruneStaleStagingDirectories() {
        let base = PiksCoreInfo.resolveSharedContainerURL() ?? FileManager.default.temporaryDirectory
        let root = base.appendingPathComponent("SharedStaging", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for dir in entries {
            if dir == stagingSessionDir { continue }
            let mtime = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if mtime < cutoff {
                try? FileManager.default.removeItem(at: dir)
            }
        }
    }

    private func sharedStagingDirectory() -> URL {
        if let existing = stagingSessionDir {
            return existing
        }
        let base = PiksCoreInfo.resolveSharedContainerURL() ?? FileManager.default.temporaryDirectory
        let dir = base
            .appendingPathComponent("SharedStaging", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        stagingSessionDir = dir
        return dir
    }

    private func sharedInboxDirectory() -> URL? {
        guard let groupURL = PiksCoreInfo.resolveSharedContainerURL() else {
            return nil
        }
        let dir = groupURL.appendingPathComponent("SharedInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func cleanupStagingIfNotQueued() {
        guard !queued, let dir = stagingSessionDir else { return }
        try? FileManager.default.removeItem(at: dir)
        stagingSessionDir = nil
    }

    private func loadSharedAttachments() async {
        defer { loading = false }
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else { return }

        let stagingDir = sharedStagingDirectory()
        var loaded: [SharedPreviewItem] = []

        let videoTypes = [UTType.movie.identifier, UTType.mpeg4Movie.identifier, UTType.quickTimeMovie.identifier, UTType.video.identifier]
        let imageTypes = [UTType.image.identifier, UTType.heic.identifier, UTType.jpeg.identifier, UTType.png.identifier]

        for extItem in inputItems {
            for provider in extItem.attachments ?? [] {
                if let matchedVideo = videoTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
                    if let url = await loadMediaFile(provider: provider, typeIdentifier: matchedVideo, isVideo: true, stagingDir: stagingDir, fallbackExt: "mp4") {
                        let sz = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                        let thumb = await generateVideoThumb(url: url)
                        let resolved = MediaMimeResolver.resolve(url: url, fallbackMediaType: "video")
                        loaded.append(SharedPreviewItem(
                            fileURL: url,
                            filename: url.lastPathComponent,
                            mimeType: resolved.mimeType,
                            mediaType: "video",
                            fileSize: max(1, sz),
                            thumbnail: thumb
                        ))
                    }
                } else if let matchedImage = imageTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) {
                    if let url = await loadMediaFile(provider: provider, typeIdentifier: matchedImage, isVideo: false, stagingDir: stagingDir, fallbackExt: "jpg") {
                        let sz = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                        let thumb = Self.downsampleImage(at: url, maxPixelSize: 200)
                        let resolved = MediaMimeResolver.resolve(url: url, fallbackMediaType: "photo")
                        loaded.append(SharedPreviewItem(
                            fileURL: url,
                            filename: url.lastPathComponent,
                            mimeType: resolved.mimeType,
                            mediaType: "photo",
                            fileSize: max(1, sz),
                            thumbnail: thumb
                        ))
                    }
                } else if provider.canLoadObject(ofClass: UIImage.self) {
                    if let url = await loadUIImageFallback(provider: provider, stagingDir: stagingDir) {
                        let sz = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                        let thumb = Self.downsampleImage(at: url, maxPixelSize: 200)
                        loaded.append(SharedPreviewItem(
                            fileURL: url,
                            filename: url.lastPathComponent,
                            mimeType: "image/jpeg",
                            mediaType: "photo",
                            fileSize: max(1, sz),
                            thumbnail: thumb
                        ))
                    }
                }
            }
        }
        items = loaded
    }

    /// Downsamples image files directly via ImageIO without decoding full-resolution bitmaps in the ~120 MB Share Extension.
    private static func downsampleImage(at url: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private func loadMediaFile(
        provider: NSItemProvider,
        typeIdentifier: String,
        isVideo: Bool,
        stagingDir: URL,
        fallbackExt: String
    ) async -> URL? {
        if let copied = await loadFileCopy(provider: provider, typeIdentifier: typeIdentifier, stagingDir: stagingDir, fallbackExt: fallbackExt) {
            return copied
        }
        if let inPlace = await loadInPlaceFileCopy(provider: provider, typeIdentifier: typeIdentifier, stagingDir: stagingDir, fallbackExt: fallbackExt) {
            return inPlace
        }
        // Never call loadDataRepresentation for videos — it materializes the full video in RAM and hits
        // iOS Share Extension's ~120 MB Jetsam memory limit when 2+ videos are shared.
        if !isVideo {
            if let fromData = await loadDataFallback(provider: provider, typeIdentifier: typeIdentifier, stagingDir: stagingDir, fallbackExt: fallbackExt) {
                return fromData
            }
            if provider.canLoadObject(ofClass: UIImage.self) {
                return await loadUIImageFallback(provider: provider, stagingDir: stagingDir)
            }
        }
        return nil
    }

    private func loadInPlaceFileCopy(
        provider: NSItemProvider,
        typeIdentifier: String,
        stagingDir: URL,
        fallbackExt: String
    ) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _, _ in
                guard let url else {
                    cont.resume(returning: nil)
                    return
                }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.isEmpty ? fallbackExt : url.pathExtension
                let base = (url.lastPathComponent as NSString).deletingPathExtension
                let dest = stagingDir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadFileCopy(
        provider: NSItemProvider,
        typeIdentifier: String,
        stagingDir: URL,
        fallbackExt: String
    ) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
                guard let url else {
                    cont.resume(returning: nil)
                    return
                }
                let ext = url.pathExtension.isEmpty ? fallbackExt : url.pathExtension
                let base = (url.lastPathComponent as NSString).deletingPathExtension
                let dest = stagingDir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadDataFallback(
        provider: NSItemProvider,
        typeIdentifier: String,
        stagingDir: URL,
        fallbackExt: String
    ) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                guard let data, !data.isEmpty else {
                    cont.resume(returning: nil)
                    return
                }
                let ext = UTType(typeIdentifier)?.preferredFilenameExtension ?? fallbackExt
                let dest = stagingDir.appendingPathComponent("shared_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6)).\(ext)")
                do {
                    try data.write(to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadUIImageFallback(provider: NSItemProvider, stagingDir: URL) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let img = object as? UIImage, let data = img.jpegData(compressionQuality: 0.92) else {
                    cont.resume(returning: nil)
                    return
                }
                let dest = stagingDir.appendingPathComponent("shared_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6)).jpg")
                do {
                    try data.write(to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func generateVideoThumb(url: URL) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 200, height: 200)
        if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)) {
            return UIImage(cgImage: cg)
        }
        return nil
    }

    /// Stages shared media for Piks confirmation queue:
    /// - Primary path: App Group `SharedInbox/` (zero-copy move, handles arbitrarily large video batches).
    /// - Fallback path (sideloaded / free Apple ID without App Groups):
    ///   - Small batches (<= 10 MiB): single atomic `SharedPasteboardEnvelope` via `UIPasteboard.general`.
    ///   - Multi-video / large batches (> 10 MiB): streams 4 MiB chunks via `FileHandle` inside `autoreleasepool`
    ///     so Share Extension peak RAM stays ~10 MiB (never hitting iOS's 120 MB Jetsam limit or XPC size cap).
    @MainActor
    private func stageIntoSharedInbox() async {
        guard !queued, !isStaging else { return }
        isStaging = true
        errorMessage = nil
        stagingProgressText = "Staging \(items.count) item\(items.count == 1 ? "" : "s")…"

        let sources = items.map {
            SharedPasteboardChunker.SourceFile(
                fileURL: $0.fileURL,
                filename: $0.filename,
                mediaType: $0.mediaType,
                fileSize: $0.fileSize
            )
        }

        if let inboxDir = sharedInboxDirectory() {
            let moveResult: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                var movedURLs: [URL] = []
                do {
                    for src in sources {
                        let destURL = inboxDir.appendingPathComponent(src.fileURL.lastPathComponent)
                        let finalURL: URL
                        if FileManager.default.fileExists(atPath: destURL.path) {
                            let ext = src.fileURL.pathExtension
                            let base = (src.fileURL.lastPathComponent as NSString).deletingPathExtension
                            finalURL = inboxDir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
                        } else {
                            finalURL = destURL
                        }
                        do {
                            try FileManager.default.moveItem(at: src.fileURL, to: finalURL)
                        } catch {
                            // Fallback for cross-volume moves
                            try FileManager.default.copyItem(at: src.fileURL, to: finalURL)
                            try? FileManager.default.removeItem(at: src.fileURL)
                        }
                        movedURLs.append(finalURL)
                    }
                    return .success(())
                } catch {
                    for moved in movedURLs { try? FileManager.default.removeItem(at: moved) }
                    return .failure(error)
                }
            }.value

            switch moveResult {
            case .success:
                isStaging = false
                stagingProgressText = nil
                finishStagingAndOpen(host: "share")
            case .failure(let error):
                isStaging = false
                stagingProgressText = nil
                errorMessage = "Could not stage files for Piks: \(error.localizedDescription)"
            }
            return
        }

        // Zero-entitlement fallback (sideloaded / free Apple ID without App Groups):
        let totalBytes = sources.reduce(Int64(0)) { $0 + $1.fileSize }

        if totalBytes <= PiksCoreInfo.sharedPasteboardSingleBundleMaxBytes {
            let encodeResult: Result<Data, Error> = await Task.detached(priority: .userInitiated) {
                var files: [SharedPasteboardFile] = []
                for src in sources {
                    guard let data = try? Data(contentsOf: src.fileURL), !data.isEmpty else { continue }
                    files.append(SharedPasteboardFile(filename: src.filename, mediaType: src.mediaType, data: data))
                }
                guard !files.isEmpty else {
                    return .failure(NSError(domain: "PiksShare", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not read shared media for handoff."]))
                }
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                do {
                    return .success(try encoder.encode(SharedPasteboardEnvelope(files: files)))
                } catch {
                    return .failure(error)
                }
            }.value

            switch encodeResult {
            case .success(let encoded):
                UIPasteboard.general.setItems(
                    [[PiksCoreInfo.sharedPasteboardBundleType: encoded]],
                    options: [
                        .localOnly: true,
                        .expirationDate: Date().addingTimeInterval(300),
                    ]
                )
                try? await Task.sleep(nanoseconds: 300_000_000)
                if !UIPasteboard.general.contains(pasteboardTypes: [PiksCoreInfo.sharedPasteboardBundleType]) {
                    isStaging = false
                    stagingProgressText = nil
                    errorMessage = "iOS clipboard rejected the handoff. Open Piks and use 'Choose from Photo Library' instead."
                    return
                }
                isStaging = false
                stagingProgressText = nil
                finishStagingAndOpen(host: "share-pasteboard")
            case .failure(let error):
                isStaging = false
                stagingProgressText = nil
                errorMessage = "Could not prepare media for Piks: \(error.localizedDescription)"
            }
            return
        }

        // Streaming 4 MiB chunked handoff for multiple videos / large files (stays ~10 MB peak RAM)
        let manifest = SharedPasteboardChunker.buildManifest(sources: sources)
        guard !manifest.files.isEmpty else {
            isStaging = false
            stagingProgressText = nil
            errorMessage = "Could not read shared media for handoff."
            return
        }

        do {
            let manifestData = try JSONEncoder().encode(manifest)
            UIPasteboard.general.setItems(
                [[PiksCoreInfo.sharedPasteboardChunkManifestType: manifestData]],
                options: [
                    .localOnly: true,
                    .expirationDate: Date().addingTimeInterval(300),
                ]
            )

            let expectedTotalItems = 1 + manifest.totalChunkCount
            let streamResult: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let jsonEncoder = JSONEncoder()
                    try SharedPasteboardChunker.streamChunks(sources: sources, manifest: manifest) { meta, chunkData, emitted, total in
                        let metaData = try jsonEncoder.encode(meta)
                        UIPasteboard.general.addItems([
                            [
                                PiksCoreInfo.sharedPasteboardChunkMetaType: metaData,
                                PiksCoreInfo.sharedPasteboardChunkDataType: chunkData,
                            ]
                        ])
                        let pct = Int((Double(emitted) / Double(max(1, total))) * 100.0)
                        Task { @MainActor in
                            stagingProgressText = "Preparing media (\(pct)%)…"
                        }
                    }
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value

            switch streamResult {
            case .failure(let error):
                UIPasteboard.general.items = []
                isStaging = false
                stagingProgressText = nil
                errorMessage = "Could not prepare videos for Piks: \(error.localizedDescription)"
                return
            case .success:
                // Allow pasted daemon to flush IPC commits before launching Piks
                try? await Task.sleep(nanoseconds: 350_000_000)
                let pb = UIPasteboard.general
                if !pb.contains(pasteboardTypes: [PiksCoreInfo.sharedPasteboardChunkManifestType])
                    || pb.numberOfItems < expectedTotalItems {
                    pb.items = []
                    isStaging = false
                    stagingProgressText = nil
                    errorMessage = "These videos exceed iOS Share handoff limits without App Groups. Open Piks and tap 'Choose from Photo Library' to upload them directly."
                    return
                }
                isStaging = false
                stagingProgressText = nil
                finishStagingAndOpen(host: "share-pasteboard")
            }
        } catch {
            isStaging = false
            stagingProgressText = nil
            errorMessage = "Could not prepare media for Piks: \(error.localizedDescription)"
        }
    }

    private func finishStagingAndOpen(host: String) {
        queued = true
        statusNotice = "Staged! Opening Piks to confirm upload…"
        if let staging = stagingSessionDir {
            try? FileManager.default.removeItem(at: staging)
            stagingSessionDir = nil
        }
        onOpenMainApp(host) { opened in
            if opened {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onDismiss()
                }
            } else {
                statusNotice = "Staged! Switch to Piks to confirm upload."
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                    onDismiss()
                }
            }
        }
    }
}
