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

            // Main live preview stage
            ZStack {
                Self.studioBg
                if let img = previewImage ?? previewBaseImage ?? sourceImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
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
        .onChange(of: params) { _, _ in
            schedulePreviewRender()
        }
        .onDisappear {
            previewRenderTask?.cancel()
        }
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
                PhotoEditEngine.render(image: base, params: currentParams, applyCrop: true)
            }.value
            guard !Task.isCancelled, let rendered else { return }
            previewImage = rendered
        }
    }

    private func writeEditedTempFile() async -> URL? {
        guard let img = sourceImage else { return nil }
        let currentParams = params
        let baseName = ((item.filename ?? "photo") as NSString).deletingPathExtension
        return await Task.detached(priority: .userInitiated) {
            guard let jpeg = PhotoEditEngine.exportJpeg(image: img, params: currentParams) else {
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
