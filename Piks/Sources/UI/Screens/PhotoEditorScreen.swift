import SwiftUI
import PiksCore

/// In-app non-destructive Photo Editor matching Android's PhotoEditorScreen 1:1:
/// - Dark studio chrome (#0A0A0D stage / #141418 control deck)
/// - Top Save dropdown menu (Save copy to Piks / Save to Device / Share edited) + Reset
/// - Single active adjustment channel slider with live numeric readout (+12, 110%)
/// - Bottom Crop & Rotate | Adjust pill switcher
public struct PhotoEditorScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let item: MediaItem

    @State private var sourceImage: UIImage?
    @State private var previewBaseImage: UIImage?
    @State private var previewImage: UIImage?
    @State private var loadingImage = true
    @State private var loadFailed = false
    @State private var params = PhotoEditParams()
    @State private var selectedAspect: CropAspectPreset = .free
    @State private var activeTab: EditorTab = .crop
    @State private var activeAdjust: AdjustChannel = .brightness
    @State private var exporting = false
    @State private var previewRenderTask: Task<Void, Never>? = nil

    private enum EditorTab {
        case crop
        case adjust
    }

    private enum AdjustChannel: String, CaseIterable {
        case brightness = "Brightness"
        case contrast = "Contrast"
        case saturation = "Saturation"
        case warmth = "Warmth"
    }

    private static let studioBg = Color(hex: 0x0A0A0D)
    private static let deckBg = Color(hex: 0x141418)

    public var body: some View {
        VStack(spacing: 0) {
            // Top dark studio toolbar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        vm.editingMedia = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(exporting)

                    Text("Edit Photo")
                        .font(.piks(16, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                if params.hasChanges {
                    Button {
                        PiksHaptics.tap()
                        params = PhotoEditParams()
                        selectedAspect = .free
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(exporting)
                    .accessibilityLabel("Reset edits")
                }

                Menu {
                    Button {
                        PiksHaptics.tap()
                        Task { await exportCopyToPiks() }
                    } label: {
                        Label("Save copy to Piks", systemImage: "icloud.and.arrow.up")
                    }
                    Button {
                        PiksHaptics.tap()
                        Task { await exportToDevice() }
                    } label: {
                        Label("Save to Device", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        PiksHaptics.tap()
                        Task { await exportAndShare() }
                    } label: {
                        Label("Share edited", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    HStack(spacing: 6) {
                        if exporting {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "tray.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(exporting ? "Saving…" : "Save")
                            .font(.piks(13.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(sourceImage != nil && !exporting ? c.accent : Color.white.opacity(0.16))
                    .clipShape(Capsule())
                }
                .disabled(sourceImage == nil || exporting)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(Self.studioBg)

            // Main live preview stage + interactive draggable crop frame
            GeometryReader { geo in
                ZStack {
                    Self.studioBg
                    if let img = previewImage ?? previewBaseImage ?? sourceImage {
                        let stageSize = CGSize(
                            width: max(1, geo.size.width - 32),
                            height: max(1, geo.size.height - 16)
                        )
                        let fitted = fittedImageRect(stageSize: stageSize, imageSize: img.size)

                        ZStack {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: stageSize.width, height: stageSize.height)

                            if activeTab == .crop && fitted.width > 1 && fitted.height > 1 {
                                PhotoCropOverlay(
                                    imageBounds: fitted,
                                    crop: $params.crop,
                                    aspectRatio: selectedAspect.ratio,
                                    accentColor: c.accent
                                )
                                .frame(width: stageSize.width, height: stageSize.height)
                            } else if !params.crop.isFullFrame && fitted.width > 1 && fitted.height > 1 {
                                PhotoCropScrimCanvas(
                                    imageBounds: fitted,
                                    crop: params.crop,
                                    drawGuides: false,
                                    accentColor: c.accent
                                )
                                .frame(width: stageSize.width, height: stageSize.height)
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: stageSize.width, height: stageSize.height)
                    } else if loadFailed {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(Color(hex: 0xFB7185))
                            Text("Couldn't load photo for editing")
                                .font(.piks(14, weight: .semibold))
                                .foregroundStyle(.white)
                            Button("Retry") {
                                Task { await loadSourceImage() }
                            }
                            .font(.piks(13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(c.accent)
                            .clipShape(Capsule())
                        }
                    } else {
                        VStack(spacing: 10) {
                            ProgressView().tint(c.accent)
                            Text("Loading full photo…")
                                .font(.piks(12.5))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom dark studio control panel (#141418)
            VStack(spacing: 12) {
                if activeTab == .crop {
                    // Aspect ratio preset pills
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CropAspectPreset.allCases) { preset in
                                let active = selectedAspect == preset
                                Button {
                                    PiksHaptics.tap()
                                    selectedAspect = preset
                                    applyAspect(preset)
                                } label: {
                                    Text(preset.label)
                                        .font(.piks(12.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(active ? c.accent : Color.white.opacity(0.08))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Rotate L / Rotate R / Flip quick actions
                    HStack(spacing: 0) {
                        editorQuickAction(icon: "rotate.left", label: "Rotate L") {
                            PiksHaptics.tap()
                            selectedAspect = .free
                            params = params.rotatedLeft()
                        }
                        editorQuickAction(icon: "rotate.right", label: "Rotate R") {
                            PiksHaptics.tap()
                            selectedAspect = .free
                            params = params.rotatedRight()
                        }
                        editorQuickAction(
                            icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                            label: "Flip",
                            active: params.flipHorizontal
                        ) {
                            PiksHaptics.tap()
                            params = params.toggledFlip()
                        }
                    }
                } else {
                    // Adjustment channel chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AdjustChannel.allCases, id: \.self) { channel in
                                let selected = activeAdjust == channel
                                let modified = isChannelModified(channel)
                                Button {
                                    PiksHaptics.tap()
                                    activeAdjust = channel
                                } label: {
                                    Text(channel.rawValue)
                                        .font(.piks(12.5, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(
                                            selected
                                                ? c.accent
                                                : (modified ? c.accent.opacity(0.28) : Color.white.opacity(0.08))
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Single active adjustment slider with live numeric readout
                    VStack(spacing: 4) {
                        HStack {
                            Text(activeAdjust.rawValue)
                                .font(.piks(12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                            Spacer()
                            Text(activeChannelDisplayText)
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                        }
                        Slider(value: activeChannelBinding, in: activeChannelRange)
                            .tint(c.accent)
                    }
                }

                // Bottom mode pill switcher (Crop & Rotate | Adjust)
                HStack(spacing: 6) {
                    editorModePill(
                        icon: "crop",
                        label: "Crop & Rotate",
                        active: activeTab == .crop
                    ) {
                        if activeTab != .crop { PiksHaptics.tick() }
                        activeTab = .crop
                    }
                    editorModePill(
                        icon: "slider.horizontal.3",
                        label: "Adjust",
                        active: activeTab == .adjust
                    ) {
                        if activeTab != .adjust { PiksHaptics.tick() }
                        activeTab = .adjust
                    }
                }
                .padding(4)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(Self.deckBg)
        }
        .background(Self.studioBg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            await loadSourceImage()
        }
        .onChange(of: previewRenderSignature) { _, _ in
            schedulePreviewRender()
        }
        .onDisappear {
            previewRenderTask?.cancel()
        }
    }

    private var previewRenderSignature: String {
        "\(params.rotationDegrees)_\(params.flipHorizontal)_\(params.brightness)_\(params.contrast)_\(params.saturation)_\(params.warmth)"
    }

    private func fittedImageRect(stageSize: CGSize, imageSize: CGSize) -> CGRect {
        guard stageSize.width > 0, stageSize.height > 0, imageSize.width > 0, imageSize.height > 0 else {
            return .zero
        }
        let stageAspect = stageSize.width / stageSize.height
        let imgAspect = imageSize.width / imageSize.height
        let fittedW: CGFloat
        let fittedH: CGFloat
        if imgAspect > stageAspect {
            fittedW = stageSize.width
            fittedH = fittedW / imgAspect
        } else {
            fittedH = stageSize.height
            fittedW = fittedH * imgAspect
        }
        return CGRect(
            x: (stageSize.width - fittedW) / 2,
            y: (stageSize.height - fittedH) / 2,
            width: fittedW,
            height: fittedH
        )
    }

    private func isChannelModified(_ channel: AdjustChannel) -> Bool {
        switch channel {
        case .brightness: return params.brightness != 0
        case .contrast: return params.contrast != 1
        case .saturation: return params.saturation != 1
        case .warmth: return params.warmth != 0
        }
    }

    private var activeChannelBinding: Binding<Float> {
        switch activeAdjust {
        case .brightness: return $params.brightness
        case .contrast: return $params.contrast
        case .saturation: return $params.saturation
        case .warmth: return $params.warmth
        }
    }

    private var activeChannelRange: ClosedRange<Float> {
        switch activeAdjust {
        case .brightness: return -50...50
        case .contrast: return 0.5...1.5
        case .saturation: return 0...2
        case .warmth: return -50...50
        }
    }

    private var activeChannelDisplayText: String {
        switch activeAdjust {
        case .brightness:
            let v = Int(params.brightness.rounded())
            return v > 0 ? "+\(v)" : "\(v)"
        case .contrast:
            return "\(Int((params.contrast * 100).rounded()))%"
        case .saturation:
            return "\(Int((params.saturation * 100).rounded()))%"
        case .warmth:
            let v = Int(params.warmth.rounded())
            return v > 0 ? "+\(v)" : "\(v)"
        }
    }

    private func editorQuickAction(icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(active ? c.accent : .white)
                Text(label)
                    .font(.piks(11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(active ? c.accent.opacity(0.25) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func editorModePill(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(label)
                    .font(.piks(12.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(active ? c.accent : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadSourceImage() async {
        loadingImage = true
        loadFailed = false
        guard let loaded = await vm.container.prefetcher.loadFullImage(for: item) else {
            loadingImage = false
            loadFailed = true
            return
        }
        let downsampled = await Task.detached(priority: .userInitiated) {
            PhotoEditEngine.downsampleForPreview(loaded, maxDimension: 1200)
        }.value
        sourceImage = loaded
        previewBaseImage = downsampled
        previewImage = downsampled
        loadingImage = false
        if params.hasChanges {
            schedulePreviewRender()
        }
    }

    private func applyAspect(_ preset: CropAspectPreset) {
        guard let img = previewBaseImage ?? sourceImage else { return }
        let rotated = (params.rotationDegrees % 180) != 0
        let w = rotated ? img.size.height : img.size.width
        let h = rotated ? img.size.width : img.size.height
        let imgAspect = Float(w / max(1, h))
        params.crop = NormalizedCropRect.forAspectRatio(imageAspect: imgAspect, targetAspect: preset.ratio)
    }

    private func schedulePreviewRender() {
        previewRenderTask?.cancel()
        guard let base = previewBaseImage ?? sourceImage else { return }
        let currentParams = params
        previewRenderTask = Task {
            try? await Task.sleep(nanoseconds: 16_000_000)
            guard !Task.isCancelled else { return }
            let rendered = await Task.detached(priority: .userInitiated) {
                // Keep preview uncropped so the interactive CropOverlay sits directly over the full rotated/color-adjusted frame
                PhotoEditEngine.render(image: base, params: currentParams, applyCrop: false)
            }.value
            guard !Task.isCancelled, let rendered else { return }
            previewImage = rendered
        }
    }

    private func writeEditedTempFile() async -> URL? {
        guard let img = sourceImage else { return nil }
        let currentParams = params
        let baseName = ((item.filename ?? "photo") as NSString).deletingPathExtension
        let mediaCache = vm.container.mediaCache
        let cacheKey = PiksMediaCache.photoFullKey(item.id)
        let isVault = item.isEncrypted
        return await Task.detached(priority: .userInitiated) {
            let origBytes = mediaCache.get(key: cacheKey, vault: isVault)
            guard let jpeg = PhotoEditEngine.exportJpeg(
                image: img,
                params: currentParams,
                originalBytesForExif: origBytes
            ) else {
                return nil
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_edited", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let out = dir.appendingPathComponent("\(baseName)_edited_\(Int(Date().timeIntervalSince1970)).jpg")
            do {
                try jpeg.write(to: out)
                return out
            } catch {
                return nil
            }
        }.value
    }

    private func exportCopyToPiks() async {
        exporting = true
        defer { exporting = false }
        guard let fileURL = await writeEditedTempFile() else {
            vm.showToast("Failed to render edited image")
            return
        }
        vm.enqueueLocalFiles(
            urls: [fileURL],
            encrypt: item.isEncrypted && vm.vault.isUnlocked(),
            uploadQuality: .original,
            storageSaverTarget: .both,
            albumId: vm.selectedAlbumId
        )
        vm.editingMedia = nil
    }

    private func exportToDevice() async {
        exporting = true
        defer { exporting = false }
        guard let fileURL = await writeEditedTempFile() else {
            vm.showToast("Failed to render edited image")
            return
        }
        defer { try? FileManager.default.removeItem(at: fileURL) }
        do {
            try await vm.container.downloader.saveFileToPhotos(fileURL: fileURL, isVideo: false)
            vm.showToast("Saved edited photo to Photos")
            vm.editingMedia = nil
        } catch {
            vm.showToast("Save failed: \(error.localizedDescription)")
        }
    }

    private func exportAndShare() async {
        exporting = true
        defer { exporting = false }
        guard let fileURL = await writeEditedTempFile() else {
            vm.showToast("Failed to render edited image")
            return
        }
        vm.presentSheetAfterDismiss(.shareActivity([fileURL]))
    }
}

// MARK: - Interactive 4-Corner + Move Crop Overlay (matches Android CropOverlay 1:1)

private enum CropDragHandle {
    case topLeft, topRight, bottomLeft, bottomRight, move
}

private struct PhotoCropOverlay: View {
    let imageBounds: CGRect
    @Binding var crop: NormalizedCropRect
    let aspectRatio: Float?
    let accentColor: Color

    @State private var activeHandle: CropDragHandle? = nil
    @State private var dragStartCrop: NormalizedCropRect = NormalizedCropRect()

    var body: some View {
        PhotoCropScrimCanvas(
            imageBounds: imageBounds,
            crop: crop,
            drawGuides: true,
            accentColor: accentColor
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    guard imageBounds.width > 1, imageBounds.height > 1 else { return }
                    if activeHandle == nil {
                        let l = imageBounds.minX + CGFloat(crop.left) * imageBounds.width
                        let t = imageBounds.minY + CGFloat(crop.top) * imageBounds.height
                        let r = imageBounds.minX + CGFloat(crop.right) * imageBounds.width
                        let b = imageBounds.minY + CGFloat(crop.bottom) * imageBounds.height
                        let slop: CGFloat = 34
                        let p = val.startLocation
                        if abs(p.x - l) < slop && abs(p.y - t) < slop {
                            activeHandle = .topLeft
                        } else if abs(p.x - r) < slop && abs(p.y - t) < slop {
                            activeHandle = .topRight
                        } else if abs(p.x - l) < slop && abs(p.y - b) < slop {
                            activeHandle = .bottomLeft
                        } else if abs(p.x - r) < slop && abs(p.y - b) < slop {
                            activeHandle = .bottomRight
                        } else if p.x >= l && p.x <= r && p.y >= t && p.y <= b {
                            activeHandle = .move
                        } else {
                            return
                        }
                        dragStartCrop = crop
                        PiksHaptics.tick()
                    }
                    guard let handle = activeHandle else { return }
                    let dx = Float(val.translation.width / imageBounds.width)
                    let dy = Float(val.translation.height / imageBounds.height)
                    let minSpan = NormalizedCropRect.minCropSpan
                    let imgAspect = Float(imageBounds.width / imageBounds.height)
                    let cur = dragStartCrop

                    switch handle {
                    case .move:
                        let w = cur.right - cur.left
                        let h = cur.bottom - cur.top
                        let nl = min(max(cur.left + dx, 0), 1 - w)
                        let nt = min(max(cur.top + dy, 0), 1 - h)
                        crop = NormalizedCropRect(left: nl, top: nt, right: nl + w, bottom: nt + h)

                    case .topLeft:
                        var nl = min(max(cur.left + dx, 0), cur.right - minSpan)
                        var nt = min(max(cur.top + dy, 0), cur.bottom - minSpan)
                        if let ratio = aspectRatio {
                            let newW = cur.right - nl
                            let neededH = (newW * imgAspect) / ratio
                            nt = min(max(cur.bottom - neededH, 0), cur.bottom - minSpan)
                            let clampedW = ((cur.bottom - nt) * ratio) / imgAspect
                            nl = min(max(cur.right - clampedW, 0), cur.right - minSpan)
                        }
                        crop = NormalizedCropRect(left: nl, top: nt, right: cur.right, bottom: cur.bottom)

                    case .topRight:
                        var nr = min(max(cur.right + dx, cur.left + minSpan), 1)
                        var nt = min(max(cur.top + dy, 0), cur.bottom - minSpan)
                        if let ratio = aspectRatio {
                            let newW = nr - cur.left
                            let neededH = (newW * imgAspect) / ratio
                            nt = min(max(cur.bottom - neededH, 0), cur.bottom - minSpan)
                            let clampedW = ((cur.bottom - nt) * ratio) / imgAspect
                            nr = min(max(cur.left + clampedW, cur.left + minSpan), 1)
                        }
                        crop = NormalizedCropRect(left: cur.left, top: nt, right: nr, bottom: cur.bottom)

                    case .bottomLeft:
                        var nl = min(max(cur.left + dx, 0), cur.right - minSpan)
                        var nb = min(max(cur.bottom + dy, cur.top + minSpan), 1)
                        if let ratio = aspectRatio {
                            let newW = cur.right - nl
                            let neededH = (newW * imgAspect) / ratio
                            nb = min(max(cur.top + neededH, cur.top + minSpan), 1)
                            let clampedW = ((nb - cur.top) * ratio) / imgAspect
                            nl = min(max(cur.right - clampedW, 0), cur.right - minSpan)
                        }
                        crop = NormalizedCropRect(left: nl, top: cur.top, right: cur.right, bottom: nb)

                    case .bottomRight:
                        var nr = min(max(cur.right + dx, cur.left + minSpan), 1)
                        var nb = min(max(cur.bottom + dy, cur.top + minSpan), 1)
                        if let ratio = aspectRatio {
                            let newW = nr - cur.left
                            let neededH = (newW * imgAspect) / ratio
                            nb = min(max(cur.top + neededH, cur.top + minSpan), 1)
                            let clampedW = ((nb - cur.top) * ratio) / imgAspect
                            nr = min(max(cur.left + clampedW, cur.left + minSpan), 1)
                        }
                        crop = NormalizedCropRect(left: cur.left, top: cur.top, right: nr, bottom: nb)
                    }
                }
                .onEnded { _ in
                    activeHandle = nil
                }
        )
    }
}

private struct PhotoCropScrimCanvas: View {
    let imageBounds: CGRect
    let crop: NormalizedCropRect
    let drawGuides: Bool
    let accentColor: Color

    var body: some View {
        Canvas { ctx, size in
            let l = imageBounds.minX + CGFloat(crop.left) * imageBounds.width
            let t = imageBounds.minY + CGFloat(crop.top) * imageBounds.height
            let r = imageBounds.minX + CGFloat(crop.right) * imageBounds.width
            let b = imageBounds.minY + CGFloat(crop.bottom) * imageBounds.height
            let scrim = Color.black.opacity(0.56)

            // Exterior scrim bands
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: max(0, t))), with: .color(scrim))
            ctx.fill(Path(CGRect(x: 0, y: b, width: size.width, height: max(0, size.height - b))), with: .color(scrim))
            ctx.fill(Path(CGRect(x: 0, y: t, width: max(0, l), height: max(0, b - t))), with: .color(scrim))
            ctx.fill(Path(CGRect(x: r, y: t, width: max(0, size.width - r), height: max(0, b - t))), with: .color(scrim))

            guard drawGuides else { return }

            let w = max(1, r - l)
            let h = max(1, b - t)

            // Outer frame border
            ctx.stroke(
                Path(CGRect(x: l, y: t, width: w, height: h)),
                with: .color(.white.opacity(0.9)),
                style: StrokeStyle(lineWidth: 1.5)
            )

            // Rule-of-thirds interior lines
            var grid = Path()
            grid.move(to: CGPoint(x: l + w / 3, y: t)); grid.addLine(to: CGPoint(x: l + w / 3, y: b))
            grid.move(to: CGPoint(x: l + 2 * w / 3, y: t)); grid.addLine(to: CGPoint(x: l + 2 * w / 3, y: b))
            grid.move(to: CGPoint(x: l, y: t + h / 3)); grid.addLine(to: CGPoint(x: r, y: t + h / 3))
            grid.move(to: CGPoint(x: l, y: t + 2 * h / 3)); grid.addLine(to: CGPoint(x: r, y: t + 2 * h / 3))
            ctx.stroke(grid, with: .color(.white.opacity(0.32)), style: StrokeStyle(lineWidth: 0.8))

            // Accent L-bracket corners
            let arm = min(20, min(w, h) * 0.35)
            var brackets = Path()
            // Top-left
            brackets.move(to: CGPoint(x: l, y: t)); brackets.addLine(to: CGPoint(x: l + arm, y: t))
            brackets.move(to: CGPoint(x: l, y: t)); brackets.addLine(to: CGPoint(x: l, y: t + arm))
            // Top-right
            brackets.move(to: CGPoint(x: r - arm, y: t)); brackets.addLine(to: CGPoint(x: r, y: t))
            brackets.move(to: CGPoint(x: r, y: t)); brackets.addLine(to: CGPoint(x: r, y: t + arm))
            // Bottom-left
            brackets.move(to: CGPoint(x: l, y: b)); brackets.addLine(to: CGPoint(x: l + arm, y: b))
            brackets.move(to: CGPoint(x: l, y: b - arm)); brackets.addLine(to: CGPoint(x: l, y: b))
            // Bottom-right
            brackets.move(to: CGPoint(x: r - arm, y: b)); brackets.addLine(to: CGPoint(x: r, y: b))
            brackets.move(to: CGPoint(x: r, y: b - arm)); brackets.addLine(to: CGPoint(x: r, y: b))
            ctx.stroke(brackets, with: .color(accentColor), style: StrokeStyle(lineWidth: 3.5, lineCap: .square))
        }
    }
}
