import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import PiksCore

/// Upload queue sheet supporting manual PhotosPicker uploads, incoming Share-to-Piks confirmation
/// with per-upload Original/Storage Saver toggle, and live queue controls.
public struct UploadQueueSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var importingPicker = false
    @State private var encryptUploads = false
    @State private var uploadQuality: UploadQuality = .storageSaver
    @State private var saverTarget: StorageSaverTarget = .imagesOnly
    @State private var selectedAlbumId: String = ""

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Incoming Share-to-Piks Confirmation Banner
                    if !vm.pendingSharedFileURLs.isEmpty {
                        incomingShareConfirmationCard
                    }

                    // Manual Upload Picker Card
                    PiksCard {
                        Text("Upload Photos & Videos")
                            .font(.piks(15, weight: .bold))
                            .foregroundStyle(c.ink)

                        uploadOptionsForm

                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: 50,
                            matching: .any(of: [.images, .videos]),
                            photoLibrary: .shared()
                        ) {
                            HStack(spacing: 6) {
                                if importingPicker {
                                    ProgressView().tint(.white).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "photo.badge.plus").font(.system(size: 14, weight: .semibold))
                                }
                                Text(importingPicker ? "Preparing selected media..." : "Choose from Photo Library")
                                    .font(.piks(14, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(c.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .onChange(of: pickerItems) { _, items in
                            guard !items.isEmpty else { return }
                            Task { await importPickedItems(items) }
                        }
                    }

                    // Diagnostic Banner
                    if let banner = vm.backupDiagnosticBanner {
                        diagnosticBannerView(banner)
                    }

                    // Queue Controls & List
                    HStack {
                        Text("Queue (\(vm.uploadQueue.count))")
                            .font(.piks(15, weight: .bold))
                            .foregroundStyle(c.ink)
                        Spacer()
                        if vm.uploadQueue.contains(where: { $0.status == UploadTaskStatus.failed || $0.status == UploadTaskStatus.pausedVaultLocked }) {
                            Button("Retry Failed") {
                                _ = vm.container.database.requeueFailedAndPaused()
                                vm.container.backupCoordinator.triggerQueueProcessing(force: true)
                            }
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.accent)
                        }
                        if vm.uploadQueue.contains(where: { UploadTaskStatus.isFinished($0.status) }) {
                            Button("Clear Done") {
                                vm.container.database.clearCompletedTasks()
                            }
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.muted)
                        }
                    }
                    .padding(.top, 4)

                    if vm.uploadQueue.isEmpty {
                        Text("No uploads in queue.")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(vm.uploadQueue) { task in
                                uploadTaskRow(task)
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .navigationTitle("Uploads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                encryptUploads = (vm.user?.encryptByDefault == true) && vm.vault.isUnlocked()
                uploadQuality = vm.settings.backupSettings.uploadQuality
                saverTarget = vm.settings.backupSettings.storageSaverTarget
                selectedAlbumId = vm.selectedAlbumId ?? ""
            }
        }
    }

    private var uploadOptionsForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            if vm.vault.status != .notSetup {
                Toggle("Encrypt with Vault (PIKS1)", isOn: $encryptUploads)
                    .font(.piks(13.5, weight: .medium))
                    .tint(c.accent)
                    .disabled(!vm.vault.isUnlocked())
            }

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

            if !vm.sortedAlbums.isEmpty {
                HStack {
                    Text("Target Album").font(.piks(13)).foregroundStyle(c.muted)
                    Spacer()
                    Picker("Target Album", selection: $selectedAlbumId) {
                        Text("None (Library only)").tag("")
                        ForEach(vm.sortedAlbums) { album in
                            Text(album.name).tag(album.id)
                        }
                    }
                    .tint(c.accent)
                }
            }
        }
    }

    private var incomingShareConfirmationCard: some View {
        PiksCard {
            HStack {
                Label("Shared to Piks (\(vm.pendingSharedFileURLs.count))", systemImage: "square.and.arrow.down.on.square.fill")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.accent)
                Spacer()
                Button("Discard") {
                    for u in vm.pendingSharedFileURLs { try? FileManager.default.removeItem(at: u) }
                    vm.pendingSharedFileURLs = []
                }
                .font(.piks(12.5, weight: .semibold))
                .foregroundStyle(c.danger)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.pendingSharedFileURLs, id: \.self) { url in
                        LocalFilePreviewTile(url: url)
                    }
                }
            }

            PiksPrimaryButton(
                title: "Upload \(vm.pendingSharedFileURLs.count) Shared Item\(vm.pendingSharedFileURLs.count == 1 ? "" : "s")",
                icon: "arrow.up.circle.fill"
            ) {
                let files = vm.pendingSharedFileURLs
                vm.pendingSharedFileURLs = []
                vm.enqueueLocalFiles(
                    urls: files,
                    encrypt: encryptUploads,
                    uploadQuality: uploadQuality,
                    storageSaverTarget: saverTarget,
                    albumId: selectedAlbumId.isEmpty ? nil : selectedAlbumId,
                    origin: UploadOrigin.share
                )
            }
        }
    }

    private func diagnosticBannerView(_ banner: BackupDiagnosticBanner) -> some View {
        let tint: Color = switch banner.severity {
        case .error: c.danger
        case .warning: c.warning
        case .info: c.accent
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: banner.severity == .error ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title).font(.piks(13, weight: .bold)).foregroundStyle(c.ink)
                Text(banner.detail).font(.piks(12)).foregroundStyle(c.muted)
            }
            Spacer()
        }
        .padding(12)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func uploadTaskRow(_ task: UploadTaskEntity) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: task.mediaType == "video" ? "video.fill" : "photo.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(c.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.displayName)
                        .font(.piks(13, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text("\(statusText(task)) · \(FormatUtils.formatBytes(task.fileSize))\(task.encrypt ? " · E2EE" : "")\(task.compress ? " · Saver" : "")")
                        .font(.piks(11.5))
                        .foregroundStyle(statusColor(task))
                }
                Spacer()
                if task.status == UploadTaskStatus.failed || task.status == UploadTaskStatus.pausedVaultLocked {
                    Button {
                        vm.container.database.retryTask(id: task.id)
                        vm.container.backupCoordinator.triggerQueueProcessing(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise").foregroundStyle(c.accent)
                    }
                    .buttonStyle(.plain)
                }
                if !UploadTaskStatus.isFinished(task.status) {
                    Button {
                        vm.container.database.cancelTask(id: task.id)
                    } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(c.muted)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !UploadTaskStatus.isFinished(task.status) && task.status != UploadTaskStatus.failed {
                ProgressView(value: Double(task.progress), total: 100)
                    .tint(c.accent)
            }
            if let err = task.errorMessage, !err.isEmpty, task.status == UploadTaskStatus.failed {
                Text(err).font(.piks(11)).foregroundStyle(c.danger)
            }
        }
        .padding(12)
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
    }

    private func statusText(_ task: UploadTaskEntity) -> String {
        switch task.status {
        case UploadTaskStatus.queued: return "Queued"
        case UploadTaskStatus.hashing: return "Hashing"
        case UploadTaskStatus.compressing: return "Compressing \(task.progress)%"
        case UploadTaskStatus.encrypting: return "Encrypting"
        case UploadTaskStatus.uploading: return "Uploading \(task.progress)%"
        case UploadTaskStatus.pausedVaultLocked: return "Paused (Vault locked)"
        case UploadTaskStatus.done: return "Uploaded"
        case UploadTaskStatus.duplicate: return "Duplicate skipped"
        case UploadTaskStatus.failed: return "Failed"
        case UploadTaskStatus.cancelled: return "Cancelled"
        default: return task.status
        }
    }

    private func statusColor(_ task: UploadTaskEntity) -> Color {
        switch task.status {
        case UploadTaskStatus.done: return c.success
        case UploadTaskStatus.failed: return c.danger
        case UploadTaskStatus.pausedVaultLocked: return c.warning
        default: return c.muted
        }
    }

    private func importPickedItems(_ items: [PhotosPickerItem]) async {
        importingPicker = true
        defer {
            importingPicker = false
            pickerItems = []
        }

        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_picker", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        var urls: [URL] = []
        for (i, item) in items.enumerated() {
            let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
            if isVideo, let picked = try? await item.loadTransferable(type: PickedVideoFile.self) {
                urls.append(picked.url)
            } else if let picked = try? await item.loadTransferable(type: PickedImageFile.self) {
                urls.append(picked.url)
            } else if let data = try? await item.loadTransferable(type: Data.self) {
                let ext = isVideo ? "mp4" : "jpg"
                let dest = stagingDir.appendingPathComponent("pick_\(Int(Date().timeIntervalSince1970))_\(i).\(ext)")
                if (try? data.write(to: dest)) != nil {
                    urls.append(dest)
                }
            }
        }
        if !urls.isEmpty {
            vm.enqueueLocalFiles(
                urls: urls,
                encrypt: encryptUploads,
                uploadQuality: uploadQuality,
                storageSaverTarget: saverTarget,
                albumId: selectedAlbumId.isEmpty ? nil : selectedAlbumId,
                origin: UploadOrigin.manual
            )
        }
    }
}

