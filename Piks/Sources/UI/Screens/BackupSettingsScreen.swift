import SwiftUI
import Photos
import PiksCore

/// Background Auto-Backup screen matching Android's BackupSettingsScreen 1:1.
public struct BackupSettingsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    private var cfg: BackupSettings { vm.settings.backupSettings }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Button {
                        PiksHaptics.tap()
                        vm.navigate(to: .settings)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(c.ink)
                            .frame(width: 32, height: 32)
                            .background(c.surfaceSubtle)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    Text("Auto Backup")
                        .font(.piks(20, weight: .bold))
                        .foregroundStyle(c.ink)
                }

                if let banner = vm.backupDiagnosticBanner {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundStyle(c.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(banner.title).font(.piks(13, weight: .bold)).foregroundStyle(c.ink)
                            Text(banner.detail).font(.piks(12)).foregroundStyle(c.muted)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(c.warningSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                // Master Toggle & Status
                PiksCard {
                    Toggle(isOn: Binding(
                        get: { cfg.autoBackupEnabled },
                        set: { enabled in
                            vm.settings.updateBackupSettings { $0.autoBackupEnabled = enabled }
                            if enabled {
                                Task { await vm.requestPhotosPermissionAndEnableDefaultFolders() }
                            } else {
                                vm.container.mediaScanner.stopObserving()
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatic Backup")
                                .font(.piks(15, weight: .bold))
                                .foregroundStyle(c.ink)
                            Text("\(vm.backedUpCount) device item\(vm.backedUpCount == 1 ? "" : "s") tracked · \(vm.pendingUploadCount) queued")
                                .font(.piks(12))
                                .foregroundStyle(c.muted)
                            Text(lastScanText)
                                .font(.piks(11))
                                .foregroundStyle(c.subtle)
                        }
                    }
                    .tint(c.accent)

                    HStack(spacing: 8) {
                        PiksPrimaryButton(title: "Scan & Back Up Now", icon: "arrow.triangle.2.circlepath") {
                            vm.triggerManualBackupScan()
                        }
                        PiksSecondaryButton(title: "View Queue", icon: "list.bullet") {
                            vm.showUploadSheet = true
                        }
                    }
                }

                // Conditions & Encryption
                PiksCard {
                    Text("Backup Rules")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)

                    Toggle("Wi-Fi only", isOn: Binding(
                        get: { cfg.wifiOnly },
                        set: { v in vm.settings.updateBackupSettings { $0.wifiOnly = v } }
                    )).font(.piks(13.5)).tint(c.accent)

                    Toggle("Only while charging", isOn: Binding(
                        get: { cfg.chargingOnly },
                        set: { v in vm.settings.updateBackupSettings { $0.chargingOnly = v } }
                    )).font(.piks(13.5)).tint(c.accent)

                    Toggle("Pause when battery low (<15%)", isOn: Binding(
                        get: { cfg.batteryNotLow },
                        set: { v in vm.settings.updateBackupSettings { $0.batteryNotLow = v } }
                    )).font(.piks(13.5)).tint(c.accent)

                    Toggle("Include videos", isOn: Binding(
                        get: { cfg.includeVideos },
                        set: { v in vm.settings.updateBackupSettings { $0.includeVideos = v } }
                    )).font(.piks(13.5)).tint(c.accent)

                    if vm.vault.status != .notSetup {
                        Divider().background(c.border)
                        Toggle("Encrypt backed-up items (PIKS1)", isOn: Binding(
                            get: { cfg.encryptAutoBackup },
                            set: { v in
                                vm.settings.updateBackupSettings { $0.encryptAutoBackup = v }
                                if v && vm.vault.isUnlocked() {
                                    vm.vault.enableBackgroundKeyPersistence()
                                }
                            }
                        )).font(.piks(13.5)).tint(c.accent)

                        Toggle("Store Vault key in iOS Keychain for background backups", isOn: Binding(
                            get: { vm.vault.backgroundKeyPersisted },
                            set: { enable in
                                if enable {
                                    if !vm.vault.enableBackgroundKeyPersistence() {
                                        vm.showToast("Unlock Vault first")
                                    }
                                } else {
                                    vm.vault.disableBackgroundKeyPersistence()
                                }
                            }
                        ))
                        .font(.piks(13))
                        .tint(c.accent)
                    }
                }

                // Upload Quality (Storage Saver vs Original)
                PiksCard {
                    Text("Upload Quality")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("Storage Saver caps photos at 16 MP (JPEG 82%) and transcodes videos to 1080p H.264.")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)

                    Picker("Quality", selection: Binding(
                        get: { cfg.uploadQuality },
                        set: { q in vm.settings.updateBackupSettings { $0.uploadQuality = q } }
                    )) {
                        Text("Storage Saver").tag(UploadQuality.storageSaver)
                        Text("Original").tag(UploadQuality.original)
                    }
                    .pickerStyle(.segmented)

                    if cfg.uploadQuality == .storageSaver {
                        Picker("Apply to", selection: Binding(
                            get: { cfg.storageSaverTarget },
                            set: { t in vm.settings.updateBackupSettings { $0.storageSaverTarget = t } }
                        )) {
                            Text("Photos only").tag(StorageSaverTarget.imagesOnly)
                            Text("Videos only").tag(StorageSaverTarget.videosOnly)
                            Text("Both").tag(StorageSaverTarget.both)
                        }
                        .pickerStyle(.segmented)
                    }

                    if !vm.sortedAlbums.isEmpty {
                        HStack {
                            Text("Auto-backup Album").font(.piks(13)).foregroundStyle(c.muted)
                            Spacer()
                            Picker("Album", selection: Binding(
                                get: { cfg.targetAlbumId },
                                set: { aid in vm.settings.updateBackupSettings { $0.targetAlbumId = aid } }
                            )) {
                                Text("Library only").tag("")
                                ForEach(vm.sortedAlbums + vm.sortedSharedAlbums.filter(\.canUpload)) { album in
                                    Text(album.isSharedWithMe ? "\(album.name) (Shared)" : album.name).tag(album.id)
                                }
                            }
                            .tint(c.accent)
                        }
                    }
                }

                // Device iOS Albums to Back Up
                PiksCard {
                    HStack {
                        Text("iOS Photo Albums")
                            .font(.piks(15, weight: .bold))
                            .foregroundStyle(c.ink)
                        Spacer()
                        Button("Refresh") {
                            PiksHaptics.tap()
                            Task { await vm.loadDeviceFolders() }
                        }
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.accent)
                    }

                    if vm.loadingFolders {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else if vm.deviceFolders.isEmpty {
                        Text("Grant Photos access to select albums for Auto Backup.")
                            .font(.piks(12.5))
                            .foregroundStyle(c.muted)
                        PiksSecondaryButton(title: "Grant Photos Access", icon: "photo.on.rectangle") {
                            Task { await vm.requestPhotosPermissionAndEnableDefaultFolders() }
                        }
                    } else {
                        let enabledSet = Set(vm.savedBackupFolders.filter(\.enabled).map(\.bucketId))
                        ForEach(vm.deviceFolders) { folder in
                            Toggle(isOn: Binding(
                                get: { enabledSet.contains(folder.bucketId) },
                                set: { on in vm.toggleBackupFolder(folder, enabled: on) }
                            )) {
                                HStack(spacing: 10) {
                                    PhotoKitFolderThumbView(assetLocalId: folder.coverAssetLocalId)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(folder.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink)
                                        Text("\(folder.itemCount) item\(folder.itemCount == 1 ? "" : "s")")
                                            .font(.piks(11.5))
                                            .foregroundStyle(c.muted)
                                    }
                                }
                            }
                            .tint(c.accent)
                        }
                    }
                }

                // iOS Background Reliability Note
                PiksCard {
                    Label("iOS Background Backup Notes", systemImage: "battery.100percent.bolt")
                        .font(.piks(14, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("iOS schedules BGProcessingTask & BGAppRefreshTask automatically when Background App Refresh is enabled and best while charging on Wi-Fi. Keep Piks open briefly for very large initial backups.")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                }
            }
            .padding(14)
        }
        .background(c.canvas)
    }

    private var lastScanText: String {
        guard cfg.lastScanEpochMs > 0 else { return "Last scanned: Never" }
        let date = Date(timeIntervalSince1970: Double(cfg.lastScanEpochMs) / 1000.0)
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        return "Last scanned: \(rel.localizedString(for: date, relativeTo: Date()))"
    }
}

private struct PhotoKitFolderThumbView: View {
    @Environment(\.piksColors) private var c
    let assetLocalId: String?
    @State private var image: UIImage? = nil

    var body: some View {
        Color.clear
            .background(c.surfaceSubtle)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 16))
                        .foregroundStyle(c.subtle)
                }
            }
            .clipped()
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
            .task(id: assetLocalId) {
                guard let lid = assetLocalId, !lid.isEmpty else {
                    image = nil
                    return
                }
                let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [lid], options: nil)
                guard let asset = fetched.firstObject else { return }
                image = await withCheckedContinuation { cont in
                    let opts = PHImageRequestOptions()
                    opts.deliveryMode = .opportunistic
                    opts.resizeMode = .fast
                    opts.isNetworkAccessAllowed = false
                    var resumed = false
                    PHImageManager.default().requestImage(
                        for: asset,
                        targetSize: CGSize(width: 120, height: 120),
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
}
