import SwiftUI
import UIKit
import Photos
import PiksCore

/// Background Auto-Backup screen matching Android's BackupSettingsScreen 1:1.
public struct BackupSettingsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    private var cfg: BackupSettings { vm.settings.backupSettings }

    public var body: some View {
        Form {
            if let banner = vm.backupDiagnosticBanner {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundStyle(c.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(banner.title).font(.piks(13, weight: .bold)).foregroundStyle(c.ink)
                            Text(banner.detail).font(.piks(12)).foregroundStyle(c.muted)
                        }
                    }
                    .listRowBackground(c.warningSoft)
                }
            }

            // Master Toggle & Status
            Section {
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
                            .font(.piks(11.5))
                            .foregroundStyle(c.subtle)
                    }
                }
                .tint(c.accent)

                HStack(spacing: 10) {
                    Button {
                        PiksHaptics.tap()
                        vm.triggerManualBackupScan()
                    } label: {
                        Label("Scan & Back Up", systemImage: "arrow.triangle.2.circlepath")
                            .font(.piks(13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        PiksHaptics.tap()
                        vm.showUploadSheet = true
                    } label: {
                        Label("Queue", systemImage: "list.bullet")
                            .font(.piks(13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 2)
            }

            // iOS Background Sync Health & Diagnostics
            Section("Background Sync Health") {
                let bgRefreshStatus = UIApplication.shared.backgroundRefreshStatus
                let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Background App Refresh")
                            .font(.piks(.subheadline, weight: .medium))
                            .foregroundStyle(c.ink)
                        Text(
                            bgRefreshStatus == .available
                                ? "Enabled — Piks uploads new photos periodically in the background"
                                : "Disabled in iOS Settings — background backup will pause when Piks closes"
                        )
                        .font(.piks(.caption))
                        .foregroundStyle(bgRefreshStatus == .available ? c.muted : c.warning)
                    }
                    Spacer()
                    if bgRefreshStatus == .available {
                        Text("Active")
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.success)
                    } else {
                        Button("Enable") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .font(.piks(.caption, weight: .semibold))
                    }
                }
                if lowPower {
                    HStack(spacing: 8) {
                        Image(systemName: "battery.25percent")
                            .foregroundStyle(c.warning)
                        Text("Low Power Mode is on — iOS pauses background uploads until Low Power Mode is turned off.")
                            .font(.piks(.caption))
                            .foregroundStyle(c.warning)
                    }
                }
                if vm.settings.lastBackgroundRunEpochMs > 0 {
                    let bgDate = Date(timeIntervalSince1970: TimeInterval(vm.settings.lastBackgroundRunEpochMs) / 1000.0)
                    HStack {
                        Text("Last background sync")
                            .font(.piks(.footnote))
                            .foregroundStyle(c.muted)
                        Spacer()
                        Text("\(bgDate.formatted(.relative(presentation: .named))) · \(vm.settings.lastBackgroundUploadedCount) uploaded")
                            .font(.piks(.caption, weight: .medium))
                            .foregroundStyle(c.ink)
                    }
                }
            }

            // Conditions & Encryption
            Section("Backup Rules") {
                Toggle("Wi-Fi only", isOn: Binding(
                    get: { cfg.wifiOnly },
                    set: { v in vm.settings.updateBackupSettings { $0.wifiOnly = v } }
                )).tint(c.accent)

                Toggle("Only while charging", isOn: Binding(
                    get: { cfg.chargingOnly },
                    set: { v in vm.settings.updateBackupSettings { $0.chargingOnly = v } }
                )).tint(c.accent)

                Toggle("Pause when battery low (<15%)", isOn: Binding(
                    get: { cfg.batteryNotLow },
                    set: { v in vm.settings.updateBackupSettings { $0.batteryNotLow = v } }
                )).tint(c.accent)

                Toggle("Include videos", isOn: Binding(
                    get: { cfg.includeVideos },
                    set: { v in vm.settings.updateBackupSettings { $0.includeVideos = v } }
                )).tint(c.accent)

                if vm.vault.status != .notSetup {
                    if vm.user?.requireEncryption ?? true {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Encrypt backed-up items (PIKS1)")
                                    .font(.piks(14, weight: .medium))
                                    .foregroundStyle(c.ink)
                                Text("Always on for all backups (managed by server admin)")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.subtle)
                            }
                            Spacer()
                            Text("Enforced")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.success)
                        }
                    } else {
                        Toggle("Encrypt backed-up items (PIKS1)", isOn: Binding(
                            get: { cfg.encryptAutoBackup },
                            set: { v in
                                vm.settings.updateBackupSettings { $0.encryptAutoBackup = v }
                                if v && vm.vault.isUnlocked() {
                                    vm.vault.enableBackgroundKeyPersistence()
                                }
                            }
                        )).tint(c.accent)
                    }
                }
            }

            // Upload Quality (Storage Saver vs Original)
            Section {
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
                    Picker("Target Album", selection: Binding(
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
            } header: {
                Text("Upload Quality & Destination")
            } footer: {
                Text("Storage Saver caps photos at 16 MP (JPEG 82%) and transcodes videos to 1080p H.264.")
            }

            // Device iOS Albums to Back Up
            Section {
                if vm.loadingFolders {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if vm.deviceFolders.isEmpty {
                    Text("Grant Photos access to select albums for Auto Backup.")
                        .font(.piks(12.5))
                        .foregroundStyle(c.muted)
                    Button {
                        Task { await vm.requestPhotosPermissionAndEnableDefaultFolders() }
                    } label: {
                        Label("Grant Photos Access", systemImage: "photo.on.rectangle")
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
            } header: {
                HStack {
                    Text("iOS Photo Albums")
                    Spacer()
                    Button("Refresh") {
                        PiksHaptics.tap()
                        Task { await vm.loadDeviceFolders() }
                    }
                    .font(.caption)
                    .textCase(nil)
                }
            }

            // iOS Background Reliability Note
            Section("Background Reliability") {
                Label {
                    Text("iOS schedules BGProcessingTask & BGAppRefreshTask automatically when Background App Refresh is enabled and best while charging on Wi-Fi. Keep Piks open briefly for very large initial backups.")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                } icon: {
                    Image(systemName: "battery.100percent.bolt")
                        .foregroundStyle(c.accent)
                }
            }
        }
        .scrollContentBackground(.hidden)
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
                        .font(.piks(16))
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
