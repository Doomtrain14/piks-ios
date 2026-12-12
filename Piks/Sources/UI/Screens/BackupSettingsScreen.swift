import SwiftUI
import PiksCore

/// Auto Backup & Free Up Device Space screen matching Android's BackupSettingsScreen 1:1.
public struct BackupSettingsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var confirmCleanup = false

    private var cfg: BackupSettings { vm.settings.backupSettings }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Auto Backup")
                    .font(.piks(20, weight: .bold))
                    .foregroundStyle(c.ink)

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
                                ForEach(vm.sortedAlbums) { album in
                                    Text(album.name).tag(album.id)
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
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(folder.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink)
                                    Text("\(folder.itemCount) item\(folder.itemCount == 1 ? "" : "s")")
                                        .font(.piks(11.5))
                                        .foregroundStyle(c.muted)
                                }
                            }
                            .tint(c.accent)
                        }
                    }
                }

                // Free Up Device Space
                PiksCard {
                    Label("Free Up Device Space", systemImage: "sparkles.rectangle.stack")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("Safely remove local iPhone copies of photos and videos already confirmed backed up to Piks.")
                        .font(.piks(12.5))
                        .foregroundStyle(c.muted)

                    PiksSecondaryButton(
                        title: vm.scanningLocalCleanup ? "Scanning..." : "Scan Reclaimable Media",
                        icon: "magnifyingglass"
                    ) {
                        Task { await vm.scanLocalCleanup() }
                    }

                    if !vm.localCleanupScan.items.isEmpty {
                        Text("Found \(vm.localCleanupScan.items.count) backed-up items (\(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))) on this iPhone.")
                            .font(.piks(13, weight: .semibold))
                            .foregroundStyle(c.accent)

                        PiksPrimaryButton(
                            title: "Free Up \(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))",
                            icon: "trash",
                            danger: true
                        ) {
                            confirmCleanup = true
                        }
                    } else if vm.localCleanupScan.scannedCount > 0 {
                        Text("Your iPhone is clean — no duplicate local copies to remove.")
                            .font(.piks(12.5))
                            .foregroundStyle(c.success)
                    }

                    if let prog = vm.localCleanupProgress {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Cleaning \(prog.processed)/\(prog.total) · Freed \(FormatUtils.formatBytes(prog.freedBytes))")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.ink)
                            ProgressView(value: Double(prog.processed), total: Double(max(1, prog.total)))
                                .tint(c.accent)
                        }
                    }

                    if let sum = vm.localCleanupSummary {
                        Text("Removed \(sum.deletedCount) local items (\(FormatUtils.formatBytes(sum.freedBytes)) freed).")
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.success)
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
        .alert("Remove local copies?", isPresented: $confirmCleanup) {
            Button("Cancel", role: .cancel) {}
            Button("Free Up Space", role: .destructive) {
                Task { await vm.runLocalCleanup() }
            }
        } message: {
            Text("iOS will ask you to confirm deleting \(vm.localCleanupScan.items.count) backed-up photos/videos from your iPhone. Your Piks server copies remain untouched.")
        }
    }
}
