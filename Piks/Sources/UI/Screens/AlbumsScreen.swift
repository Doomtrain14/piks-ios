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

    public var body: some View {
        Group {
            if vm.selectedAlbumId != nil {
                GalleryScreen(vm: vm)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Header + Sort + New Album
                        HStack(spacing: 10) {
                            Text("Albums")
                                .font(.piks(20, weight: .bold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Menu {
                                ForEach(AlbumSortMode.allCases, id: \.self) { mode in
                                    Button {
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
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
                                    Text(vm.settings.albumSortMode.label).font(.piks(12, weight: .semibold))
                                }
                                .foregroundStyle(c.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(c.surfaceSubtle)
                                .clipShape(Capsule())
                            }

                            Button {
                                newAlbumName = ""
                                newAlbumDesc = ""
                                showCreateAlbum = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                                    Text("New").font(.piks(12.5, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(c.accent)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        if vm.sortedAlbums.isEmpty && vm.sortedSharedAlbums.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "rectangle.stack")
                                    .font(.system(size: 42))
                                    .foregroundStyle(c.subtle)
                                Text("No Albums Yet")
                                    .font(.piks(17, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("Organize photos & videos into albums or share them with family and friends.")
                                    .font(.piks(13))
                                    .foregroundStyle(c.muted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
                        } else {
                            if !vm.sortedAlbums.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                                    ForEach(vm.sortedAlbums) { album in
                                        albumCard(album)
                                    }
                                }
                            }

                            if !vm.sortedSharedAlbums.isEmpty {
                                Text("Shared with me")
                                    .font(.piks(16, weight: .bold))
                                    .foregroundStyle(c.ink)
                                    .padding(.top, 8)
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                                    ForEach(vm.sortedSharedAlbums) { album in
                                        albumCard(album)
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
        .alert("Rename Album", isPresented: Binding(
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
    }

    private func albumCard(_ album: AlbumSummary) -> some View {
        Button {
            vm.openAlbum(album)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    if let coverId = album.coverMediaId {
                        let coverItem = MediaItem(
                            id: coverId,
                            isEncrypted: album.coverIsEncrypted,
                            hasThumb: true
                        )
                        PiksMediaThumbView(
                            item: coverItem,
                            prefetcher: vm.container.prefetcher,
                            vaultUnlocked: vm.vault.isUnlocked(),
                            maxPixelSize: 420
                        )
                        .aspectRatio(1, contentMode: .fit)
                    } else {
                        ZStack {
                            c.surfaceSubtle
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 28))
                                .foregroundStyle(c.subtle)
                        }
                        .aspectRatio(1, contentMode: .fit)
                    }

                    HStack(spacing: 4) {
                        if album.isShared || album.hasPublicLink || album.isSharedWithMe {
                            Image(systemName: album.hasPublicLink ? "link" : "person.2.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(c.accent.opacity(0.9))
                                .clipShape(Circle())
                        }
                    }
                    .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))

                Text(album.name)
                    .font(.piks(14, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text("\(album.itemCount) item\(album.itemCount == 1 ? "" : "s")")
                        .font(.piks(11.5))
                        .foregroundStyle(c.muted)
                    if album.isSharedWithMe, let owner = album.ownerDisplayName ?? album.ownerUsername {
                        Text("· \(owner)")
                            .font(.piks(11.5))
                            .foregroundStyle(c.accent)
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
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
                    Task { await vm.deleteAlbum(id: album.id) }
                }
            } else {
                Button("Leave Shared Album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    Task { await vm.leaveSharedAlbum(id: album.id) }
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
                        Button {
                            Task {
                                await vm.addItemsToAlbum(albumId: album.id, mediaIds: mediaIds)
                                dismiss()
                            }
                        } label: {
                            HStack {
                                Image(systemName: "rectangle.stack").foregroundStyle(c.accent)
                                Text(album.name).font(.piks(14, weight: .semibold)).foregroundStyle(c.ink)
                                Spacer()
                                Text("\(album.itemCount)").font(.piks(12)).foregroundStyle(c.muted)
                            }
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
}
