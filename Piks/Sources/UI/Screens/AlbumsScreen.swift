import SwiftUI
import Photos
import PiksCore

public struct AlbumsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var photoAuthStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    private var hasPhotoPermission: Bool {
        photoAuthStatus == .authorized || photoAuthStatus == .limited
    }

    private var enabledBucketIds: Set<String> {
        Set(vm.savedBackupFolders.filter(\.enabled).map(\.bucketId))
    }

    private enum AlbumConfirmAction: Identifiable {
        case delete(AlbumSummary)
        case leave(AlbumSummary)
        var id: String {
            switch self {
            case .delete(let a): return "del_\(a.id)"
            case .leave(let a): return "leave_\(a.id)"
            }
        }
    }

    @State private var showCreateAlbum = false
    @State private var renamingAlbum: AlbumSummary? = nil
    @State private var confirmAction: AlbumConfirmAction? = nil
    @State private var revealEpoch: Int = 0
    @State private var contentWidth: CGFloat = 0

    /// Configurable base columns on iPhone; iPad and landscape fit proportionally more cards.
    private var albumGridGap: CGFloat {
        vm.settings.albumGridColumns >= 3 ? 8 : 12
    }

    private var albumCornerRadius: CGFloat {
        vm.settings.roundedGridCorners ? 10 : 0
    }

    private var albumColumns: [GridItem] {
        let count = PiksAdaptiveGrid.columns(base: vm.settings.albumGridColumns, width: contentWidth)
        return Array(repeating: GridItem(.flexible(), spacing: albumGridGap), count: count)
    }

    private var albumsRevealKey: String {
        "\(vm.settings.albumSortMode.rawValue)_\(vm.settings.albumGridColumns)_\(revealEpoch)"
    }

    public var body: some View {
        Group {
            if let deviceFolder = vm.selectedOnDeviceFolder {
                OnDeviceFolderDetailView(vm: vm, folder: deviceFolder)
            } else if vm.selectedAlbumId != nil || vm.activeSmartAlbum != nil {
                GalleryScreen(vm: vm)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Subtitle + Sort + New Album (title lives in the native NavigationStack bar)
                        HStack(spacing: 10) {
                            Text(albumHeaderSubtitle)
                                .font(.piks(13, weight: .medium))
                                .foregroundStyle(c.muted)
                            Spacer()
                            if vm.sortedAlbums.count + vm.sortedSharedAlbums.count > 1 {
                                Menu {
                                    ForEach(AlbumSortMode.allCases, id: \.self) { mode in
                                        Button {
                                            PiksHaptics.tick()
                                            vm.settings.setAlbumSortMode(mode)
                                        } label: {
                                            if vm.settings.albumSortMode == mode {
                                                Label(mode.label, systemImage: "checkmark")
                                            } else {
                                                Text(mode.label)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.up.arrow.down").font(.piks(12))
                                        Text(shortSortLabel(vm.settings.albumSortMode)).font(.piks(12, weight: .semibold))
                                    }
                                    .foregroundStyle(c.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(c.surfaceSubtle)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                                }
                            }

                            if vm.sortedAlbums.count + vm.sortedSharedAlbums.count > 0 {
                                let currentBase = min(4, max(1, vm.settings.albumGridColumns))
                                let currentShown = PiksAdaptiveGrid.columns(base: currentBase, width: contentWidth)
                                let colIconName: String = {
                                    switch currentBase {
                                    case 4: return "square.grid.3x3.fill"
                                    case 3: return "square.grid.3x2.fill"
                                    case 2: return "square.grid.2x2.fill"
                                    default: return "rectangle.grid.1x2.fill"
                                    }
                                }()
                                Button {
                                    let order = [4, 3, 2, 1]
                                    let idx = order.firstIndex(of: currentBase) ?? 0
                                    let next = order[(idx + 1) % order.count]
                                    PiksHaptics.tick()
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                                        vm.settings.setAlbumGridColumns(next)
                                    }
                                    Task { await vm.syncProfilePreferences() }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: colIconName).font(.piks(12))
                                        Text("\(currentShown)").font(.piks(12, weight: .semibold))
                                    }
                                    .foregroundStyle(c.ink)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 8)
                                    .background(c.surfaceSubtle)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                                    .contentShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Cycle album grid columns (\(currentShown))")
                            }

                            Button {
                                PiksHaptics.tap()
                                showCreateAlbum = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus").font(.piks(12, weight: .bold))
                                    Text("New Album").font(.piks(12.5, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(c.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .contentShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                        .zIndex(2)

                        // Smart Cloud Albums: Recently Uploaded & Favorites (exact same 4:3 card style + bubble-reveal animation)
                        LazyVGrid(columns: albumColumns, spacing: albumGridGap) {
                            smartCloudAlbumCard(
                                title: "Recently Uploaded",
                                count: vm.recentlyUploadedCount,
                                coverItem: vm.recentlyUploadedCover,
                                icon: "clock",
                                tint: c.accent
                            ) {
                                PiksHaptics.tap()
                                vm.openSmartAlbum(.recentlyUploaded)
                            }
                            .piksBubbleReveal(
                                itemKey: "smart_recently_uploaded",
                                revealKey: albumsRevealKey,
                                staggerIndex: 0
                            )

                            smartCloudAlbumCard(
                                title: "Favorites",
                                count: vm.favoritesCount,
                                coverItem: vm.favoritesCover,
                                icon: "heart.fill",
                                tint: Color(hex: 0xF43F5E)
                            ) {
                                PiksHaptics.tap()
                                vm.openSmartAlbum(.favorites)
                            }
                            .piksBubbleReveal(
                                itemKey: "smart_favorites",
                                revealKey: albumsRevealKey,
                                staggerIndex: 1
                            )
                        }

                        if !vm.sortedAlbums.isEmpty {
                            Text("Your Albums")
                                .font(.piks(.headline, weight: .bold))
                                .foregroundStyle(c.ink)
                                .padding(.top, 6)

                            LazyVGrid(columns: albumColumns, spacing: albumGridGap) {
                                ForEach(Array(vm.sortedAlbums.enumerated()), id: \.element.id) { idx, album in
                                    albumCard(album)
                                        .piksBubbleReveal(
                                            itemKey: album.id,
                                            revealKey: albumsRevealKey,
                                            staggerIndex: idx < 10 ? idx : 0
                                        )
                                }
                            }
                        } else if vm.sortedSharedAlbums.isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.piks(.title3))
                                    .foregroundStyle(c.muted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("No custom albums yet")
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("Tap New Album to organize trips, events, or shared collections.")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                        }

                        if !vm.sortedSharedAlbums.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "person.2")
                                    .font(.piks(.body, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                Text("Shared with me (\(vm.sortedSharedAlbums.count))")
                                    .font(.piks(.headline, weight: .bold))
                                    .foregroundStyle(c.ink)
                            }
                            .padding(.top, 8)

                            LazyVGrid(columns: albumColumns, spacing: albumGridGap) {
                                ForEach(Array(vm.sortedSharedAlbums.enumerated()), id: \.element.id) { idx, album in
                                    albumCard(album)
                                        .piksBubbleReveal(
                                            itemKey: "shared_\(album.id)",
                                            revealKey: albumsRevealKey,
                                            staggerIndex: idx < 8 ? idx : 0
                                        )
                                }
                            }
                        }

                        // On Device Folders section (clean label without icon, matching Your Albums)
                        HStack(spacing: 8) {
                            Text("On Device Folders")
                                .font(.piks(.headline, weight: .bold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            if hasPhotoPermission && !vm.deviceFolders.isEmpty {
                                Text("\(vm.deviceFolders.count)")
                                    .font(.piks(.caption, weight: .medium))
                                    .foregroundStyle(c.subtle)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.top, 10)

                        if !hasPhotoPermission {
                            HStack(spacing: 12) {
                                Image(systemName: "photo.on.rectangle")
                                    .font(.piks(.title3))
                                    .foregroundStyle(c.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Allow photo access")
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("Browse local folders & sync them to Piks.")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                }
                                Spacer()
                                Button {
                                    Task {
                                        vm.container.appLockManager.suppressNextLockOnce()
                                        let next = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                                        photoAuthStatus = next
                                        if next == .authorized || next == .limited {
                                            await vm.loadDeviceFolders()
                                        }
                                    }
                                } label: {
                                    Text("Allow")
                                        .font(.piks(.footnote, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(c.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(14)
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                        } else {
                            LazyVGrid(columns: albumColumns, spacing: albumGridGap) {
                                ForEach(Array(vm.deviceFolders.enumerated()), id: \.element.id) { idx, folder in
                                    deviceFolderCard(folder)
                                        .piksBubbleReveal(
                                            itemKey: "dev_\(folder.bucketId)",
                                            revealKey: albumsRevealKey,
                                            staggerIndex: idx < 10 ? idx : 0
                                        )
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(PiksScrollBarObserver { y in vm.reportContentScroll(offsetY: y) })
                }
                .refreshable {
                    await vm.loadAlbums()
                    await vm.loadDeviceFolders()
                }
                .onAppear {
                    photoAuthStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                    if hasPhotoPermission && vm.deviceFolders.isEmpty && !vm.loadingFolders {
                        Task { await vm.loadDeviceFolders() }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { width in
                    contentWidth = width
                }
                .onChange(of: vm.section) { _, sec in
                    if sec == .albums { revealEpoch += 1 }
                }
                .onChange(of: vm.selectedAlbumId) { _, aid in
                    if aid == nil { revealEpoch += 1 }
                }
            }
        }
        .sheet(isPresented: $showCreateAlbum) {
            CreateAlbumSheet(vm: vm)
        }
        .sheet(item: $renamingAlbum) { album in
            EditAlbumSheet(vm: vm, album: album)
        }
        .alert(
            confirmAlertTitle,
            isPresented: Binding(
                get: { confirmAction != nil },
                set: { if !$0 { confirmAction = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { confirmAction = nil }
            switch confirmAction {
            case .delete(let a):
                Button("Delete", role: .destructive) {
                    Task { await vm.deleteAlbum(id: a.id) }
                    confirmAction = nil
                }
            case .leave(let a):
                Button("Leave", role: .destructive) {
                    Task { await vm.leaveSharedAlbum(id: a.id) }
                    confirmAction = nil
                }
            case .none:
                EmptyView()
            }
        } message: {
            Text(confirmAlertMessage)
        }
    }

    private var confirmAlertTitle: String {
        switch confirmAction {
        case .delete(let a): return "Delete \"\(a.name)\"?"
        case .leave(let a): return "Leave \"\(a.name)\"?"
        case .none: return ""
        }
    }

    private var confirmAlertMessage: String {
        switch confirmAction {
        case .delete:
            return "Photos and videos inside this album will remain safely in your library."
        case .leave:
            return "You will no longer see this shared album. Any photos you uploaded stay in your own library."
        case .none:
            return ""
        }
    }

    private var albumHeaderSubtitle: String {
        let ownCount = vm.sortedAlbums.count
        var s = "\(ownCount) \(ownCount == 1 ? "album" : "albums")"
        if !vm.sortedSharedAlbums.isEmpty {
            s += " · \(vm.sortedSharedAlbums.count) shared"
        }
        return s
    }

    private func shortSortLabel(_ mode: AlbumSortMode) -> String {
        switch mode {
        case .recent: return "Recent"
        case .nameAsc: return "A–Z"
        case .mostItems: return "Items"
        }
    }

    private func smartCloudAlbumCard(
        title: String,
        count: Int,
        coverItem: MediaItem?,
        icon: String,
        tint: Color,
        onTap: @escaping () -> Void
    ) -> some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay {
                            if let cover = coverItem {
                                PiksAlbumCoverView(
                                    coverMediaId: cover.id,
                                    isEncrypted: cover.isEncrypted,
                                    prefetcher: vm.container.prefetcher,
                                    vaultUnlocked: vm.vault.isUnlocked(),
                                    shareKeyVersion: vm.vault.shareKeyVersion,
                                    maxPixelSize: 420
                                )
                            } else {
                                ZStack {
                                    c.surfaceSubtle
                                    Image(systemName: icon)
                                        .font(.piks(.title2))
                                        .foregroundStyle(tint.opacity(0.75))
                                }
                            }
                        }
                        .clipped()

                    Image(systemName: icon)
                        .font(.piks(.caption, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 22, height: 22)
                        .background(.black.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text("\(count) \(count == 1 ? "item" : "items")")
                        .font(.piks(.caption))
                        .foregroundStyle(c.subtle)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .background(c.surface)
            .clipShape(RoundedRectangle(cornerRadius: albumCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: albumCornerRadius).stroke(c.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func deviceFolderCard(_ folder: DeviceMediaFolder) -> some View {
        let isAutoSynced = enabledBucketIds.contains(folder.bucketId)
        let folderIds = vm.onDeviceFolderAssetIds[folder.bucketId] ?? []
        let syncedCount = folderIds.intersection(vm.backedUpLocalIds).count
        let allSynced = folder.itemCount > 0 && syncedCount >= folder.itemCount
        let isFavorites = folder.displayName.caseInsensitiveCompare("Favorites") == .orderedSame

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                PiksHaptics.tap()
                Task { await vm.openOnDeviceFolder(folder) }
            } label: {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay {
                            LocalPhotoAssetThumb(localIdentifier: folder.coverAssetLocalId, size: CGSize(width: 320, height: 240))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .clipped()

                    Image(systemName: allSynced ? "checkmark.icloud.fill" : ((isAutoSynced || syncedCount > 0) ? "icloud.and.arrow.up" : "icloud.slash"))
                        .font(.piks(.caption, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(
                            allSynced
                                ? Color(hex: 0x0D9488).opacity(0.85)
                                : ((isAutoSynced || syncedCount > 0) ? c.accent.opacity(0.85) : Color.black.opacity(0.48))
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .padding(6)

                    if isFavorites {
                        VStack {
                            HStack {
                                Spacer()
                                Image(systemName: "heart.fill")
                                    .font(.piks(.caption2))
                                    .foregroundStyle(Color(hex: 0xFF4D6D))
                                    .frame(width: 22, height: 22)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Circle())
                                    .padding(6)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.displayName)
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text(
                        folder.itemCount == 0
                            ? "0 items"
                            : allSynced
                                ? "\(folder.itemCount) · Synced"
                                : syncedCount > 0
                                    ? "\(syncedCount)/\(folder.itemCount) synced"
                                    : "\(folder.itemCount) \(folder.itemCount == 1 ? "item" : "items")"
                    )
                    .font(.piks(.caption))
                    .foregroundStyle(allSynced ? c.success : c.subtle)
                    .lineLimit(1)
                }
                Spacer(minLength: 2)
                Menu {
                    Button {
                        vm.syncOnDeviceFolderToPiks(folder)
                    } label: {
                        Label("Sync to Piks now", systemImage: "icloud.and.arrow.up")
                    }
                    Button {
                        vm.setOnDeviceFolderAutoSync(folder, enabled: !isAutoSynced)
                    } label: {
                        Label(
                            isAutoSynced ? "Turn off Auto-sync" : "Turn on Auto-sync",
                            systemImage: isAutoSynced ? "icloud.slash" : "checkmark.icloud"
                        )
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.muted)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 8)
        }
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: albumCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: albumCornerRadius).stroke(c.border, lineWidth: 1))
    }

    private func albumCard(_ album: AlbumSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 4:3 Cover with Android-matching text pills ("Shared" / "Can upload" / "View only")
            Button {
                PiksHaptics.tap()
                vm.openAlbum(album)
            } label: {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay {
                            if let coverId = album.coverMediaId {
                                PiksAlbumCoverView(
                                    coverMediaId: coverId,
                                    isEncrypted: album.coverIsEncrypted,
                                    prefetcher: vm.container.prefetcher,
                                    vaultUnlocked: vm.vault.isUnlocked(),
                                    shareKeyVersion: vm.vault.shareKeyVersion,
                                    maxPixelSize: 420
                                )
                            } else {
                                ZStack {
                                    c.surfaceSubtle
                                    Image(systemName: "photo.on.rectangle.angled")
                                        .font(.piks(28))
                                        .foregroundStyle(c.subtle)
                                }
                            }
                        }
                        .clipped()
                        .contentShape(Rectangle())

                    if album.isSharedWithMe {
                        Text(album.canUpload ? "Can upload" : "View only")
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.65))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .padding(6)
                    } else if album.isShared || album.hasPublicLink {
                        HStack(spacing: 3) {
                            Image(systemName: album.hasPublicLink ? "globe" : "person.2")
                                .font(.piks(10, weight: .semibold))
                            Text("Shared")
                                .font(.piks(11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            // Footer with clear title, owner avatar photo (for shared albums), item count, and overflow menu
            HStack(spacing: 6) {
                Button {
                    PiksHaptics.tap()
                    vm.openAlbum(album)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(album.name)
                            .font(.piks(14, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .lineLimit(1)
                        if album.isSharedWithMe {
                            let ownerName = album.ownerDisplayName ?? album.ownerUsername ?? "Owner"
                            HStack(spacing: 5) {
                                if let ownerId = album.ownerId, !ownerId.isEmpty {
                                    PiksAvatarView(
                                        userId: ownerId,
                                        displayName: ownerName,
                                        hasAvatar: album.ownerHasAvatar ?? true,
                                        avatarVersion: album.ownerAvatarUpdatedAt,
                                        prefetcher: vm.container.prefetcher,
                                        size: 18
                                    )
                                }
                                Text("\(ownerName) · \(album.itemCount)")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                            }
                        } else {
                            Text("\(album.itemCount) \(album.itemCount == 1 ? "item" : "items")")
                                .font(.piks(11.5))
                                .foregroundStyle(c.subtle)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    if !album.isSharedWithMe {
                        Button("Share", systemImage: "square.and.arrow.up") {
                            vm.shareAlbumTarget = album
                        }
                        Button("Rename", systemImage: "pencil") {
                            renamingAlbum = album
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            confirmAction = .delete(album)
                        }
                    } else {
                        Button("Leave album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmAction = .leave(album)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.piks(15, weight: .semibold))
                        .foregroundStyle(c.muted)
                        .rotationEffect(.degrees(90))
                        .frame(width: 30, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Album options")
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 8)
        }
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: albumCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: albumCornerRadius).stroke(c.border, lineWidth: 1))
        .contextMenu {
            if !album.isSharedWithMe {
                Button("Share Album", systemImage: "person.2") {
                    vm.shareAlbumTarget = album
                }
                Button("Rename", systemImage: "pencil") {
                    renamingAlbum = album
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    confirmAction = .delete(album)
                }
            } else {
                Button("Leave Shared Album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    confirmAction = .leave(album)
                }
            }
        }
    }
}

/// Dedicated Create Album sheet with Title, optional Description, and optional Piks media multi-select.
private struct CreateAlbumSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var titleText = ""
    @State private var descriptionText = ""
    @State private var libraryItems: [MediaItem] = []
    @State private var nextCursor: String? = nil
    @State private var loadingMedia = false
    @State private var selectedIds: Set<String> = []
    @State private var submitting = false

    private var trimmedTitle: String {
        titleText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PiksCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Album Details")
                                    .font(.piks(14, weight: .bold))
                                    .foregroundStyle(c.ink)
                                PiksTextField("Album title", text: $titleText, autocapitalization: .words)
                                PiksTextField("Description (optional)", text: $descriptionText, autocapitalization: .sentences)
                            }
                        }

                        // Optional Piks photo & video picker
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add Photos & Videos (Optional)")
                                        .font(.piks(14.5, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Text(
                                        selectedIds.isEmpty
                                            ? "Skip to create an empty album, or tap items below."
                                            : "\(selectedIds.count) item\(selectedIds.count == 1 ? "" : "s") selected"
                                    )
                                    .font(.piks(12))
                                    .foregroundStyle(selectedIds.isEmpty ? c.muted : c.accent)
                                }
                                Spacer()
                                if !selectedIds.isEmpty {
                                    Button("Clear") {
                                        PiksHaptics.tap()
                                        selectedIds.removeAll()
                                    }
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                }
                            }

                            if loadingMedia && libraryItems.isEmpty {
                                ProgressView()
                                    .tint(c.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 32)
                            } else if libraryItems.isEmpty {
                                Text("No photos or videos in your Piks library yet. You can still create an empty album now.")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                                    .padding(.vertical, 16)
                            } else {
                                LazyVGrid(
                                    columns: [
                                        GridItem(.flexible(), spacing: 4),
                                        GridItem(.flexible(), spacing: 4),
                                        GridItem(.flexible(), spacing: 4),
                                    ],
                                    spacing: 4
                                ) {
                                    ForEach(libraryItems) { item in
                                        let isSelected = selectedIds.contains(item.id)
                                        Button {
                                            PiksHaptics.tick()
                                            if isSelected {
                                                selectedIds.remove(item.id)
                                            } else {
                                                selectedIds.insert(item.id)
                                            }
                                        } label: {
                                            Color.clear
                                                .aspectRatio(1, contentMode: .fit)
                                                .overlay {
                                                    ZStack {
                                                        PiksMediaThumbView(
                                                            item: item,
                                                            prefetcher: vm.container.prefetcher,
                                                            vaultUnlocked: vm.vault.isUnlocked(),
                                                            shareKeyVersion: vm.vault.shareKeyVersion,
                                                            maxPixelSize: 220
                                                        )
                                                        if item.isVideo {
                                                            VStack {
                                                                Spacer()
                                                                HStack {
                                                                    Spacer()
                                                                    Text(FormatUtils.formatDuration(item.durationSec))
                                                                        .font(.piks(11.5, weight: .semibold))
                                                                        .foregroundStyle(.white)
                                                                        .padding(.horizontal, 5)
                                                                        .padding(.vertical, 2)
                                                                        .background(.black.opacity(0.62))
                                                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                                                        .padding(4)
                                                                }
                                                            }
                                                        }
                                                        VStack {
                                                            HStack {
                                                                Spacer()
                                                                ZStack {
                                                                    Circle()
                                                                        .fill(isSelected ? Color.white : Color.black.opacity(0.35))
                                                                        .overlay(
                                                                            Circle().stroke(isSelected ? c.accent : Color.white, lineWidth: 1.5)
                                                                        )
                                                                    if isSelected {
                                                                        Image(systemName: "checkmark.circle.fill")
                                                                            .font(.piks(20))
                                                                            .foregroundStyle(c.accent)
                                                                    }
                                                                }
                                                                .frame(width: 22, height: 22)
                                                                .padding(5)
                                                            }
                                                            Spacer()
                                                        }
                                                    }
                                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8)
                                                            .stroke(isSelected ? c.accent : Color.clear, lineWidth: 2.5)
                                                    )
                                                    .scaleEffect(isSelected ? 0.94 : 1.0)
                                                    .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isSelected)
                                                }
                                        }
                                        .buttonStyle(.plain)
                                        .onAppear {
                                            if item.id == libraryItems.last?.id, nextCursor != nil, !loadingMedia {
                                                Task { await loadLibraryPage(reset: false) }
                                            }
                                        }
                                    }
                                }

                                if loadingMedia && !libraryItems.isEmpty {
                                    ProgressView()
                                        .tint(c.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                            }
                        }
                    }
                    .padding(14)
                }

                // Bottom sticky Create CTA (works with 0 or N selected items)
                VStack(spacing: 0) {
                    Rectangle().fill(c.border).frame(height: 1)
                    PiksPrimaryButton(
                        title: selectedIds.isEmpty ? "Create Album" : "Create Album (\(selectedIds.count))",
                        icon: "folder.badge.plus",
                        loading: submitting,
                        disabled: trimmedTitle.isEmpty || submitting
                    ) {
                        PiksHaptics.tap()
                        Task {
                            submitting = true
                            let created = await vm.createAlbum(
                                name: trimmedTitle,
                                description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
                                mediaIds: Array(selectedIds)
                            )
                            submitting = false
                            if created != nil {
                                dismiss()
                            }
                        }
                    }
                    .padding(14)
                }
                .background(c.surface)
            }
            .background(c.canvas)
            .navigationTitle("New Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await loadLibraryPage(reset: true)
            }
        }
    }

    private func loadLibraryPage(reset: Bool) async {
        guard !loadingMedia else { return }
        let cursor = reset ? nil : nextCursor
        if !reset && cursor == nil { return }
        loadingMedia = true
        defer { loadingMedia = false }
        if let res = try? await vm.container.api.listMedia(cursor: cursor, limit: 90) {
            if reset {
                libraryItems = res.items
            } else {
                let existing = Set(libraryItems.map(\.id))
                libraryItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
            }
            nextCursor = res.nextCursor
        }
    }
}

private struct EditAlbumSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel
    let album: AlbumSummary

    @State private var name: String
    @State private var desc: String
    @State private var saving = false

    init(vm: PiksViewModel, album: AlbumSummary) {
        self.vm = vm
        self.album = album
        self._name = State(initialValue: album.name)
        self._desc = State(initialValue: album.description)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Album Details") {
                    TextField("Album title", text: $name)
                    TextField("Description (optional)", text: $desc)
                }
            }
            .navigationTitle("Edit Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty, !saving else { return }
                        saving = true
                        Task {
                            await vm.renameAlbum(id: album.id, name: clean, description: desc.trimmingCharacters(in: .whitespacesAndNewlines))
                            saving = false
                            dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

public struct AlbumPickerSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel
    let mediaIds: [String]

    @State private var newName = ""

    public var body: some View {
        NavigationStack {
            List {
                Section("Create new album") {
                    HStack(spacing: 8) {
                        PiksTextField("Album name", text: $newName)
                        Button("Create") {
                            let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            Task {
                                if let created = await vm.createAlbum(name: clean, mediaIds: mediaIds) {
                                    vm.selectedIds = []
                                    vm.albumPickerTargetIds = nil
                                    vm.showToast("Added to \"\(created.name)\"")
                                    dismiss()
                                }
                            }
                        }
                        .font(.piks(13.5, weight: .bold))
                        .foregroundStyle(c.accent)
                    }
                }

                Section("Existing albums") {
                    ForEach(vm.sortedAlbums) { album in
                        albumPickerRow(album)
                    }
                }

                let uploadableShared = vm.sortedSharedAlbums.filter(\.canUpload)
                if !uploadableShared.isEmpty {
                    Section("Shared albums (Can upload)") {
                        ForEach(uploadableShared) { album in
                            albumPickerRow(album)
                        }
                    }
                }
            }
            .navigationTitle("Add \(mediaIds.count) to Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        vm.albumPickerTargetIds = nil
                        dismiss()
                    }
                }
            }
        }
    }

    private func albumPickerRow(_ album: AlbumSummary) -> some View {
        Button {
            PiksHaptics.tap()
            Task {
                await vm.addItemsToAlbum(albumId: album.id, mediaIds: mediaIds)
                dismiss()
            }
        } label: {
            HStack {
                Image(systemName: album.isSharedWithMe ? "person.2" : "rectangle.stack")
                    .foregroundStyle(c.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.name).font(.piks(14, weight: .semibold)).foregroundStyle(c.ink)
                    if album.isSharedWithMe, let owner = album.ownerDisplayName ?? album.ownerUsername {
                        Text("Shared by \(owner)").font(.piks(11.5)).foregroundStyle(c.muted)
                    }
                }
                Spacer()
                Text("\(album.itemCount)").font(.piks(12)).foregroundStyle(c.muted)
            }
        }
    }
}