private struct PickedVideoFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_picker", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let base = (received.file.lastPathComponent as NSString).deletingPathExtension
            let dest = dir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

private struct PickedImageFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { file in
            SentTransferredFile(file.url)
        } importing: { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_picker", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "jpg" : received.file.pathExtension
            let base = (received.file.lastPathComponent as NSString).deletingPathExtension
            let dest = dir.appendingPathComponent("\(base)_\(UUID().uuidString.prefix(6)).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Self(url: dest)
        }
    }
}

private struct LocalFilePreviewTile: View {
    let url: URL
    @State private var thumb: UIImage?

    var body: some View {
        ZStack {
            Color.gray.opacity(0.2)
            if let thumb {
                Image(uiImage: thumb).resizable().scaledToFill()
            } else {
                Image(systemName: "doc.fill").foregroundStyle(.secondary)
            }
        }
        .frame(width: 68, height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task {
            let ext = url.pathExtension.lowercased()
            if ["mp4", "mov", "m4v"].contains(ext) {
                let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 160, height: 160)
                if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)) {
                    thumb = UIImage(cgImage: cg)
                }
            } else if let data = try? Data(contentsOf: url) {
                thumb = MediaPrefetcher.decodeImage(from: data, maxPixelSize: 160)
            }
        }
    }
}
