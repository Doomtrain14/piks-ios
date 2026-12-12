import SwiftUI
import PiksCore

public struct AlbumsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var showCreateAlbum = false
    @State private var newAlbumName = ""
    @State private var newAlbumDesc = ""
    @State private var renamingAlbum: AlbumSummary? = nil
    @State private var renameName = ""
    @State private var renameDesc = ""
    @State private var deletingAlbum: AlbumSummary? = nil
    @State private var leavingAlbum: AlbumSummary? = nil
    @State private var revealEpoch: Int = 0

    private var albumsRevealKey: String {
        "\(vm.settings.albumSortMode.rawValue)_\(revealEpoch)"
    }

    public var body: some View {
        Group {
            if vm.selectedAlbumId != nil {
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
                                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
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

                            Button {
                                PiksHaptics.tap()
                                newAlbumName = ""
                                newAlbumDesc = ""
                                showCreateAlbum = true
                            } label: {
                                Text("New Album")
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(c.accent)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }

                        if vm.sortedAlbums.isEmpty && vm.sortedSharedAlbums.isEmpty {
                            VStack(spacing: 12) {
                                EmptyStateArtwork(kind: .albums)
                                Text("No albums yet")
                                    .font(.piks(17, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("Create albums to organize trips, events, or encrypted collections.")
                                    .font(.piks(13))
                                    .foregroundStyle(c.muted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
                        } else {
                            if !vm.sortedAlbums.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                    ForEach(Array(vm.sortedAlbums.enumerated()), id: \.element.id) { idx, album in
                                        albumCard(album)
                                            .piksBubbleReveal(
                                                itemKey: album.id,
                                                revealKey: albumsRevealKey,
                                                staggerIndex: idx < 10 ? idx : 0
                                            )
                                    }
                                }
                            }

                            if !vm.sortedSharedAlbums.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "person.2")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(c.accent)
                                    Text("Shared with me (\(vm.sortedSharedAlbums.count))")
                                        .font(.piks(16, weight: .bold))
                                        .foregroundStyle(c.ink)
                                }
                                .padding(.top, 10)

                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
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
                        }
                    }
                    .padding(14)
                }
                .refreshable {
                    await vm.loadAlbums()
                }
                .onChange(of: vm.section) { _, sec in
                    if sec == .albums { revealEpoch += 1 }
                }
                .onChange(of: vm.selectedAlbumId) { _, aid in
                    if aid == nil { revealEpoch += 1 }
                }
            }
        }
        .alert("New Album", isPresented: $showCreateAlbum) {
            TextField("Album name", text: $newAlbumName)
            TextField("Description (optional)", text: $newAlbumDesc)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task { _ = await vm.createAlbum(name: name, description: newAlbumDesc) }
            }
        }
        .alert("Edit Album", isPresented: Binding(
            get: { renamingAlbum != nil },
            set: { if !$0 { renamingAlbum = nil } }
        )) {
            TextField("Album name", text: $renameName)
            TextField("Description", text: $renameDesc)
            Button("Cancel", role: .cancel) { renamingAlbum = nil }
            Button("Save") {
                if let a = renamingAlbum {
                    Task { await vm.renameAlbum(id: a.id, name: renameName, description: renameDesc) }
                }
                renamingAlbum = nil
            }
        }
        .alert(
            "Delete \"\(deletingAlbum?.name ?? "")\"?",
            isPresented: Binding(get: { deletingAlbum != nil }, set: { if !$0 { deletingAlbum = nil } })
        ) {
            Button("Cancel", role: .cancel) { deletingAlbum = nil }
            Button("Delete", role: .destructive) {
                if let a = deletingAlbum {
                    Task { await vm.deleteAlbum(id: a.id) }
                }
                deletingAlbum = nil
            }
        } message: {
            Text("Photos and videos inside this album will remain safely in your library.")
        }
        .alert(
            "Leave \"\(leavingAlbum?.name ?? "")\"?",
            isPresented: Binding(get: { leavingAlbum != nil }, set: { if !$0 { leavingAlbum = nil } })
        ) {
            Button("Cancel", role: .cancel) { leavingAlbum = nil }
            Button("Leave", role: .destructive) {
                if let a = leavingAlbum {
                    Task { await vm.leaveSharedAlbum(id: a.id) }
                }
                leavingAlbum = nil
            }
        } message: {
            Text("You will no longer see this shared album. Any photos you uploaded stay in your own library.")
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
                                        .font(.system(size: 28))
                                        .foregroundStyle(c.subtle)
                                }
                            }
                        }
                        .clipped()

                    if album.isSharedWithMe {
                        Text(album.canUpload ? "Can upload" : "View only")
                            .font(.piks(10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.65))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .padding(6)
                    } else if album.isShared || album.hasPublicLink {
                        HStack(spacing: 3) {
                            Image(systemName: album.hasPublicLink ? "globe" : "person.2")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Shared")
                                .font(.piks(10.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(6)
                    }
                }
            }
            .buttonStyle(.plain)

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
                            renameName = album.name
                            renameDesc = album.description
                            renamingAlbum = album
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deletingAlbum = album
                        }
                    } else {
                        Button("Leave album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            leavingAlbum = album
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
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
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
        .contextMenu {
            if !album.isSharedWithMe {
                Button("Share Album", systemImage: "person.2") {
                    vm.shareAlbumTarget = album
                }
                Button("Rename", systemImage: "pencil") {
                    renameName = album.name
                    renameDesc = album.description
                    renamingAlbum = album
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    deletingAlbum = album
                }
            } else {
                Button("Leave Shared Album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    leavingAlbum = album
                }
            }
        }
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
                        Text("Shared by \(owner)").font(.piks(11)).foregroundStyle(c.muted)
                    }
                }
                Spacer()
                Text("\(album.itemCount)").font(.piks(12)).foregroundStyle(c.muted)
            }
        }
    }
}
