import SwiftUI
import Photos
import UIKit
import PiksCore

/// On-device folder & local photo browser with live Piks Cloud sync status badges
/// and one-tap folder / single-item Sync to Piks.
public struct OnDeviceGalleryView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var previewAsset: ScannedDeviceAsset? = nil

    private var enabledBucketIds: Set<String> {
        Set(vm.savedBackupFolders.filter(\.enabled).map(\.bucketId))
    }

    private var hasPermission: Bool {
        authStatus == .authorized || authStatus == .limited
    }

    public var body: some View {
        Group {
            if !hasPermission {
                permissionGate
            } else if let folder = vm.selectedOnDeviceFolder {
                folderDetailView(folder)
            } else {
                foldersOverview
            }
        }
        .onAppear {
            authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if hasPermission && vm.deviceFolders.isEmpty && !vm.loadingFolders {
                Task { await vm.loadDeviceFolders() }
            }
        }
        .sheet(item: $previewAsset) { asset in
            localAssetPreviewSheet(asset)
                .environment(\.piksColors, c)
        }
    }

    // MARK: - Permission Gate

    private var permissionGate: some View {
        VStack {
            Spacer()
            PiksCard {
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 36))
                        .foregroundStyle(c.accent)
                    Text("Browse On-Device Folders")
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("Allow photo library access to browse your local folders and Favorites, view Piks Cloud sync status, and sync directly to Piks.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)
                        .multilineTextAlignment(.center)
                    PiksPrimaryButton(title: "Grant Photo Access", icon: "checkmark.shield") {
                        Task {
                            vm.container.appLockManager.suppressNextLockOnce()
                            let next = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                            authStatus = next
                            if next == .authorized || next == .limited {
                                await vm.loadDeviceFolders()
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 20)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Folders Overview

    private var foldersOverview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Device Folders")
                            .font(.piks(16, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text("Tap a folder to browse or toggle Sync to back up to Piks")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                    Button {
                        PiksHaptics.tap()
                        Task { await vm.loadDeviceFolders() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(c.accent)
                            .frame(width: 34, height: 34)
                    }
                    .disabled(vm.loadingFolders)
                }
                .padding(.horizontal, 4)

                if vm.loadingFolders && vm.deviceFolders.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(c.accent)
                        Spacer()
                    }
                    .padding(.vertical, 40)
                } else if vm.deviceFolders.isEmpty {
                    Text("No device folders found.")
                        .font(.piks(13.5))
                        .foregroundStyle(c.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 40)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(vm.deviceFolders) { folder in
                            folderRow(folder)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .refreshable {
            await vm.loadDeviceFolders()
        }
    }

    private func folderRow(_ folder: DeviceMediaFolder) -> some View {
        let isAutoSynced = enabledBucketIds.contains(folder.bucketId)
        let folderIds = vm.onDeviceFolderAssetIds[folder.bucketId] ?? []
        let syncedCount = folderIds.intersection(vm.backedUpLocalIds).count
        let allSynced = folder.itemCount > 0 && syncedCount >= folder.itemCount
        let isFavorites = folder.displayName.caseInsensitiveCompare("Favorites") == .orderedSame

        return PiksCard {
            HStack(spacing: 12) {
                Button {
                    PiksHaptics.tap()
                    Task { await vm.openOnDeviceFolder(folder) }
                } label: {
                    HStack(spacing: 12) {
                        ZStack(alignment: .topTrailing) {
                            LocalPhotoAssetThumb(localIdentifier: folder.coverAssetLocalId, size: CGSize(width: 120, height: 120))
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            if isFavorites {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color(hex: 0xFF4D6D))
                                    .padding(4)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Circle())
                                    .padding(3)
                            }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(folder.displayName)
                                .font(.piks(14.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                                .lineLimit(1)
                            Text("\(folder.itemCount) item\(folder.itemCount == 1 ? "" : "s") · \(folder.relativePath)")
                                .font(.piks(11.5))
                                .foregroundStyle(c.subtle)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                Image(systemName: allSynced ? "checkmark.icloud.fill" : (syncedCount > 0 ? "icloud.and.arrow.up" : "icloud.slash"))
                                    .font(.system(size: 11, weight: .semibold))
                                Text(
                                    folder.itemCount == 0
                                        ? "Empty"
                                        : allSynced
                                            ? "Synced to Piks"
                                            : syncedCount > 0
                                                ? "\(syncedCount) / \(folder.itemCount) synced"
                                                : "On device only"
                                )
                                .font(.piks(11, weight: .medium))
                            }
                            .foregroundStyle(allSynced ? c.success : (syncedCount > 0 ? c.accent : c.subtle))
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                VStack(spacing: 2) {
                    Toggle("", isOn: Binding(
                        get: { isAutoSynced },
                        set: { enabled in vm.setOnDeviceFolderAutoSync(folder, enabled: enabled) }
                    ))
                    .labelsHidden()
                    .tint(c.accent)
                    Text(isAutoSynced ? "Synced" : "Sync")
                        .font(.piks(10.5, weight: .medium))
                        .foregroundStyle(isAutoSynced ? c.accent : c.subtle)
                }
            }
        }
    }

    // MARK: - Folder Detail View

    private func folderDetailView(_ folder: DeviceMediaFolder) -> some View {
        let items = vm.onDeviceFolderItems
        let syncedCount = items.filter { vm.backedUpLocalIds.contains($0.localIdentifier) }.count
        let unsyncedCount = max(0, items.count - syncedCount)
        let isAutoSynced = enabledBucketIds.contains(folder.bucketId)
        let cols = [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)]

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    PiksHaptics.tap()
                    vm.closeOnDeviceFolder()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .frame(width: 34, height: 34)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.displayName)
                        .font(.piks(15.5, weight: .bold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text("\(syncedCount) of \(items.count) synced to Piks")
                        .font(.piks(12))
                        .foregroundStyle(unsyncedCount == 0 && !items.isEmpty ? c.success : c.muted)
                }
                Spacer()
                if unsyncedCount > 0 {
                    Button {
                        PiksHaptics.tap()
                        vm.syncOnDeviceFolderToPiks(folder)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "icloud.and.arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Sync (\(unsyncedCount))")
                                .font(.piks(12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(c.accent)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-sync folder to Piks")
                        .font(.piks(13.5, weight: .medium))
                        .foregroundStyle(c.ink)
                    Text(isAutoSynced ? "New items sync automatically" : "Keep this folder backed up to Piks Cloud")
                        .font(.piks(11.5))
                        .foregroundStyle(c.subtle)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { isAutoSynced },
                    set: { enabled in vm.setOnDeviceFolderAutoSync(folder, enabled: enabled) }
                ))
                .labelsHidden()
                .tint(c.accent)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(c.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if vm.loadingOnDeviceFolderItems {
                Spacer()
                ProgressView().tint(c.accent)
                Spacer()
            } else if items.isEmpty {
                Spacer()
                Text("This folder is empty.")
                    .font(.piks(13.5))
                    .foregroundStyle(c.muted)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 4) {
                        ForEach(items) { asset in
                            let isSynced = vm.backedUpLocalIds.contains(asset.localIdentifier)
                            let isSyncing = !isSynced && vm.activeUploadLocalIds.contains(asset.localIdentifier)
                            localMediaTile(asset: asset, isSynced: isSynced, isSyncing: isSyncing)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func localMediaTile(asset: ScannedDeviceAsset, isSynced: Bool, isSyncing: Bool) -> some View {
        Button {
            PiksHaptics.tick()
            previewAsset = asset
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    LocalPhotoAssetThumb(localIdentifier: asset.localIdentifier, size: CGSize(width: 260, height: 260))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .topLeading) {
                    Image(systemName: isSynced ? "checkmark.icloud.fill" : (isSyncing ? "icloud.and.arrow.up" : "icloud.slash"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(
                            isSynced
                                ? Color(hex: 0x0D9488).opacity(0.85)
                                : (isSyncing ? c.accent.opacity(0.85) : Color.black.opacity(0.45))
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .padding(5)
                }
                .overlay(alignment: .bottomTrailing) {
                    if asset.mediaType == "video" {
                        HStack(spacing: 2) {
                            Image(systemName: "play.fill").font(.system(size: 8.5))
                            Text(FormatUtils.formatDuration(asset.durationSec)).font(.piks(10, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Single-Item Local Preview Sheet

    private func localAssetPreviewSheet(_ asset: ScannedDeviceAsset) -> some View {
        let isSynced = vm.backedUpLocalIds.contains(asset.localIdentifier)
        let isSyncing = !isSynced && vm.activeUploadLocalIds.contains(asset.localIdentifier)
        return NavigationStack {
            VStack(spacing: 14) {
                LocalPhotoAssetThumb(localIdentifier: asset.localIdentifier, size: CGSize(width: 900, height: 900), contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                    .background(c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 6) {
                    Text(asset.displayName)
                        .font(.piks(14.5, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Image(systemName: isSynced ? "checkmark.icloud.fill" : (isSyncing ? "icloud.and.arrow.up" : "icloud.slash"))
                            .foregroundStyle(isSynced ? c.success : (isSyncing ? c.accent : c.muted))
                        Text(
                            isSynced
                                ? "Synced to Piks Cloud"
                                : isSyncing
                                    ? "Syncing to Piks Cloud…"
                                    : "On device only"
                        )
                        .font(.piks(13, weight: .medium))
                        .foregroundStyle(isSynced ? c.success : (isSyncing ? c.accent : c.muted))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !isSynced && !isSyncing {
                    PiksPrimaryButton(title: "Sync to Piks", icon: "icloud.and.arrow.up") {
                        vm.syncOnDeviceAssetsToPiks([asset])
                        previewAsset = nil
                    }
                } else {
                    PiksSecondaryButton(title: "Close", icon: "xmark") {
                        previewAsset = nil
                    }
                }
                Spacer()
            }
            .padding(20)
            .background(c.surface)
            .navigationTitle("On Device Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { previewAsset = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Fast PhotoKit thumbnail loader for On-Device folders and grid items.
private struct LocalPhotoAssetThumb: View {
    @Environment(\.piksColors) private var c
    let localIdentifier: String?
    let size: CGSize
    var contentMode: ContentMode = .fill

    @State private var image: UIImage? = nil

    var body: some View {
        ZStack {
            c.surfaceSubtle
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(c.subtle)
            }
        }
        .clipped()
        .task(id: localIdentifier) {
            guard let id = localIdentifier else { return }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
            guard let asset = assets.firstObject else { return }
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: contentMode == .fit ? .aspectFit : .aspectFill,
                options: opts
            ) { img, _ in
                if let img {
                    Task { @MainActor in
                        self.image = img
                    }
                }
            }
        }
    }
}
