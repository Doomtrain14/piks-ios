import UIKit
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import ImageIO
import PiksCore

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let rootView = ShareExtensionRootView(
            extensionContext: extensionContext,
            onDismiss: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            },
            onOpenMainApp: { [weak self] completion in
                self?.openMainApp(completion: completion)
            }
        )
        let host = UIHostingController(rootView: rootView)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func openMainApp(completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "\(PiksCoreInfo.urlScheme)://share") else {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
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
    let onOpenMainApp: (@escaping (Bool) -> Void) -> Void

    @State private var loading = true
    @State private var items: [SharedPreviewItem] = []
    @State private var encrypt = false
    @State private var uploadQuality: UploadQuality = .storageSaver
    @State private var saverTarget: StorageSaverTarget = .imagesOnly
    @State private var selectedAlbumId: String = ""
    @State private var queued = false
    @State private var statusNotice: String? = nil
    @State private var errorMessage: String? = nil
    @State private var stagingSessionDir: URL? = nil

    private let settings = SettingsStore(suiteName: PiksCoreInfo.appGroupIdentifier)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        ProgressView("Preparing shared media...")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if items.isEmpty {
                        Text(errorMessage ?? "No supported photos or videos found.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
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

                        Text("\(items.count) item\(items.count == 1 ? "" : "s") · \(FormatUtils.formatBytes(items.reduce(0) { $0 + $1.fileSize }))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Quality", selection: $uploadQuality) {
                                Text("Storage Saver").tag(UploadQuality.storageSaver)
                                Text("Original").tag(UploadQuality.original)
                            }
                            .pickerStyle(.segmented)

                            if uploadQuality == .storageSaver {
                                Picker("Compress", selection: $saverTarget) {
                                    Text("Photos only").tag(StorageSaverTarget.imagesOnly)
                                    Text("Videos only").tag(StorageSaverTarget.videosOnly)
                                    Text("Both").tag(StorageSaverTarget.both)
                                }
                                .pickerStyle(.segmented)
                            }

                            Toggle("Encrypt with Vault (PIKS1)", isOn: $encrypt)
                                .font(.subheadline)

                            if !settings.cachedAlbumChoices.isEmpty {
                                HStack {
                                    Text("Target Album").font(.subheadline).foregroundStyle(.secondary)
                                    Spacer()
                                    Picker("Target Album", selection: $selectedAlbumId) {
                                        Text("None (Library only)").tag("")
                                        ForEach(settings.cachedAlbumChoices, id: \.id) { alb in
                                            Text(alb.name).tag(alb.id)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if let err = errorMessage {
                            Text(err).font(.caption).foregroundStyle(.red)
                        }

                        if queued {
                            Label(statusNotice ?? "Queued for Piks upload!", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                        }

                        Button {
                            stageIntoSharedInbox()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.up.circle.fill")
                                Text(queued ? "Ready in Piks" : "Send to Piks Queue")
                                    .fontWeight(.semibold)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color(red: 0x44 / 255.0, green: 0x8A / 255.0, blue: 1.0).opacity(queued ? 0.6 : 1.0))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(queued)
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
                }
            }
            .task {
                uploadQuality = settings.backupSettings.uploadQuality
                saverTarget = settings.backupSettings.storageSaverTarget
                encrypt = settings.backupSettings.encryptAutoBackup
                await loadSharedAttachments()
            }
            .onDisappear {
                cleanupStagingIfNotQueued()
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
        if let fromData = await loadDataFallback(provider: provider, typeIdentifier: typeIdentifier, stagingDir: stagingDir, fallbackExt: fallbackExt) {
            return fromData
        }
        if !isVideo && provider.canLoadObject(ofClass: UIImage.self) {
            return await loadUIImageFallback(provider: provider, stagingDir: stagingDir)
        }
        return nil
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

    /// Stages shared media into App Group `SharedInbox/` (along with chosen options)
    /// so Piks opens the Queue sheet with an explicit confirmation button before uploading.
    private func stageIntoSharedInbox() {
        guard !queued else { return }
        guard let inboxDir = sharedInboxDirectory() else {
            errorMessage = "App Group container unavailable. Ensure Piks and Share Extension share the same App Group entitlement."
            return
        }
        var movedURLs: [URL] = []
        do {
            for item in items {
                let destURL = inboxDir.appendingPathComponent(item.fileURL.lastPathComponent)
                let finalURL: URL
                if FileManager.default.fileExists(atPath: destURL.path) {
                    let ext = item.fileURL.pathExtension
                    let base = (item.fileURL.lastPathComponent as NSString).deletingPathExtension
                    finalURL = inboxDir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
                } else {
                    finalURL = destURL
                }
                try FileManager.default.moveItem(at: item.fileURL, to: finalURL)
                movedURLs.append(finalURL)
            }

            // Persist chosen share-sheet preferences so Piks pre-fills the confirmation card
            let prefs: [String: Any] = [
                "encrypt": encrypt,
                "uploadQuality": uploadQuality.rawValue,
                "storageSaverTarget": saverTarget.rawValue,
                "albumId": selectedAlbumId,
            ]
            if let prefsData = try? JSONSerialization.data(withJSONObject: prefs) {
                let prefsURL = inboxDir.appendingPathComponent("piks_share_prefs.json")
                try? prefsData.write(to: prefsURL, options: .atomic)
            }

            queued = true
            statusNotice = "Staged! Opening Piks to confirm upload…"
            if let staging = stagingSessionDir {
                try? FileManager.default.removeItem(at: staging)
                stagingSessionDir = nil
            }
            onOpenMainApp { opened in
                if opened {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        onDismiss()
                    }
                } else {
                    statusNotice = "Staged in queue! Open Piks and tap Confirm & Upload."
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        onDismiss()
                    }
                }
            }
        } catch {
            for moved in movedURLs { try? FileManager.default.removeItem(at: moved) }
            errorMessage = "Could not stage files for Piks: \(error.localizedDescription)"
        }
    }
}
