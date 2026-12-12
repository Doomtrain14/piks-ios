import SwiftUI
import PiksCore

/// In-app non-destructive Photo Editor matching Android's PhotoEditorScreen 1:1:
/// Crop + aspect presets, rotate L/R, flip horizontal, brightness/contrast/saturation/warmth,
/// and Save Copy to Piks / Save to Photos / Share.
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
    @State private var activeTab: EditorTab = .adjust
    @State private var exporting = false
    @State private var previewRenderTask: Task<Void, Never>? = nil

    private enum EditorTab: String, CaseIterable {
        case adjust = "Adjust"
        case crop = "Crop & Transform"
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Preview canvas
                ZStack {
                    Color.black
                    if let img = previewImage ?? previewBaseImage ?? sourceImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
                    } else if loadFailed {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(c.warning)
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
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Controls deck
                VStack(spacing: 12) {
                    Picker("Mode", selection: $activeTab) {
                        ForEach(EditorTab.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: activeTab) { _, _ in
                        PiksHaptics.tick()
                    }

                    if activeTab == .adjust {
                        VStack(spacing: 8) {
                            sliderRow("Brightness", value: $params.brightness, range: -50...50)
                            sliderRow("Contrast", value: $params.contrast, range: 0.5...1.5)
                            sliderRow("Saturation", value: $params.saturation, range: 0...2)
                            sliderRow("Warmth", value: $params.warmth, range: -50...50)
                        }
                    } else {
                        VStack(spacing: 12) {
                            HStack(spacing: 10) {
                                PiksSecondaryButton(title: "Rotate L", icon: "rotate.left") {
                                    PiksHaptics.tap()
                                    params = params.rotatedLeft()
                                }
                                PiksSecondaryButton(title: "Rotate R", icon: "rotate.right") {
                                    PiksHaptics.tap()
                                    params = params.rotatedRight()
                                }
                                PiksSecondaryButton(title: "Flip", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                                    PiksHaptics.tap()
                                    params = params.toggledFlip()
                                }
                            }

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
                                                .font(.piks(12.5, weight: .semibold))
                                                .foregroundStyle(active ? .white : c.ink)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(active ? c.accent : c.surfaceSubtle)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    // Export action row
                    HStack(spacing: 8) {
                        PiksSecondaryButton(title: "Save Device", icon: "square.and.arrow.down") {
                            PiksHaptics.tap()
                            Task { await exportToDevice() }
                        }
                        .disabled(exporting || sourceImage == nil)
                        PiksSecondaryButton(title: "Share", icon: "square.and.arrow.up") {
                            PiksHaptics.tap()
                            Task { await exportAndShare() }
                        }
                        .disabled(exporting || sourceImage == nil)
                        PiksPrimaryButton(title: "Save to Piks", icon: "icloud.and.arrow.up", loading: exporting, disabled: sourceImage == nil) {
                            PiksHaptics.tap()
                            Task { await exportCopyToPiks() }
                        }
                    }
                }
                .padding(14)
                .background(c.surface)
            }
            .navigationTitle("Edit Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { vm.editingMedia = nil }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if params.hasChanges {
                        Button("Reset") {
                            PiksHaptics.tap()
                            params = PhotoEditParams()
                            selectedAspect = .free
                        }
                    }
                }
            }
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
    }

    private func sliderRow(_ label: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.piks(12.5, weight: .medium))
                .foregroundStyle(c.muted)
                .frame(width: 74, alignment: .leading)
            Slider(value: value, in: range)
                .tint(c.accent)
        }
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
