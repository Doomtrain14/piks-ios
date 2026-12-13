import SwiftUI
import UIKit
import AVFoundation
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
    @State private var isVideoFullscreen = false
    @State private var dragDismissOffset: CGFloat = 0
    @State private var isCurrentPageZoomed = false
    @State private var showInfoSheet = false
    @State private var showTagSheet = false

    public init(vm: PiksViewModel, items: [MediaItem], initialIndex: Int) {
        self.vm = vm
        self.mediaItems = items
        self._currentIndex = State(initialValue: min(max(0, initialIndex), max(0, items.count - 1)))
    }

    private var safeIndex: Int {
        guard !mediaItems.isEmpty else { return 0 }
        return min(max(0, currentIndex), mediaItems.count - 1)
    }

    private var currentItem: MediaItem? {
        guard !mediaItems.isEmpty else { return nil }
        return mediaItems[safeIndex]
    }

    public var body: some View {
        let dismissFraction = min(1.0, max(0.0, Double(dragDismissOffset) / 448.0))
        let backdropAlpha = max(0.22, 1.0 - dismissFraction * 0.78)
        let contentScale = CGFloat(max(0.86, 1.0 - dismissFraction * 0.14))
        let chromeDragAlpha = max(0.0, 1.0 - dismissFraction * 2.5)

        ZStack {
            Color.black
                .opacity(backdropAlpha)
                .ignoresSafeArea()

            if !mediaItems.isEmpty {
                TabView(selection: $currentIndex) {
                    ForEach(Array(mediaItems.enumerated()), id: \.element.id) { idx, item in
                        LightboxPageContent(
                            item: item,
                            vm: vm,
                            isCurrentPage: idx == safeIndex,
                            chromeVisible: chromeVisible,
                            hasFilmstrip: mediaItems.count > 1,
                            isVideoFullscreen: Binding(
                                get: { idx == safeIndex && isVideoFullscreen },
                                set: { fs in
                                    if idx == safeIndex {
                                        withAnimation(.easeInOut(duration: 0.22)) {
                                            isVideoFullscreen = fs
                                        }
                                    }
                                }
                            ),
                            isZoomed: $isCurrentPageZoomed,
                            onTapToggleChrome: { withAnimation(.easeInOut(duration: 0.18)) { chromeVisible.toggle() } }
                        )
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .scrollDisabled(isVideoFullscreen)
                .scaleEffect(contentScale)
                .offset(y: dragDismissOffset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { val in
                            guard !isCurrentPageZoomed && !isVideoFullscreen else { return }
                            if abs(val.translation.height) > abs(val.translation.width) * 1.4 && val.translation.height > 0 {
                                dragDismissOffset = val.translation.height
                            }
                        }
                        .onEnded { val in
                            guard !isCurrentPageZoomed && !isVideoFullscreen else {
                                dragDismissOffset = 0
                                return
                            }
                            if dragDismissOffset > 120 {
                                closeLightbox()
                            } else {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { dragDismissOffset = 0 }
                            }
                        }
                )
                .onChange(of: currentIndex) { _, newIdx in
                    isCurrentPageZoomed = false
                    isVideoFullscreen = false
                    dragDismissOffset = 0
                    let clamped = min(max(0, newIdx), max(0, mediaItems.count - 1))
                    if clamped != newIdx {
                        currentIndex = clamped
                    }
                    PiksHaptics.tick()
                    vm.lightboxIndex = mediaItems.isEmpty ? nil : clamped
                    vm.container.prefetcher.prefetchNeighbors(items: mediaItems, around: clamped)
                }
                .onChange(of: isCurrentPageZoomed) { _, zoomed in
                    if zoomed && dragDismissOffset != 0 {
                        dragDismissOffset = 0
                    }
                }
                .onAppear {
                    vm.container.prefetcher.prefetchNeighbors(items: mediaItems, around: safeIndex)
                }
            } else {
                Color.clear
                    .onAppear { closeLightbox() }
            }

            // Top & Bottom Chrome (hidden during dedicated Fullscreen Video mode)
            if chromeVisible && !isVideoFullscreen, let item = currentItem {
                VStack {
                    topBar(item)
                    Spacer()
                    if let dl = vm.activeDownload, dl.mediaId == item.id {
                        downloadProgressPill(dl)
                    }
                    bottomFilmstripAndActions(item)
                }
                .opacity(chromeDragAlpha)
                .transition(.opacity)
            }
        }
        .statusBarHidden(isVideoFullscreen)
        .persistentSystemOverlays(isVideoFullscreen ? .hidden : .automatic)
        .onChange(of: mediaItems.count) { _, newCount in
            if newCount == 0 {
                closeLightbox()
            } else if currentIndex >= newCount {
                currentIndex = newCount - 1
                vm.lightboxIndex = currentIndex
            }
        }
        .sheet(isPresented: $showInfoSheet) {
            if let item = currentItem {
                LightboxInfoSheet(item: item, vm: vm, canEditTags: !isTrashView && isOwnItem(item) && (!item.isEncrypted || vm.vault.isUnlocked()))
            }
        }
        .sheet(isPresented: $showTagSheet) {
            if let item = currentItem {
                let decMeta = item.isEncrypted ? vm.vault.getCachedMetadata(mediaId: item.id) : nil
                let currentTags = decMeta?.tags ?? item.tags
                let exif = decMeta?.exif ?? item.exif
                let cachedPlace = (exif?.latitude != nil && exif?.longitude != nil)
                    ? vm.container.placeNameResolver.cachedLabel(lat: exif!.latitude!, lng: exif!.longitude!)
                    : nil
                let ctxSuggestions = PiksTagContextSuggestions.forItem(
                    item,
                    decryptedMeta: decMeta,
                    placeName: cachedPlace ?? item.placeName
                )
                TagEditorSheet(
                    title: item.isEncrypted ? "Tags (Encrypted)" : "Tags",
                    initialTags: currentTags,
                    recentTags: vm.settings.recentTags,
                    suggestedTags: vm.topTags,
                    contextSuggestions: ctxSuggestions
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
        let subMeta: String = {
            var parts: [String] = []
            if mediaItems.count > 1 {
                parts.append("\(safeIndex + 1) of \(mediaItems.count)")
            }
            if item.isVideo {
                parts.append("Video")
                if let dur = item.durationSec, dur > 0 {
                    parts.append(Self.formatDuration(dur))
                }
            } else if let name = item.filename, !name.isEmpty, !item.isEncrypted {
                parts.append(name)
            }
            return parts.joined(separator: " · ")
        }()
        return HStack(spacing: 8) {
            lightboxTopCircleButton(icon: "chevron.left", label: "Close") {
                closeLightbox()
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if item.isEncrypted {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(c.accent)
                    }
                    Text(FormatUtils.formatDateTime(item.takenAt))
                        .font(.piks(13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                if !subMeta.isEmpty {
                    Text(subMeta)
                        .font(.piks(11))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }

            Spacer()

            if !isTrashView, let sharedAlb = vm.selectedAlbum, (sharedAlb.isShared || sharedAlb.isSharedWithMe) {
                lightboxTopCircleButton(icon: "bubble.left.and.bubble.right", label: "Comment") {
                    PiksHaptics.tap()
                    vm.openAlbumChat(album: sharedAlb, attachedMedia: item)
                }
            }

            if !isTrashView && own && (!item.isEncrypted || vm.vault.isUnlocked()) {
                let decMeta = item.isEncrypted ? vm.vault.getCachedMetadata(mediaId: item.id) : nil
                let hasTags = !(decMeta?.tags ?? item.tags).isEmpty
                lightboxTopCircleButton(icon: "tag", label: "Tags", tint: hasTags ? c.accent : .white) {
                    showTagSheet = true
                }
            }

            lightboxTopCircleButton(icon: "info.circle", label: "Info") {
                showInfoSheet = true
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.80), .black.opacity(0.32), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
        )
    }

    private func lightboxTopCircleButton(icon: String, label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(0.45)))
                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func downloadProgressPill(_ dl: DownloadProgressState) -> some View {
        Button {
            PiksHaptics.tap()
            vm.openDownloadsSheet()
        } label: {
            HStack(spacing: 8) {
                ProgressView().tint(.white).scaleEffect(0.8)
                Text(dl.percent.map { "\(dl.stage) (\($0)%)" } ?? dl.stage)
                    .font(.piks(12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.78))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 8)
    }

    /// Fixed-height bottom dock: Filmstrip + Unified Action Bar stay at the exact same position for both photos & videos.
    private func bottomFilmstripAndActions(_ item: MediaItem) -> some View {
        let own = isOwnItem(item)
        return VStack(spacing: 8) {
            // Mini thumbnail filmstrip (frosted glass capsule, smooth active expansion)
            if mediaItems.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 5) {
                            ForEach(Array(mediaItems.enumerated()), id: \.element.id) { idx, m in
                                let active = idx == safeIndex
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { currentIndex = idx }
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        PiksMediaThumbView(
                                            item: m,
                                            prefetcher: vm.container.prefetcher,
                                            vaultUnlocked: vm.vault.isUnlocked(),
                                            shareKeyVersion: vm.vault.shareKeyVersion,
                                            maxPixelSize: 120
                                        )
                                        if m.isVideo {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(2.5)
                                                .background(Color.black.opacity(0.65))
                                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                                .padding(2)
                                        }
                                    }
                                    .frame(width: active ? 50 : 38, height: active ? 44 : 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .opacity(active ? 1.0 : 0.58)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(active ? c.accent : .white.opacity(0.18), lineWidth: active ? 2 : 1)
                                    )
                                    .animation(.spring(response: 0.26, dampingFraction: 0.78), value: active)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color(hex: 0x14161B).opacity(0.78))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .padding(.horizontal, 12)
                    .onChange(of: currentIndex) { _, idx in
                        withAnimation { proxy.scrollTo(idx, anchor: .center) }
                    }
                    .onAppear {
                        proxy.scrollTo(currentIndex, anchor: .center)
                    }
                }
            }

            // Unified fixed-height Action Bar (ALWAYS present for both photos and videos -> zero filmstrip jump)
            HStack(spacing: 0) {
                if isTrashView {
                    lightboxAction(icon: "arrow.uturn.backward", label: "Restore", tint: c.accent) {
                        Task {
                            await vm.restoreFromTrash(ids: [item.id])
                            closeLightbox()
                        }
                    }
                    lightboxAction(icon: "trash.fill", label: "Delete", tint: c.danger) {
                        vm.requestPermanentDelete(ids: [item.id])
                    }
                } else {
                    if own {
                        lightboxAction(
                            icon: item.isFavorite ? "heart.fill" : "heart",
                            label: "Favorite",
                            tint: item.isFavorite ? Color(hex: 0xFF4D6D) : .white
                        ) {
                            Task { await vm.toggleFavorite(item) }
                        }
                        lightboxAction(icon: "rectangle.stack.badge.plus", label: "Album") {
                            vm.albumPickerTargetIds = [item.id]
                        }
                    }
                    if item.isVideo {
                        lightboxAction(icon: "arrow.up.left.and.arrow.down.right", label: "Fullscreen") {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                isVideoFullscreen = true
                            }
                        }
                    } else if own && (!item.isEncrypted || vm.vault.isUnlocked()) {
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
            .frame(maxWidth: 540)
            .frame(height: 54)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
        }
        .padding(.top, 10)
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.55), .black.opacity(0.88)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private func lightboxAction(icon: String, label: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button {
            PiksHaptics.tap()
            action()
        } label: {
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
    let chromeVisible: Bool
    let hasFilmstrip: Bool
    @Binding var isVideoFullscreen: Bool
    @Binding var isZoomed: Bool
    let onTapToggleChrome: () -> Void

    @State private var fullImage: UIImage?
    @State private var thumbImage: UIImage?
    @State private var loadingFullStage: String? = nil
    @State private var loadingFullPercent: Int? = nil
    @State private var fullLoadFailed = false
    @State private var reloadTick = 0
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var player: AVPlayer?
    @State private var encryptedLoader: PiksEncryptedResourceLoader?
    @State private var loadingVideo = false

    private func clampedOffset(_ proposed: CGSize, scale: CGFloat, in containerSize: CGSize) -> CGSize {
        guard scale > 1.0 else { return .zero }
        let maxX = max(0, (containerSize.width * (scale - 1.0)) / 2.0)
        let maxY = max(0, (containerSize.height * (scale - 1.0)) / 2.0)
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        panOffset = .zero
        lastPanOffset = .zero
        if isCurrentPage {
            isZoomed = false
        }
    }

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
                PiksVideoPlaybackSurface(
                    item: item,
                    player: player,
                    posterImage: thumbImage,
                    loadingVideo: loadingVideo,
                    isCurrentPage: isCurrentPage,
                    chromeVisible: chromeVisible,
                    hasFilmstrip: hasFilmstrip,
                    isFullscreen: $isVideoFullscreen,
                    onTapToggleChrome: onTapToggleChrome
                )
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
                            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
                            try? AVAudioSession.sharedInstance().setActive(true)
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
                        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
                        try? AVAudioSession.sharedInstance().setActive(true)
                        player?.play()
                    }
                }
                .onDisappear {
                    player?.pause()
                    encryptedLoader?.release()
                    encryptedLoader = nil
                    player = nil
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            } else {
                // Progressive low-res -> full-res HD image with accumulated/clamped pinch & double-tap zoom
                GeometryReader { geo in
                    let isZoomedNow = zoomScale > 1.05
                    let panGesture = DragGesture(minimumDistance: isZoomedNow ? 5 : 100_000)
                        .onChanged { val in
                            guard zoomScale > 1.05 else { return }
                            let proposed = CGSize(
                                width: lastPanOffset.width + val.translation.width,
                                height: lastPanOffset.height + val.translation.height
                            )
                            panOffset = clampedOffset(proposed, scale: zoomScale, in: geo.size)
                        }
                        .onEnded { val in
                            guard zoomScale > 1.05 else { return }
                            let proposed = CGSize(
                                width: lastPanOffset.width + val.translation.width,
                                height: lastPanOffset.height + val.translation.height
                            )
                            let finalOffset = clampedOffset(proposed, scale: zoomScale, in: geo.size)
                            panOffset = finalOffset
                            lastPanOffset = finalOffset
                        }

                    ZStack {
                        if let display = fullImage ?? thumbImage {
                            Image(uiImage: display)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .scaleEffect(zoomScale)
                                .offset(panOffset)
                                .gesture(
                                    MagnificationGesture()
                                        .onChanged { val in
                                            let nextScale = min(5.0, max(1.0, lastZoomScale * val))
                                            zoomScale = nextScale
                                            panOffset = clampedOffset(lastPanOffset, scale: nextScale, in: geo.size)
                                            if isCurrentPage { isZoomed = nextScale > 1.05 }
                                        }
                                        .onEnded { _ in
                                            if zoomScale <= 1.05 {
                                                withAnimation(.spring(response: 0.25)) {
                                                    resetZoom()
                                                }
                                            } else {
                                                lastZoomScale = zoomScale
                                                let clamped = clampedOffset(panOffset, scale: zoomScale, in: geo.size)
                                                panOffset = clamped
                                                lastPanOffset = clamped
                                                if isCurrentPage { isZoomed = true }
                                            }
                                        }
                                )
                                .highPriorityGesture(panGesture)
                                .onTapGesture(count: 2) {
                                    withAnimation(.spring(response: 0.28)) {
                                        if zoomScale > 1.2 {
                                            resetZoom()
                                        } else {
                                            zoomScale = 2.5
                                            lastZoomScale = 2.5
                                            panOffset = .zero
                                            lastPanOffset = .zero
                                            if isCurrentPage { isZoomed = true }
                                        }
                                    }
                                }
                                .onTapGesture(count: 1) {
                                    onTapToggleChrome()
                                }
                        } else if fullLoadFailed {
                            VStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(Color(hex: 0xFB7185))
                                Text("Failed to load full-resolution photo")
                                    .font(.piks(14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Button {
                                    PiksHaptics.tap()
                                    fullLoadFailed = false
                                    reloadTick += 1
                                } label: {
                                    Label("Retry", systemImage: "arrow.clockwise")
                                        .font(.piks(13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(Color(hex: 0x448AFF))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            VStack(spacing: 10) {
                                ProgressView().tint(.white)
                                if let stage = loadingFullStage {
                                    Text(loadingFullPercent.map { "\(stage) \($0)%" } ?? stage)
                                        .font(.piks(12.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }

                        // Subtle HD progress pill while upgrading from cached thumbnail -> full-res
                        if fullImage == nil && thumbImage != nil, let stage = loadingFullStage {
                            VStack {
                                Spacer()
                                HStack(spacing: 6) {
                                    ProgressView().tint(.white).scaleEffect(0.7)
                                    Text(loadingFullPercent.map { "\(stage) \($0)%" } ?? stage)
                                        .font(.piks(11.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.black.opacity(0.65))
                                .clipShape(Capsule())
                                .padding(.bottom, chromeVisible ? (hasFilmstrip ? 142 : 78) : 22)
                            }
                            .allowsHitTesting(false)
                        } else if fullImage == nil && thumbImage != nil && fullLoadFailed {
                            VStack {
                                Spacer()
                                Button {
                                    PiksHaptics.tap()
                                    fullLoadFailed = false
                                    reloadTick += 1
                                } label: {
                                    Label("Retry HD", systemImage: "arrow.clockwise")
                                        .font(.piks(12, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(.black.opacity(0.75))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .padding(.bottom, chromeVisible ? (hasFilmstrip ? 142 : 78) : 22)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                }
                .onChange(of: isCurrentPage) { _, active in
                    if !active && zoomScale > 1.0 {
                        resetZoom()
                    }
                }
                .task(id: "\(item.id)_\(vm.vault.isUnlocked())_\(reloadTick)") {
                    if item.isEncrypted && !vm.vault.isUnlocked() && vm.vault.unwrapItemFileKey(item) == nil {
                        thumbImage = nil
                        fullImage = nil
                        loadingFullStage = nil
                        loadingFullPercent = nil
                        fullLoadFailed = false
                        return
                    }
                    fullLoadFailed = false
                    thumbImage = vm.container.prefetcher.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted)
                    if thumbImage == nil {
                        thumbImage = await vm.container.prefetcher.loadThumbnail(for: item, maxPixelSize: 640)
                    }
                    let loaded = await vm.container.prefetcher.loadFullImage(
                        for: item,
                        skipRamCache: reloadTick > 0,
                        onProgress: { stage, pct in
                            Task { @MainActor in
                                loadingFullStage = stage
                                loadingFullPercent = pct
                            }
                        }
                    )
                    loadingFullStage = nil
                    loadingFullPercent = nil
                    if let loaded {
                        fullImage = loaded
                        if item.isEncrypted && !item.hasThumb && vm.vault.isUnlocked() {
                            Task.detached(priority: .utility) {
                                await vm.container.prefetcher.repairEncryptedPhotoThumbnailIfNeeded(item: item, image: loaded)
                            }
                        }
                    } else {
                        fullLoadFailed = true
                    }
                }
            }
        }
    }
}

// MARK: - Clean AVPlayerLayer Canvas & Fullscreen Video Surface

private final class PlayerLayerHostView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct PiksVideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    let fillScreen: Bool

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let v = PlayerLayerHostView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
        return v
    }

    func updateUIView(_ uiView: PlayerLayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        let targetGravity: AVLayerVideoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != targetGravity {
            uiView.playerLayer.videoGravity = targetGravity
        }
    }
}

private struct PiksVideoPlaybackSurface: View {
    @Environment(\.piksColors) private var c
    let item: MediaItem
    let player: AVPlayer?
    let posterImage: UIImage?
    let loadingVideo: Bool
    let isCurrentPage: Bool
    let chromeVisible: Bool
    let hasFilmstrip: Bool
    @Binding var isFullscreen: Bool
    let onTapToggleChrome: () -> Void

    @State private var isPlaying = true
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var isMuted = false
    @State private var playbackRate: Float = 1.0
    @State private var fillScreen = false
    @State private var fullscreenControlsVisible = true
    @State private var seekFeedback: String? = nil
    @State private var seekFeedbackSeq = 0

    private var shownTime: Double { isScrubbing ? scrubTime : currentTime }
    private var safeDuration: Double { max(duration, max(item.durationSec ?? 0, 0.1)) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                if let player {
                    PiksVideoLayerView(player: player, fillScreen: isFullscreen && fillScreen)
                        .ignoresSafeArea()
                } else if let posterImage {
                    Image(uiImage: posterImage)
                        .resizable()
                        .scaledToFit()
                }

                // Transparent gesture layer: single tap toggles chrome/controls, double-tap left/right seeks ±10s
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        let w = max(1, geo.size.width)
                        if location.x < w * 0.35 {
                            seek(by: -10)
                        } else if location.x > w * 0.65 {
                            seek(by: 10)
                        } else {
                            togglePlayPause()
                        }
                    }
                    .onTapGesture(count: 1) {
                        if isFullscreen {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                fullscreenControlsVisible.toggle()
                            }
                        } else {
                            onTapToggleChrome()
                        }
                    }

                if loadingVideo {
                    HStack(spacing: 10) {
                        ProgressView().tint(c.accent)
                        Text(item.isEncrypted ? "Decrypting video stream…" : "Buffering video…")
                            .font(.piks(12.5, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.72))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                }

                if let seekFeedback {
                    Text(seekFeedback)
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.74))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }

                // Inline Lightbox floating transport pill — cleanly above the fixed filmstrip + action dock
                if !isFullscreen && chromeVisible && player != nil {
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Button { togglePlayPause() } label: {
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain)

                            Text(LightboxScreen.formatDuration(shownTime))
                                .font(.piks(11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                                .monospacedDigit()

                            Slider(
                                value: Binding(
                                    get: { min(max(0, shownTime), safeDuration) },
                                    set: { val in
                                        isScrubbing = true
                                        scrubTime = val
                                    }
                                ),
                                in: 0...safeDuration,
                                onEditingChanged: { editing in
                                    if !editing {
                                        seek(to: scrubTime)
                                        isScrubbing = false
                                    }
                                }
                            )
                            .tint(c.accent)

                            Text(LightboxScreen.formatDuration(safeDuration))
                                .font(.piks(11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.7))
                                .monospacedDigit()

                            Button { toggleMute() } label: {
                                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)

                            Button {
                                PiksHaptics.tap()
                                isFullscreen = true
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Fullscreen video")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(maxWidth: 560)
                        .background(Capsule().fill(Color(hex: 0x14161B).opacity(0.84)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                        .padding(.horizontal, 14)
                        .padding(.bottom, hasFilmstrip ? 138 : 74)
                    }
                    .transition(.opacity)
                }

                // Dedicated Fullscreen Video Overlay
                if isFullscreen && fullscreenControlsVisible && player != nil {
                    ZStack {
                        // Center -10s | Play/Pause | +10s
                        if !loadingVideo {
                            HStack(spacing: 30) {
                                Button { seek(by: -10) } label: {
                                    Image(systemName: "gobackward.10")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 48, height: 48)
                                        .background(Circle().fill(Color.black.opacity(0.52)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                                }
                                .buttonStyle(.plain)

                                Button { togglePlayPause() } label: {
                                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 28, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 64, height: 64)
                                        .background(Circle().fill(Color.black.opacity(0.62)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.24), lineWidth: 1.5))
                                }
                                .buttonStyle(.plain)

                                Button { seek(by: 10) } label: {
                                    Image(systemName: "goforward.10")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 48, height: 48)
                                        .background(Circle().fill(Color.black.opacity(0.52)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        VStack {
                            // Fullscreen Top Bar
                            HStack(spacing: 10) {
                                Button {
                                    PiksHaptics.tap()
                                    isFullscreen = false
                                } label: {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 38, height: 38)
                                        .background(Circle().fill(Color.black.opacity(0.5)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Exit fullscreen")

                                Text(item.isEncrypted ? "Encrypted Video" : (item.filename ?? "Video"))
                                    .font(.piks(14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                Spacer()

                                // Playback speed cycle
                                Button { cycleSpeed() } label: {
                                    let label = playbackRate == 1.0 ? "1×" : String(format: "%g×", playbackRate)
                                    Text(label)
                                        .font(.piks(12, weight: .semibold))
                                        .foregroundStyle(playbackRate != 1.0 ? c.accent : .white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.black.opacity(0.52)))
                                        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                                }
                                .buttonStyle(.plain)

                                // Fit / Fill toggle
                                Button {
                                    PiksHaptics.tap()
                                    fillScreen.toggle()
                                } label: {
                                    Image(systemName: fillScreen ? "arrow.down.right.and.arrow.up.left.square" : "aspectratio")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(fillScreen ? c.accent : .white)
                                        .frame(width: 38, height: 38)
                                        .background(Circle().fill(Color.black.opacity(0.5)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(fillScreen ? "Fit video" : "Fill screen")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(
                                LinearGradient(colors: [.black.opacity(0.78), .clear], startPoint: .top, endPoint: .bottom)
                                    .ignoresSafeArea(edges: .top)
                            )

                            Spacer()

                            // Fullscreen Bottom Seek Bar
                            HStack(spacing: 10) {
                                Text(LightboxScreen.formatDuration(shownTime))
                                    .font(.piks(12, weight: .medium))
                                    .foregroundStyle(.white)
                                    .monospacedDigit()

                                Slider(
                                    value: Binding(
                                        get: { min(max(0, shownTime), safeDuration) },
                                        set: { val in
                                            isScrubbing = true
                                            scrubTime = val
                                        }
                                    ),
                                    in: 0...safeDuration,
                                    onEditingChanged: { editing in
                                        if !editing {
                                            seek(to: scrubTime)
                                            isScrubbing = false
                                        }
                                    }
                                )
                                .tint(c.accent)

                                Text(LightboxScreen.formatDuration(safeDuration))
                                    .font(.piks(12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .monospacedDigit()

                                Button { toggleMute() } label: {
                                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    PiksHaptics.tap()
                                    isFullscreen = false
                                } label: {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)
                            .background(
                                LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                                    .ignoresSafeArea(edges: .bottom)
                            )
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .onChange(of: isFullscreen) { _, fs in
            if fs {
                fullscreenControlsVisible = true
            } else {
                fillScreen = false
            }
        }
        .task(id: "\(isCurrentPage)_\(player != nil)") {
            guard isCurrentPage, let player else { return }
            while !Task.isCancelled {
                if !isScrubbing {
                    let t = player.currentTime().seconds
                    if t.isFinite && t >= 0 { currentTime = t }
                }
                if let d = player.currentItem?.duration.seconds, d.isFinite && d > 0 {
                    duration = d
                }
                isPlaying = player.timeControlStatus == .playing || player.rate > 0
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        .task(id: "\(isFullscreen)_\(fullscreenControlsVisible)_\(isPlaying)_\(isScrubbing)") {
            guard isFullscreen && fullscreenControlsVisible && isPlaying && !isScrubbing else { return }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                fullscreenControlsVisible = false
            }
        }
        .task(id: seekFeedbackSeq) {
            guard seekFeedback != nil else { return }
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { seekFeedback = nil }
        }
    }

    private func togglePlayPause() {
        guard let player else { return }
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0 && currentTime >= duration - 0.3 {
                player.seek(to: .zero)
                currentTime = 0
            }
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
        }
    }

    private func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = min(max(0, seconds), safeDuration)
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    private func seek(by delta: Double) {
        seek(to: currentTime + delta)
        withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
            seekFeedback = delta < 0 ? "-10s" : "+10s"
        }
        seekFeedbackSeq += 1
    }

    private func toggleMute() {
        guard let player else { return }
        isMuted.toggle()
        player.isMuted = isMuted
    }

    private func cycleSpeed() {
        guard let player else { return }
        let speeds: [Float] = [0.5, 1.0, 1.25, 1.5, 2.0]
        let idx = speeds.firstIndex { abs($0 - playbackRate) < 0.05 } ?? 1
        let next = speeds[(idx + 1) % speeds.count]
        playbackRate = next
        if isPlaying {
            player.rate = next
        }
    }
}

private struct LightboxInfoSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    let item: MediaItem
    @Bindable var vm: PiksViewModel
    let canEditTags: Bool

    @State private var decMeta: EncryptedMediaMetadata?
    @State private var localUploadMeta: MediaUploadMetaEntity?
    @State private var placeLabel: String?
    @State private var editableTags: [String] = []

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
                    if item.isVideo, let dur = item.durationSec, dur > 0 {
                        infoRow("Duration", FormatUtils.formatDuration(dur))
                    }
                    infoRow("Size", FormatUtils.formatBytes(decMeta?.originalSize ?? item.sizeBytes))
                    infoRow("Cloud Sync", item.storageStatus)
                    let quality = decMeta?.uploadQuality ?? localUploadMeta?.uploadQuality ?? item.uploadQuality
                    if let lum = localUploadMeta, lum.uploadQuality == "storage_saver", lum.originalSizeBytes > lum.uploadedSizeBytes {
                        let saved = lum.originalSizeBytes - lum.uploadedSizeBytes
                        let pct = StorageSaverPolicy.computeSavedPercentage(uploadedPlaintextBytes: lum.uploadedSizeBytes, savedBytes: saved)
                        infoRow("Upload Quality", pct > 0 ? "Storage Saver (saved \(pct)%)" : "Storage Saver")
                        infoRow("Space Saved", FormatUtils.formatBytes(saved))
                    } else if quality == "storage_saver", let saved = decMeta?.savedBytes, saved > 0 {
                        let uploadedPlain = decMeta?.originalSize ?? item.sizeBytes
                        let pct = StorageSaverPolicy.computeSavedPercentage(uploadedPlaintextBytes: uploadedPlain, savedBytes: saved)
                        infoRow("Upload Quality", pct > 0 ? "Storage Saver (saved \(pct)%)" : "Storage Saver")
                        infoRow("Space Saved", FormatUtils.formatBytes(saved))
                    } else {
                        infoRow("Upload Quality", quality == "storage_saver" ? "Storage Saver" : "Original")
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

                if canEditTags {
                    Section(item.isEncrypted ? "Tags (Encrypted)" : "Tags") {
                        PiksTagEditorSection(
                            currentTags: editableTags,
                            recentTags: vm.settings.recentTags,
                            libraryTags: vm.topTags,
                            contextSuggestions: PiksTagContextSuggestions.forItem(
                                item,
                                decryptedMeta: decMeta,
                                placeName: placeLabel ?? item.placeName
                            ),
                            onAddTag: { tag in
                                guard !editableTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
                                editableTags.append(tag)
                                let next = editableTags
                                Task { await vm.saveTags(for: item, newTags: next) }
                            },
                            onRemoveTag: { tag in
                                editableTags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                let next = editableTags
                                Task { await vm.saveTags(for: item, newTags: next) }
                            }
                        )
                        .padding(.vertical, 4)
                    }
                } else if !editableTags.isEmpty {
                    Section("Tags") {
                        FlowChipsView(items: editableTags) { tag in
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
                editableTags = item.isEncrypted
                    ? (vm.vault.getCachedMetadata(mediaId: item.id)?.tags ?? item.tags)
                    : item.tags
                localUploadMeta = vm.container.database.getUploadMeta(serverMediaId: item.id)
                if item.isEncrypted {
                    decMeta = await vm.vault.getDecryptedMetadata(for: item)
                    if let t = decMeta?.tags {
                        editableTags = t
                    }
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
