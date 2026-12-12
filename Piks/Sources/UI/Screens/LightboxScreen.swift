import SwiftUI
import AVKit
import PiksCore

/// Cinema-minimal full-screen Lightbox matching Android's LightboxScreen 1:1:
/// - Pinch & double-tap zoom + swipe-down dismiss
/// - Progressive thumbnail -> full-res HD loading with +/-1 neighbor pre-warming
/// - Streaming AVPlayer video playback (both encrypted PIKS1 and standard)
/// - Bottom mini thumbnail filmstrip scroller
/// - 1-tap Tag editor, Favorite, Edit, Save, Share, Info/EXIF sheet, Delete with Undo
public struct LightboxScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    let mediaItems: [MediaItem]
    @State var currentIndex: Int

    @State private var chromeVisible = true
    @State private var dragDismissOffset: CGFloat = 0
    @State private var showInfoSheet = false
    @State private var showTagSheet = false

    public init(vm: PiksViewModel, items: [MediaItem], initialIndex: Int) {
        self.vm = vm
        self.mediaItems = items
        self._currentIndex = State(initialValue: min(max(0, initialIndex), max(0, items.count - 1)))
    }

    private var currentItem: MediaItem? {
        guard currentIndex >= 0 && currentIndex < mediaItems.count else { return nil }
        return mediaItems[currentIndex]
    }

    public var body: some View {
        ZStack {
            Color.black
                .opacity(max(0.25, 1.0 - Double(abs(dragDismissOffset) / 360.0)))
                .ignoresSafeArea()

            if !mediaItems.isEmpty {
                TabView(selection: $currentIndex) {
                    ForEach(Array(mediaItems.enumerated()), id: \.element.id) { idx, item in
                        LightboxPageContent(
                            item: item,
                            vm: vm,
                            isCurrentPage: idx == currentIndex,
                            onTapToggleChrome: { withAnimation(.easeInOut(duration: 0.18)) { chromeVisible.toggle() } }
                        )
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .offset(y: dragDismissOffset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { val in
                            if abs(val.translation.height) > abs(val.translation.width) * 1.4 && val.translation.height > 0 {
                                dragDismissOffset = val.translation.height
                            }
                        }
                        .onEnded { val in
                            if dragDismissOffset > 120 {
                                closeLightbox()
                            } else {
                                withAnimation(.spring(response: 0.25)) { dragDismissOffset = 0 }
                            }
                        }
                )
                .onChange(of: currentIndex) { _, newIdx in
                    vm.container.prefetcher.prefetchNeighbors(items: mediaItems, around: newIdx)
                }
                .onAppear {
                    vm.container.prefetcher.prefetchNeighbors(items: mediaItems, around: currentIndex)
                }
            }

            // Top & Bottom Chrome
            if chromeVisible, let item = currentItem {
                VStack {
                    topBar(item)
                    Spacer()
                    if let dl = vm.activeDownload, dl.mediaId == item.id {
                        downloadProgressPill(dl)
                    }
                    bottomFilmstripAndActions(item)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $showInfoSheet) {
            if let item = currentItem {
                LightboxInfoSheet(item: item, vm: vm)
            }
        }
        .sheet(isPresented: $showTagSheet) {
            if let item = currentItem {
                let currentTags = item.isEncrypted
                    ? (vm.vault.getCachedMetadata(mediaId: item.id)?.tags ?? item.tags)
                    : item.tags
                TagEditorSheet(
                    title: "Edit Tags",
                    initialTags: currentTags,
                    recentTags: vm.settings.recentTags,
                    suggestedTags: vm.topTags
                ) { nextTags in
                    Task { await vm.saveTags(for: item, newTags: nextTags) }
                }
            }
        }
    }

    private var isTrashView: Bool {
        vm.section == .trash
    }

    private func isOwnItem(_ item: MediaItem) -> Bool {
        guard let uid = vm.user?.id, !item.userId.isEmpty else { return true }
        return item.userId == uid
    }

    private var allowDownload: Bool {
        vm.selectedAlbum?.allowDownload ?? true
    }

    private func topBar(_ item: MediaItem) -> some View {
        let own = isOwnItem(item)
        return HStack(spacing: 8) {
            Button { closeLightbox() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if item.isEncrypted {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Text(FormatUtils.formatDateTime(item.takenAt))
                        .font(.piks(13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if mediaItems.count > 1 {
                    Text("\(currentIndex + 1) of \(mediaItems.count)")
                        .font(.piks(11))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            Spacer()

            if !isTrashView && own && (!item.isEncrypted || vm.vault.isUnlocked()) {
                Button { showTagSheet = true } label: {
                    Image(systemName: "tag")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
            }

            Button { showInfoSheet = true } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)

            // Video actions live cleanly in top-right menu so AVPlayer's bottom scrubber stays 100% clear
            if item.isVideo {
                Menu {
                    if isTrashView {
                        Button("Restore", systemImage: "arrow.uturn.backward") {
                            Task {
                                await vm.restoreFromTrash(ids: [item.id])
                                closeLightbox()
                            }
                        }
                        Button("Delete Forever", systemImage: "trash.fill", role: .destructive) {
                            vm.requestPermanentDelete(ids: [item.id])
                        }
                    } else {
                        if own {
                            Button(item.isFavorite ? "Unfavorite" : "Favorite", systemImage: item.isFavorite ? "heart.slash" : "heart") {
                                Task { await vm.toggleFavorite(item) }
                            }
                            Button("Add to Album", systemImage: "rectangle.stack.badge.plus") {
                                vm.albumPickerTargetIds = [item.id]
                            }
                        }
                        if allowDownload {
                            Button("Save to Photos", systemImage: "square.and.arrow.down") {
                                Task { await vm.downloadSingle(item) }
                            }
                            Button("Share", systemImage: "square.and.arrow.up") {
                                Task { await vm.shareItems([item]) }
                            }
                        }
                        if own {
                            Divider()
                            Button("Move to Trash", systemImage: "trash", role: .destructive) {
                                Task {
                                    await vm.moveToTrash(ids: [item.id])
                                    if mediaItems.count <= 1 { closeLightbox() }
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }

    private func downloadProgressPill(_ dl: DownloadProgressState) -> some View {
        HStack(spacing: 8) {
            ProgressView().tint(.white).scaleEffect(0.8)
            Text(dl.percent.map { "\(dl.stage) (\($0)%)" } ?? dl.stage)
                .font(.piks(12.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.75))
        .clipShape(Capsule())
        .padding(.bottom, 8)
    }

    private func bottomFilmstripAndActions(_ item: MediaItem) -> some View {
        VStack(spacing: 10) {
            // Mini thumbnail filmstrip
            if mediaItems.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 4) {
                            ForEach(Array(mediaItems.enumerated()), id: \.element.id) { idx, m in
                                let active = idx == currentIndex
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { currentIndex = idx }
                                } label: {
                                    PiksMediaThumbView(
                                        item: m,
                                        prefetcher: vm.container.prefetcher,
                                        vaultUnlocked: vm.vault.isUnlocked(),
                                        maxPixelSize: 120
                                    )
                                    .frame(width: active ? 46 : 36, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(active ? c.accent : .white.opacity(0.2), lineWidth: active ? 2.5 : 1)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .frame(height: 50)
                    .onChange(of: currentIndex) { _, idx in
                        withAnimation { proxy.scrollTo(idx, anchor: .center) }
                    }
                    .onAppear {
                        proxy.scrollTo(currentIndex, anchor: .center)
                    }
                }
            }

            // Action bar (photos only; videos keep controls in top menu so AVPlayer seekbar stays clear)
            if !item.isVideo {
                let own = isOwnItem(item)
                HStack(spacing: 0) {
                    if isTrashView {
                        lightboxAction(icon: "arrow.uturn.backward", label: "Restore", tint: c.accent) {
                            Task {
                                await vm.restoreFromTrash(ids: [item.id])
                                closeLightbox()
                            }
                        }
                        lightboxAction(icon: "trash.fill", label: "Delete Forever", tint: c.danger) {
                            vm.requestPermanentDelete(ids: [item.id])
                        }
                    } else {
                        if own {
                            lightboxAction(
                                icon: item.isFavorite ? "heart.fill" : "heart",
                                label: "Favorite",
                                tint: item.isFavorite ? c.danger : .white
                            ) {
                                Task { await vm.toggleFavorite(item) }
                            }
                            lightboxAction(icon: "rectangle.stack.badge.plus", label: "Album") {
                                vm.albumPickerTargetIds = [item.id]
                            }
                            lightboxAction(icon: "slider.horizontal.3", label: "Edit") {
                                vm.editingMedia = item
                            }
                        }
                        if allowDownload {
                            lightboxAction(icon: "square.and.arrow.down", label: "Save") {
                                Task { await vm.downloadSingle(item) }
                            }
                            lightboxAction(icon: "square.and.arrow.up", label: "Share") {
                                Task { await vm.shareItems([item]) }
                            }
                        }
                        if own {
                            lightboxAction(icon: "trash", label: "Delete", tint: c.danger) {
                                Task {
                                    await vm.moveToTrash(ids: [item.id])
                                    if mediaItems.count <= 1 { closeLightbox() }
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.top, 10)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func lightboxAction(icon: String, label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.piks(10.5, weight: .medium))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private func closeLightbox() {
        vm.lightboxIndex = nil
        vm.customLightboxItems = nil
    }
}

private struct LightboxPageContent: View {
    let item: MediaItem
    @Bindable var vm: PiksViewModel
    let isCurrentPage: Bool
    let onTapToggleChrome: () -> Void

    @State private var fullImage: UIImage?
    @State private var thumbImage: UIImage?
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var player: AVPlayer?
    @State private var encryptedLoader: PiksEncryptedResourceLoader?
    @State private var loadingVideo = false

    var body: some View {
        ZStack {
            if item.isEncrypted && !vm.vault.isUnlocked() && vm.vault.unwrapItemFileKey(item) == nil {
                VStack(spacing: 14) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("Encrypted Vault Item")
                        .font(.piks(17, weight: .bold))
                        .foregroundStyle(.white)
                    Button("Unlock Vault") {
                        vm.showVaultUnlock = true
                    }
                    .font(.piks(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Color(hex: 0x448AFF))
                    .clipShape(Capsule())
                }
            } else if item.isVideo {
                ZStack {
                    if let player {
                        VideoPlayer(player: player)
                            .ignoresSafeArea()
                    } else if let thumbImage {
                        Image(uiImage: thumbImage)
                            .resizable()
                            .scaledToFit()
                    }
                    if loadingVideo {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                    }
                }
                .task(id: "\(item.id)_\(isCurrentPage)_\(vm.vault.isUnlocked())") {
                    if !isCurrentPage {
                        player?.pause()
                        return
                    }
                    thumbImage = await vm.container.prefetcher.loadThumbnail(for: item, maxPixelSize: 800)
                    if player == nil {
                        loadingVideo = true
                        if let prepared = await PiksVideoPlayerFactory.prepare(
                            item: item,
                            api: vm.container.api,
                            vault: vm.vault,
                            cache: vm.container.mediaCache
                        ) {
                            encryptedLoader = prepared.encryptedLoader
                            let p = AVPlayer(playerItem: prepared.playerItem)
                            player = p
                            p.play()
                            if item.isEncrypted && !item.hasThumb {
                                Task.detached(priority: .utility) {
                                    await vm.container.prefetcher.repairEncryptedVideoThumbnailIfNeeded(
                                        item: item,
                                        asset: prepared.asset
                                    )
                                }
                            }
                        }
                        loadingVideo = false
                    } else {
                        player?.play()
                    }
                }
                .onDisappear {
                    player?.pause()
                    encryptedLoader?.release()
                    encryptedLoader = nil
                    player = nil
                }
            } else {
                // Progressive low-res -> full-res HD image with pinch & double-tap zoom
                ZStack {
                    if let display = fullImage ?? thumbImage {
                        Image(uiImage: display)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(zoomScale)
                            .offset(panOffset)
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { val in
                                        zoomScale = min(5.0, max(1.0, lastZoomScale * val))
                                    }
                                    .onEnded { _ in
                                        if zoomScale <= 1.05 {
                                            withAnimation(.spring(response: 0.25)) {
                                                zoomScale = 1.0
                                                lastZoomScale = 1.0
                                                panOffset = .zero
                                            }
                                        } else {
                                            lastZoomScale = zoomScale
                                        }
                                    }
                            )
                            .simultaneousGesture(
                                DragGesture()
                                    .onChanged { val in
                                        if zoomScale > 1.05 {
                                            panOffset = val.translation
                                        }
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(response: 0.28)) {
                                    if zoomScale > 1.2 {
                                        zoomScale = 1.0
                                        lastZoomScale = 1.0
                                        panOffset = .zero
                                    } else {
                                        zoomScale = 2.5
                                        lastZoomScale = 2.5
                                    }
                                }
                            }
                            .onTapGesture(count: 1) {
                                onTapToggleChrome()
                            }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .task(id: "\(item.id)_\(vm.vault.isUnlocked())") {
                    if item.isEncrypted && !vm.vault.isUnlocked() && vm.vault.unwrapItemFileKey(item) == nil {
                        thumbImage = nil
                        fullImage = nil
                        return
                    }
                    thumbImage = vm.container.prefetcher.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted)
                    if thumbImage == nil {
                        thumbImage = await vm.container.prefetcher.loadThumbnail(for: item, maxPixelSize: 640)
                    }
                    fullImage = await vm.container.prefetcher.loadFullImage(for: item)
                }
            }
        }
    }
}

private struct LightboxInfoSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem
    @Bindable var vm: PiksViewModel

    @State private var decMeta: EncryptedMediaMetadata?
    @State private var localUploadMeta: MediaUploadMetaEntity?
    @State private var placeLabel: String?

    var body: some View {
        NavigationStack {
            List {
                Section("File") {
                    infoRow("Filename", decMeta?.filename ?? item.filename ?? "Encrypted")
                    infoRow("Type", item.isVideo ? "Video" : "Photo")
                    infoRow("MIME", decMeta?.mimeType ?? item.mimeType ?? "Unknown")
                    if let w = item.width, let h = item.height {
                        infoRow("Resolution", "\(w) × \(h)")
                    }
                    infoRow("Size", FormatUtils.formatBytes(decMeta?.originalSize ?? item.sizeBytes))
                    let quality = decMeta?.uploadQuality ?? localUploadMeta?.uploadQuality ?? item.uploadQuality
                    infoRow("Upload Quality", quality == "storage_saver" ? "Storage Saver" : "Original")
                    if let saved = decMeta?.savedBytes, saved > 0 {
                        infoRow("Space Saved", FormatUtils.formatBytes(saved))
                    } else if let lum = localUploadMeta, lum.originalSizeBytes > lum.uploadedSizeBytes {
                        infoRow("Space Saved", FormatUtils.formatBytes(lum.originalSizeBytes - lum.uploadedSizeBytes))
                    }
                    infoRow("Taken", FormatUtils.formatDateTime(item.takenAt))
                    infoRow("Encryption", item.isEncrypted ? "PIKS1 AES-256-GCM (Zero-Knowledge)" : "Standard")
                }

                let exif = decMeta?.exif ?? item.exif
                if let exif {
                    Section("Camera & EXIF") {
                        if let make = exif.cameraMake { infoRow("Make", make) }
                        if let model = exif.cameraModel { infoRow("Camera", model) }
                        if let lens = exif.lensModel { infoRow("Lens", lens) }
                        if let fl = exif.focalLength { infoRow("Focal Length", fl) }
                        if let ap = exif.aperture { infoRow("Aperture", ap) }
                        if let exp = exif.exposureTime { infoRow("Shutter", exp) }
                        if let iso = exif.iso { infoRow("ISO", "\(iso)") }
                        if let lat = exif.latitude, let lng = exif.longitude {
                            infoRow("Coordinates", String(format: "%.5f, %.5f", lat, lng))
                            if let place = placeLabel ?? item.placeName {
                                infoRow("Place", place)
                            }
                        }
                    }
                }

                if let aids = item.albumIds, !aids.isEmpty {
                    let matched = (vm.albums + vm.sharedAlbums).filter { aids.contains($0.id) }
                    if !matched.isEmpty {
                        Section("Albums") {
                            ForEach(matched) { alb in
                                Label(alb.name, systemImage: "rectangle.stack")
                                    .font(.piks(13.5, weight: .medium))
                                    .foregroundStyle(c.ink)
                            }
                        }
                    }
                }

                let tags = decMeta?.tags ?? item.tags
                if !tags.isEmpty {
                    Section("Tags") {
                        FlowChipsView(items: tags) { tag in
                            Text("#\(tag)")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.accentInk)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(c.accentSoft)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
            .navigationTitle("Media Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                localUploadMeta = vm.container.database.getUploadMeta(serverMediaId: item.id)
                if item.isEncrypted {
                    decMeta = await vm.vault.getDecryptedMetadata(for: item)
                }
                let exif = decMeta?.exif ?? item.exif
                if let lat = exif?.latitude, let lng = exif?.longitude {
                    placeLabel = await vm.container.placeNameResolver.resolve(lat: lat, lng: lng)
                }
            }
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.piks(13.5)).foregroundStyle(c.muted)
            Spacer()
            Text(value).font(.piks(13.5, weight: .medium)).foregroundStyle(c.ink).multilineTextAlignment(.trailing)
        }
    }
}
