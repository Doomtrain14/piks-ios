import SwiftUI
import Photos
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
    @State private var showVaultPromptAlert = false
    @State private var showCancelShareConfirm = false

    private var hasPendingShared: Bool {
        !vm.pendingSharedFileURLs.isEmpty
    }

    private var uploadableAlbums: [AlbumSummary] {
        vm.sortedAlbums + vm.sortedSharedAlbums.filter(\.canUpload)
    }

    private var needsVaultActionForEncrypt: Bool {
        encryptUploads && !vm.vault.isUnlocked()
    }

    private func triggerConfirmSharedUpload() {
        guard hasPendingShared else { return }
        if needsVaultActionForEncrypt {
            showVaultPromptAlert = true
            return
        }
        PiksHaptics.success()
        vm.confirmSharedInboxUpload(
            encrypt: encryptUploads,
            uploadQuality: uploadQuality,
            storageSaverTarget: saverTarget,
            albumId: selectedAlbumId.isEmpty ? nil : selectedAlbumId
        )
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Segmented Transfers Switcher (hidden while confirming an incoming shared upload)
                    if !hasPendingShared {
                        Picker("Transfers", selection: $vm.activeTransfersTab) {
                            Text("Uploads (\(vm.uploadQueue.count))").tag(TransfersTab.uploads)
                            Text("Downloads (\(vm.downloadQueue.count))").tag(TransfersTab.downloads)
                        }
                        .pickerStyle(.segmented)
                    }

                    if !hasPendingShared && vm.activeTransfersTab == .downloads {
                        downloadsTabContent
                    } else {
                        uploadsTabContent
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if hasPendingShared {
                    VStack(spacing: 0) {
                        Divider().overlay(c.border)
                        HStack(spacing: 10) {
                            PiksSecondaryButton(title: "Cancel", danger: true) {
                                PiksHaptics.tap()
                                showCancelShareConfirm = true
                            }
                            PiksPrimaryButton(
                                title: "Upload \(vm.pendingSharedFileURLs.count)",
                                icon: "arrow.up.circle.fill"
                            ) {
                                triggerConfirmSharedUpload()
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(c.surface)
                    }
                }
            }
            .navigationTitle(hasPendingShared ? "Confirm Upload" : "Transfers")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasPendingShared)
            .toolbar {
                if !hasPendingShared {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .onAppear {
                // Always default per-upload encryption to the user's main app setting (session-only override)
                encryptUploads = (vm.user?.requireEncryption ?? true) ? true : (vm.user?.encryptByDefault == true)
                uploadQuality = vm.settings.backupSettings.uploadQuality
                saverTarget = vm.settings.backupSettings.storageSaverTarget
                selectedAlbumId = vm.selectedAlbumId ?? ""
            }
            .alert(
                "Cancel Shared Upload?",
                isPresented: $showCancelShareConfirm
            ) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard", role: .destructive) {
                    vm.discardIncomingSharedFiles()
                    dismiss()
                }
            } message: {
                let count = vm.pendingSharedFileURLs.count
                Text("Discard \(count) staged shared \(count == 1 ? "item" : "items")? They will not be uploaded to Piks.")
            }
            .alert(
                vm.vault.status == .notSetup ? "Set Up Encryption Vault?" : "Unlock Encryption Vault?",
                isPresented: $showVaultPromptAlert
            ) {
                if !(vm.user?.requireEncryption ?? true) {
                    Button("Upload Unencrypted") {
                        encryptUploads = false
                    }
                } else {
                    Button("Cancel", role: .cancel) {}
                }
                Button(vm.vault.status == .notSetup ? "Set Up Vault" : "Unlock Vault") {
                    if vm.vault.status == .notSetup {
                        vm.presentSheetAfterDismiss(.vaultSetup)
                    } else {
                        dismiss()
                        vm.showVaultUnlock = true
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    vm.vault.status == .notSetup
                        ? "Zero-knowledge encryption requires setting up your Vault passphrase first."
                        : "Your Vault is currently locked. Unlock it to encrypt uploads on-device with PIKS1."
                )
            }
        }
    }

    @ViewBuilder
    private var uploadsTabContent: some View {
        // Incoming Share-to-Piks Import Progress or Confirmation Banner
        if vm.importingSharedInbox && vm.pendingSharedFileURLs.isEmpty {
            PiksCard {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Importing shared media…")
                        .font(.piks(14, weight: .semibold))
                        .foregroundStyle(c.ink)
                    Spacer()
                }
            }
        } else if !vm.pendingSharedFileURLs.isEmpty {
            incomingShareConfirmationCard
        }

        // Compact 1-row session options bar (this upload only) + Pick Media CTA
        VStack(alignment: .leading, spacing: 10) {
            uploadOptionsForm

            if vm.pendingSharedFileURLs.isEmpty {
                if needsVaultActionForEncrypt {
                    Button {
                        PiksHaptics.tap()
                        showVaultPromptAlert = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: vm.vault.status == .notSetup ? "key.fill" : "lock.open.fill")
                                .font(.piks(14, weight: .semibold))
                            Text(vm.vault.status == .notSetup ? "Set Up Vault to Upload Encrypted" : "Unlock Vault to Upload Encrypted")
                                .font(.piks(14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(c.warning)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                } else {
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
                                Image(systemName: "photo.badge.plus").font(.piks(14, weight: .semibold))
                            }
                            Text(importingPicker ? "Preparing selected media..." : "Choose from Photo Library")
                                .font(.piks(14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(c.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .onChange(of: pickerItems) { _, items in
                        guard !items.isEmpty else { return }
                        Task { await importPickedItems(items) }
                    }
                }
            }
        }

        // Diagnostic Banner
        if let banner = vm.backupDiagnosticBanner {
            diagnosticBannerView(banner)
        }

        // Queue Controls & List
        HStack {
            Text("Upload Queue (\(vm.uploadQueue.count))")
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

    @ViewBuilder
    private var downloadsTabContent: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Download Queue (\(vm.downloadQueue.count))")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                if vm.activeDownloadCount > 0 {
                    Text("\(vm.activeDownloadCount) active · up to 3 concurrent downloads")
                        .font(.piks(11.5))
                        .foregroundStyle(c.muted)
                }
            }
            Spacer()
            if vm.downloadQueue.contains(where: { $0.status == .failed || $0.status == .cancelled }) {
                Button("Retry Failed") {
                    PiksHaptics.tap()
                    vm.retryFailedDownloads()
                }
                .font(.piks(12.5, weight: .semibold))
                .foregroundStyle(c.accent)
            }
            if vm.downloadQueue.contains(where: \.status.isFinished) {
                Button("Clear Done") {
                    PiksHaptics.tap()
                    vm.clearCompletedDownloads()
                }
                .font(.piks(12.5, weight: .semibold))
                .foregroundStyle(c.muted)
            }
        }

        if vm.downloadQueue.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.circle")
                    .font(.piks(32))
                    .foregroundStyle(c.subtle)
                Text("No active or recent downloads.")
                    .font(.piks(13.5, weight: .semibold))
                    .foregroundStyle(c.ink)
                Text("Save any photo or video from Lightbox or multi-select to track real-time progress here.")
                    .font(.piks(12))
                    .foregroundStyle(c.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            LazyVStack(spacing: 8) {
                ForEach(vm.downloadQueue) { task in
                    downloadTaskRow(task)
                }
            }
        }
    }

    private func downloadTaskRow(_ task: DownloadTaskItem) -> some View {
        let statusTint: Color = {
            switch task.status {
            case .completed: return c.success
            case .failed: return c.danger
            case .cancelled: return c.subtle
            default: return c.accent
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PiksMediaThumbView(
                    item: task.item,
                    prefetcher: vm.container.prefetcher,
                    vaultUnlocked: vm.vault.isUnlocked(),
                    shareKeyVersion: vm.vault.shareKeyVersion,
                    maxPixelSize: 120
                )
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.displayName)
                        .font(.piks(13, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    let pctText = task.status.isActive ? " \(task.progress)%" : ""
                    Text("\(task.stage)\(pctText)\(task.fileSize > 0 ? " · \(FormatUtils.formatBytes(task.fileSize))" : "")\(task.item.isEncrypted ? " · E2EE" : "")")
                        .font(.piks(11.5))
                        .foregroundStyle(statusTint)
                        .lineLimit(1)
                }
                Spacer()
                if task.status == .completed {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(c.success)
                } else if task.status == .failed || task.status == .cancelled {
                    Button {
                        PiksHaptics.tap()
                        vm.retryDownload(id: task.id)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(c.accent)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        PiksHaptics.tap()
                        vm.cancelDownload(id: task.id)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(c.muted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }

            if task.status.isActive {
                ProgressView(value: Double(task.progress), total: 100)
                    .tint(c.accent)
            }
            if let err = task.errorMessage, !err.isEmpty, task.status == .failed {
                Text(err)
                    .font(.piks(11.5))
                    .foregroundStyle(c.danger)
            }
        }
        .padding(12)
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
    }

    private enum UploadQualityOption: Hashable {
        case original
        case saverPhotos
        case saverVideos
        case saverBoth
    }

    private var qualityOptionBinding: Binding<UploadQualityOption> {
        Binding(
            get: {
                if uploadQuality == .original { return .original }
                switch saverTarget {
                case .imagesOnly: return .saverPhotos
                case .videosOnly: return .saverVideos
                case .both: return .saverBoth
                }
            },
            set: { next in
                switch next {
                case .original:
                    uploadQuality = .original
                case .saverPhotos:
                    uploadQuality = .storageSaver
                    saverTarget = .imagesOnly
                case .saverVideos:
                    uploadQuality = .storageSaver
                    saverTarget = .videosOnly
                case .saverBoth:
                    uploadQuality = .storageSaver
                    saverTarget = .both
                }
            }
        )
    }

    private var qualityChipLabel: String {
        if uploadQuality == .original { return "Original" }
        switch saverTarget {
        case .imagesOnly: return "Saver: Photos"
        case .videosOnly: return "Saver: Videos"
        case .both: return "Saver: Both"
        }
    }

    private var selectedAlbumChipLabel: String {
        if let alb = uploadableAlbums.first(where: { $0.id == selectedAlbumId }) {
            return alb.name
        }
        return "No album"
    }

    private var uploadOptionsForm: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // When admin enforces encryption, hide any option to turn encryption off;
                // only surface an Unlock Vault chip if the Vault is currently locked.
                let encryptionRequired = vm.user?.requireEncryption ?? true
                if !encryptionRequired {
                    Button {
                        PiksHaptics.tick()
                        let next = !encryptUploads
                        encryptUploads = next
                        if next && !vm.vault.isUnlocked() {
                            showVaultPromptAlert = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: encryptUploads ? "lock.shield.fill" : "lock.shield")
                                .font(.piks(12.5, weight: .semibold))
                            Text(encryptUploads ? (vm.vault.isUnlocked() ? "Encrypted" : "Encrypt (Locked)") : "Standard")
                                .font(.piks(12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(
                            encryptUploads
                                ? (vm.vault.isUnlocked() ? c.accentInk : c.warning)
                                : c.muted
                        )
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            encryptUploads
                                ? (vm.vault.isUnlocked() ? c.accentSoft : c.warningSoft)
                                : c.surfaceSubtle
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(
                                encryptUploads
                                    ? (vm.vault.isUnlocked() ? c.accent.opacity(0.4) : c.warning.opacity(0.45))
                                    : c.border,
                                lineWidth: 1
                            )
                        )
                    }
                    .buttonStyle(.plain)
                } else if !vm.vault.isUnlocked() {
                    Button {
                        PiksHaptics.tick()
                        showVaultPromptAlert = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.shield.fill")
                                .font(.piks(12.5, weight: .semibold))
                            Text("Unlock Vault")
                                .font(.piks(12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(c.warning)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(c.warningSoft)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(c.warning.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                // Compact Quality + Saver Target menu chip (native Picker keeps checkmarks cleanly aligned)
                Menu {
                    Picker("Upload Quality", selection: qualityOptionBinding) {
                        Text("Original").tag(UploadQualityOption.original)
                        Text("Saver: Photos").tag(UploadQualityOption.saverPhotos)
                        Text("Saver: Videos").tag(UploadQualityOption.saverVideos)
                        Text("Saver: Both").tag(UploadQualityOption.saverBoth)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.piks(12))
                        Text(qualityChipLabel).font(.piks(12, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.piks(9.5, weight: .bold))
                    }
                    .foregroundStyle(c.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(c.surfaceSubtle)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(c.border, lineWidth: 1))
                }

                // Compact Target Album menu chip (native Picker keeps checkmarks cleanly aligned)
                if !uploadableAlbums.isEmpty {
                    Menu {
                        Picker("Target Album", selection: $selectedAlbumId) {
                            Text("Library only").tag("")
                            ForEach(uploadableAlbums) { album in
                                Text(album.isSharedWithMe ? "\(album.name) (Shared)" : album.name).tag(album.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.stack").font(.piks(12))
                            Text(selectedAlbumChipLabel).font(.piks(12, weight: .semibold)).lineLimit(1)
                            Image(systemName: "chevron.down").font(.piks(9.5, weight: .bold))
                        }
                        .foregroundStyle(selectedAlbumId.isEmpty ? c.muted : c.accentInk)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(selectedAlbumId.isEmpty ? c.surfaceSubtle : c.accentSoft)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(
                                selectedAlbumId.isEmpty ? c.border : c.accent.opacity(0.4),
                                lineWidth: 1
                            )
                        )
                    }
                }
            }
        }
    }

    private var incomingShareConfirmationCard: some View {
        PiksCard {
            HStack {
                Label(
                    "Ready to upload \(vm.pendingSharedFileURLs.count) shared \(vm.pendingSharedFileURLs.count == 1 ? "item" : "items")",
                    systemImage: "square.and.arrow.down.on.square.fill"
                )
                .font(.piks(14.5, weight: .bold))
                .foregroundStyle(c.accent)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.pendingSharedFileURLs, id: \.self) { url in
                        LocalFilePreviewTile(url: url)
                    }
                }
            }

            Text("Review encryption, quality, and album below, then tap Upload.")
                .font(.piks(12))
                .foregroundStyle(c.muted)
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
            HStack(spacing: 10) {
                UploadTaskThumbnailView(task: task)
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.displayName)
                        .font(.piks(13, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text("\(statusText(task))\(task.fileSize > 0 ? " · \(FormatUtils.formatBytes(task.fileSize))" : "")\(task.encrypt ? " · E2EE" : "")\(task.compress ? " · Saver" : "")")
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
                Text(err).font(.piks(11.5)).foregroundStyle(c.danger)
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

private struct UploadTaskThumbnailView: View {
    @Environment(\.piksColors) private var c
    let task: UploadTaskEntity
    @State private var image: UIImage? = nil

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
                .background(c.surfaceSubtle)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: task.mediaType == "video" ? "video.fill" : "photo.fill")
                            .font(.piks(16))
                            .foregroundStyle(c.accent)
                    }
                }
                .clipped()

            if task.mediaType == "video" && image != nil {
                Image(systemName: "play.fill")
                    .font(.piks(8, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(.black.opacity(0.65))
                    .clipShape(Circle())
                    .padding(3)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
        .task(id: task.uriString) {
            image = await loadThumb()
        }
    }

    private func loadThumb() async -> UIImage? {
        if task.uriString.hasPrefix("phasset://") {
            let lid = String(task.uriString.dropFirst("phasset://".count))
            return await loadPhotoKitThumbnail(localId: lid, targetPx: 120)
        }
        if let lid = task.assetLocalId, !lid.isEmpty {
            if let img = await loadPhotoKitThumbnail(localId: lid, targetPx: 120) {
                return img
            }
        }
        let fileURL: URL? = {
            if let u = URL(string: task.uriString), u.isFileURL, FileManager.default.fileExists(atPath: u.path) {
                return u
            }
            if FileManager.default.fileExists(atPath: task.uriString) {
                return URL(fileURLWithPath: task.uriString)
            }
            return nil
        }()
        guard let url = fileURL else { return nil }
        if task.mediaType == "video" {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 140, height: 140)
            if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)) {
                return UIImage(cgImage: cg)
            }
            return nil
        }
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return MediaPrefetcher.decodeImage(from: data, maxPixelSize: 140)
        }.value
    }

    private func loadPhotoKitThumbnail(localId: String, targetPx: CGFloat) async -> UIImage? {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        return await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            opts.isSynchronous = false
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: targetPx, height: targetPx),
                contentMode: .aspectFill,
                options: opts
            ) { img, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !resumed && (img != nil || !isDegraded) {
                    resumed = true
                    cont.resume(returning: img)
                }
            }
        }
    }
}
