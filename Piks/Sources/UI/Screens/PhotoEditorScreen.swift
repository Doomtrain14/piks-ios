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
    @State private var previewImage: UIImage?
    @State private var params = PhotoEditParams()
    @State private var selectedAspect: CropAspectPreset = .free
    @State private var activeTab: EditorTab = .adjust
    @State private var exporting = false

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
                    if let img = previewImage ?? sourceImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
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
                                    params = params.rotatedLeft()
                                    refreshPreview()
                                }
                                PiksSecondaryButton(title: "Rotate R", icon: "rotate.right") {
                                    params = params.rotatedRight()
                                    refreshPreview()
                                }
                                PiksSecondaryButton(title: "Flip", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                                    params = params.toggledFlip()
                                    refreshPreview()
                                }
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(CropAspectPreset.allCases) { preset in
                                        let active = selectedAspect == preset
                                        Button {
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
                            Task { await exportToDevice() }
                        }
                        PiksSecondaryButton(title: "Share", icon: "square.and.arrow.up") {
                            Task { await exportAndShare() }
                        }
                        PiksPrimaryButton(title: "Save to Piks", icon: "icloud.and.arrow.up", loading: exporting) {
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
                            params = PhotoEditParams()
                            selectedAspect = .free
                            refreshPreview()
                        }
                    }
                }
            }
            .task {
                sourceImage = await vm.container.prefetcher.loadFullImage(for: item)
                refreshPreview()
            }
            .onChange(of: params) { _, _ in
                refreshPreview()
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

    private func applyAspect(_ preset: CropAspectPreset) {
        guard let img = sourceImage else { return }
        let rotated = (params.rotationDegrees % 180) != 0
        let w = rotated ? img.size.height : img.size.width
        let h = rotated ? img.size.width : img.size.height
        let imgAspect = Float(w / max(1, h))
        params.crop = NormalizedCropRect.forAspectRatio(imageAspect: imgAspect, targetAspect: preset.ratio)
        refreshPreview()
    }

    private func refreshPreview() {
        guard let sourceImage else { return }
        previewImage = PhotoEditEngine.render(image: sourceImage, params: params, applyCrop: true)
    }

    private func writeEditedTempFile() -> URL? {
        guard let sourceImage, let jpeg = PhotoEditEngine.exportJpeg(image: sourceImage, params: params) else {
            return nil
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_edited", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = ((item.filename ?? "photo") as NSString).deletingPathExtension
        let out = dir.appendingPathComponent("\(base)_edited_\(Int(Date().timeIntervalSince1970)).jpg")
        try? jpeg.write(to: out)
        return out
    }

    private func exportCopyToPiks() async {
        exporting = true
        defer { exporting = false }
        guard let fileURL = writeEditedTempFile() else {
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
        guard let fileURL = writeEditedTempFile() else { return }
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
        guard let fileURL = writeEditedTempFile() else { return }
        vm.editingMedia = nil
        vm.sharingActivityURLs = [fileURL]
    }
}
