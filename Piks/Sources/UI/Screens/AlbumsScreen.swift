import SwiftUI
import PiksCore

public struct AlbumsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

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

    private var albumColumns: [GridItem] {
        let count = PiksAdaptiveGrid.columns(base: vm.settings.albumGridColumns, width: contentWidth)
        return Array(repeating: GridItem(.flexible(), spacing: albumGridGap), count: count)
    }

    private var albumsRevealKey: String {
        "\(vm.settings.albumSortMode.rawValue)_\(vm.settings.albumGridColumns)_\(revealEpoch)"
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
                                        Image(systemName: colIconName).font(.system(size: 12))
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
                                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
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
                        }
                    }
                    .padding(14)
                }
                .refreshable {
                    await vm.loadAlbums()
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
                        .contentShape(Rectangle())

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
                                                                        .font(.piks(9.5, weight: .semibold))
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
                                                                            .font(.system(size: 20))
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
                        Text("Shared by \(owner)").font(.piks(11)).foregroundStyle(c.muted)
                    }
                }
                Spacer()
                Text("\(album.itemCount)").font(.piks(12)).foregroundStyle(c.muted)
            }
        }
    }
}
