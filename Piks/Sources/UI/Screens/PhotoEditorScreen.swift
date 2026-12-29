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
    @State private var filterThumbnails: [PhotoFilterPreset: UIImage] = [:]
    @State private var loadingImage = true
    @State private var loadFailed = false
    @State private var params = PhotoEditParams()
    @State private var undoStack: [PhotoEditParams] = []
    @State private var redoStack: [PhotoEditParams] = []
    @State private var dragStartParams: PhotoEditParams? = nil
    @State private var comparingOriginal = false
    @State private var straighteningActive = false
    @State private var selectedAspect: CropAspectPreset = .free
    @State private var activeTab: EditorTab = .crop
    @State private var activeAdjust: AdjustChannel = .exposure
    @State private var exporting = false
    @State private var showDiscardConfirm = false
    @State private var previewRenderTask: Task<Void, Never>? = nil
    @State private var needsAnotherPreviewRender = false
    /// Continuous cumulative 90° angle so 270° -> 0° rotates smoothly +90° forward instead of whipping -270°.
    @State private var cumulativeRot90: Double = 0
    @Namespace private var tabNamespace

    private enum EditorTab {
        case crop
        case filters
        case adjust
    }

    private enum AdjustChannel: String, CaseIterable {
        case exposure = "Exposure"
        case brightness = "Brightness"
        case contrast = "Contrast"
        case saturation = "Saturation"
        case warmth = "Warmth"
        case tint = "Tint"
        case fade = "Fade"
        case vignette = "Vignette"
        case sharpen = "Sharpen"
    }

    private static let studioBg = Color(hex: 0x0A0A0D)
    private static let deckBg = Color(hex: 0x141418)

    private func requestClose() {
        guard !exporting else { return }
        if params.hasChanges {
            showDiscardConfirm = true
        } else {
            vm.editingMedia = nil
        }
    }

    private func syncCumulativeRotation(_ targetDegrees: Int) {
        let currentMod = ((Int(cumulativeRot90.rounded()) % 360) + 360) % 360
        let targetMod = ((targetDegrees % 360) + 360) % 360
        var delta = targetMod - currentMod
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            cumulativeRot90 += Double(delta)
        }
    }

    private func commitEdit(_ next: PhotoEditParams, rotationStepDelta: Double? = nil) {
        guard next != params else { return }
        undoStack = Array((undoStack + [params]).suffix(30))
        redoStack = []
        if let step = rotationStepDelta {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                cumulativeRot90 += step
                params = next
            }
        } else {
            syncCumulativeRotation(next.rotationDegrees)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                params = next
            }
        }
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        PiksHaptics.tick()
        redoStack = Array((redoStack + [params]).suffix(30))
        syncCumulativeRotation(prev.rotationDegrees)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            params = prev
        }
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        PiksHaptics.tick()
        undoStack = Array((undoStack + [params]).suffix(30))
        syncCumulativeRotation(next.rotationDegrees)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            params = next
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top dark studio toolbar (Close | Undo / Redo / Compare / Reset / Save)
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Button {
                        requestClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.piks(16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(exporting)

                    Text("Edit")
                        .font(.piks(16, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                Button { undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.piks(15, weight: .semibold))
                        .foregroundStyle(undoStack.isEmpty ? .white.opacity(0.28) : .white)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(undoStack.isEmpty || exporting)
                .accessibilityLabel("Undo")

                Button { redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.piks(15, weight: .semibold))
                        .foregroundStyle(redoStack.isEmpty ? .white.opacity(0.28) : .white)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(redoStack.isEmpty || exporting)
                .accessibilityLabel("Redo")

                if params.hasChanges {
                    // Press & hold to compare with original unedited photo
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.piks(15, weight: .semibold))
                        .foregroundStyle(comparingOriginal ? c.accent : .white.opacity(0.88))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(comparingOriginal ? c.accent.opacity(0.32) : .clear))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !comparingOriginal {
                                        PiksHaptics.tick()
                                        withAnimation(.easeInOut(duration: 0.14)) { comparingOriginal = true }
                                    }
                                }
                                .onEnded { _ in
                                    withAnimation(.easeInOut(duration: 0.14)) { comparingOriginal = false }
                                }
                        )
                        .accessibilityLabel("Hold to compare original")

                    Button {
                        PiksHaptics.tap()
                        commitEdit(PhotoEditParams())
                        selectedAspect = .free
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.piks(15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 34, height: 34)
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
                                .font(.piks(13, weight: .semibold))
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
                .padding(.leading, 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(Self.studioBg)

            // Main live preview stage — all geometry transforms (rotate, flip, straighten) run purely on GPU at 120fps
            GeometryReader { geo in
                ZStack {
                    Self.studioBg
                    let displayedImg = comparingOriginal
                        ? (previewBaseImage ?? sourceImage)
                        : (previewImage ?? previewBaseImage ?? sourceImage)
                    if let img = displayedImg {
                        let stageSize = CGSize(
                            width: max(1, geo.size.width - 32),
                            height: max(1, geo.size.height - 16)
                        )
                        let isQuarterTurn = !comparingOriginal && (((params.rotationDegrees % 180) + 180) % 180 != 0)
                        let rotSize = isQuarterTurn
                            ? CGSize(width: img.size.height, height: img.size.width)
                            : img.size
                        let baseFitted = fittedImageRect(stageSize: stageSize, imageSize: img.size)
                        let fitted = fittedImageRect(stageSize: stageSize, imageSize: rotSize)
                        let fitRatio: CGFloat = (isQuarterTurn && baseFitted.height > 0.5)
                            ? (fitted.width / baseFitted.height)
                            : 1.0
                        let straightenDeg: Double = comparingOriginal ? 0 : Double(params.straightenDegrees)
                        let straightenZoom: CGFloat = comparingOriginal ? 1.0 : CGFloat(
                            PhotoEditParams.straightenAutoScale(
                                angleDegrees: params.straightenDegrees,
                                width: Float(rotSize.width),
                                height: Float(rotSize.height)
                            )
                        )
                        let vigAlpha: Double = comparingOriginal ? 0 : Double(min(100, max(0, params.vignette)) / 100.0)

                        ZStack {
                            // Clipped photo frame matches exact rotated photo bounds so straightening
                            // rotates cleanly inside the frame with zero corner bleed
                            ZStack {
                                Image(uiImage: img)
                                    .resizable()
                                    .frame(width: max(1, baseFitted.width), height: max(1, baseFitted.height))
                                    // Inner GPU layer: continuous 90° rotation + fit scale
                                    .rotationEffect(.degrees(comparingOriginal ? 0 : cumulativeRot90))
                                    .scaleEffect(fitRatio)
                                    // Middle GPU layer: H/V flip in post-rotation screen axes
                                    .scaleEffect(
                                        x: (!comparingOriginal && params.flipHorizontal) ? -1 : 1,
                                        y: (!comparingOriginal && params.flipVertical) ? -1 : 1
                                    )
                                    // Outer GPU layer: direct 120fps straighten + auto-zoom
                                    .rotationEffect(.degrees(straightenDeg))
                                    .scaleEffect(straightenZoom)

                                // Live 120fps GPU radial vignette overlay
                                if vigAlpha > 0.01 {
                                    RadialGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.40),
                                            .init(color: .black.opacity(vigAlpha * 0.28), location: 0.78),
                                            .init(color: .black.opacity(vigAlpha * 0.84), location: 1.0),
                                        ],
                                        center: .center,
                                        startRadius: 0,
                                        endRadius: max(fitted.width, fitted.height) * 0.68
                                    )
                                    .allowsHitTesting(false)
                                }
                            }
                            .frame(width: max(1, fitted.width), height: max(1, fitted.height))
                            .clipped()

                            // Live alignment grid while dragging the Straighten slider
                            if straighteningActive && !comparingOriginal && fitted.width > 1 && fitted.height > 1 {
                                Canvas { ctx, _ in
                                    let gridColor = Color.white.opacity(0.42)
                                    let steps = 6
                                    for i in 1..<steps {
                                        let frac = CGFloat(i) / CGFloat(steps)
                                        let x = fitted.minX + fitted.width * frac
                                        let y = fitted.minY + fitted.height * frac
                                        var vPath = Path()
                                        vPath.move(to: CGPoint(x: x, y: fitted.minY))
                                        vPath.addLine(to: CGPoint(x: x, y: fitted.maxY))
                                        ctx.stroke(vPath, with: .color(gridColor), lineWidth: i == steps / 2 ? 1.4 : 0.8)
                                        var hPath = Path()
                                        hPath.move(to: CGPoint(x: fitted.minX, y: y))
                                        hPath.addLine(to: CGPoint(x: fitted.maxX, y: y))
                                        ctx.stroke(hPath, with: .color(gridColor), lineWidth: i == steps / 2 ? 1.4 : 0.8)
                                    }
                                }
                                .frame(width: stageSize.width, height: stageSize.height)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                            }

                            if !comparingOriginal && activeTab == .crop && fitted.width > 1 && fitted.height > 1 {
                                PhotoCropOverlay(
                                    imageBounds: fitted,
                                    crop: $params.crop,
                                    aspectRatio: selectedAspect.ratio,
                                    accentColor: c.accent
                                )
                                .frame(width: stageSize.width, height: stageSize.height)
                            } else if !comparingOriginal && !params.crop.isFullFrame && fitted.width > 1 && fitted.height > 1 {
                                PhotoCropScrimCanvas(
                                    imageBounds: fitted,
                                    crop: params.crop,
                                    drawGuides: false,
                                    accentColor: c.accent
                                )
                                .frame(width: stageSize.width, height: stageSize.height)
                                .allowsHitTesting(false)
                            }

                            if comparingOriginal {
                                VStack {
                                    Text("ORIGINAL")
                                        .font(.piks(11.5, weight: .bold))
                                        .tracking(1.0)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.black.opacity(0.76)))
                                        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                                        .padding(.top, 8)
                                    Spacer()
                                }
                                .transition(.opacity)
                            }
                        }
                        .frame(width: stageSize.width, height: stageSize.height)
                        .clipped()
                    } else if loadFailed {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.piks(30))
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
                Group {
                    switch activeTab {
                    case .crop:
                        cropControlPanel
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    case .filters:
                        filtersControlPanel
                            .transition(.opacity)
                    case .adjust:
                        adjustControlPanel
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: activeTab)

                // Bottom mode pill switcher (Crop | Filters | Adjust) with sliding indicator
                HStack(spacing: 4) {
                    editorModePill(icon: "crop", label: "Crop", active: activeTab == .crop) {
                        if activeTab != .crop { PiksHaptics.tick() }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { activeTab = .crop }
                    }
                    editorModePill(icon: "sparkles", label: "Filters", active: activeTab == .filters) {
                        if activeTab != .filters { PiksHaptics.tick() }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { activeTab = .filters }
                    }
                    editorModePill(icon: "slider.horizontal.3", label: "Adjust", active: activeTab == .adjust) {
                        if activeTab != .adjust { PiksHaptics.tick() }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { activeTab = .adjust }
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
        .alert("Discard edits?", isPresented: $showDiscardConfirm) {
            Button("Keep editing", role: .cancel) {}
            Button("Discard", role: .destructive) {
                vm.editingMedia = nil
            }
        } message: {
            Text("You have unsaved changes to this photo. Discard them and exit?")
        }
    }

    // MARK: - Studio Tab Panels

    private var cropControlPanel: some View {
        VStack(spacing: 10) {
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
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .background(active ? c.accent : Color.white.opacity(0.08))
                                .clipShape(Capsule())
                                .animation(.easeInOut(duration: 0.15), value: active)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Fine Straighten slider (-45° .. +45°)
            VStack(spacing: 2) {
                HStack {
                    Text("Straighten")
                        .font(.piks(12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Spacer()
                    let deg = params.straightenDegrees
                    let degLabel = abs(deg) < 0.1 ? "0°" : String(format: "%@%.1f°", deg > 0 ? "+" : "", deg)
                    Button {
                        guard abs(deg) >= 0.1 else { return }
                        PiksHaptics.tick()
                        commitEdit({ var p = params; p.straightenDegrees = 0; return p }())
                    } label: {
                        Text(degLabel)
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(abs(deg) >= 0.1 ? c.accent : .white)
                            .monospacedDigit()
                    }
                    .buttonStyle(.plain)
                }
                Slider(
                    value: Binding(
                        get: { params.straightenDegrees },
                        set: { v in
                            if dragStartParams == nil { dragStartParams = params }
                            let snapped = abs(v) < 0.35 ? 0 : v
                            if snapped == 0 && params.straightenDegrees != 0 {
                                PiksHaptics.tick()
                            }
                            params.straightenDegrees = snapped
                        }
                    ),
                    in: -45...45,
                    onEditingChanged: { editing in
                        withAnimation(.easeInOut(duration: 0.15)) { straighteningActive = editing }
                        if !editing {
                            if let start = dragStartParams, start != params {
                                undoStack = Array((undoStack + [start]).suffix(30))
                                redoStack = []
                            }
                            dragStartParams = nil
                        }
                    }
                )
                .tint(c.accent)
            }

            // Rotate L / Rotate R / Flip H / Flip V quick actions
            HStack(spacing: 0) {
                editorQuickAction(icon: "rotate.left", label: "Rotate L") {
                    PiksHaptics.tap()
                    selectedAspect = .free
                    commitEdit(params.rotatedLeft(), rotationStepDelta: -90)
                }
                editorQuickAction(icon: "rotate.right", label: "Rotate R") {
                    PiksHaptics.tap()
                    selectedAspect = .free
                    commitEdit(params.rotatedRight(), rotationStepDelta: 90)
                }
                editorQuickAction(
                    icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                    label: "Flip H",
                    active: params.flipHorizontal
                ) {
                    PiksHaptics.tap()
                    commitEdit(params.toggledFlip())
                }
                editorQuickAction(
                    icon: "arrow.up.and.down.righttriangle.up.righttriangle.down",
                    label: "Flip V",
                    active: params.flipVertical
                ) {
                    PiksHaptics.tap()
                    commitEdit(params.toggledFlipVertical())
                }
            }
        }
    }

    private var filtersControlPanel: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(PhotoFilterPreset.allCases) { preset in
                        let selected = params.filter == preset
                        Button {
                            PiksHaptics.tick()
                            var next = params
                            next.filter = preset
                            if preset == .original {
                                next.filterIntensity = 1
                            } else if next.filterIntensity < 0.2 {
                                next.filterIntensity = 1
                            }
                            commitEdit(next)
                        } label: {
                            VStack(spacing: 5) {
                                Group {
                                    if let thumb = filterThumbnails[preset] ?? previewBaseImage ?? sourceImage {
                                        Image(uiImage: thumb)
                                            .resizable()
                                            .scaledToFill()
                                    } else {
                                        Color(hex: 0x23262E)
                                    }
                                }
                                .frame(width: 62, height: 62)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(selected ? c.accent : Color.white.opacity(0.14), lineWidth: selected ? 2 : 1)
                                )

                                Text(preset.label)
                                    .font(.piks(11.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? c.accent : .white.opacity(0.78))
                            }
                            .scaleEffect(selected ? 1.06 : 1.0)
                            .animation(.spring(response: 0.28, dampingFraction: 0.68), value: selected)
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }

            if params.filter != .original {
                VStack(spacing: 2) {
                    HStack {
                        Text("Strength")
                            .font(.piks(12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                        Spacer()
                        Text("\(Int((params.filterIntensity * 100).rounded()))%")
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { params.filterIntensity },
                            set: { v in
                                if dragStartParams == nil { dragStartParams = params }
                                params.filterIntensity = v
                            }
                        ),
                        in: 0...1,
                        onEditingChanged: { editing in
                            if !editing {
                                if let start = dragStartParams, start != params {
                                    undoStack = Array((undoStack + [start]).suffix(30))
                                    redoStack = []
                                }
                                dragStartParams = nil
                            }
                        }
                    )
                    .tint(c.accent)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: params.filter == .original)
    }

    private var adjustControlPanel: some View {
        VStack(spacing: 10) {
            // Auto Enhance button + 9 adjustment channel chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        PiksHaptics.tap()
                        commitEdit(params.autoEnhanced())
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.accent)
                            Text("Auto")
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(c.accent.opacity(0.22))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(c.accent.opacity(0.55), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    ForEach(AdjustChannel.allCases, id: \.self) { channel in
                        let selected = activeAdjust == channel
                        let modified = isChannelModified(channel)
                        Button {
                            PiksHaptics.tick()
                            activeAdjust = channel
                        } label: {
                            HStack(spacing: 5) {
                                if modified && !selected {
                                    Circle()
                                        .fill(c.accent)
                                        .frame(width: 5, height: 5)
                                }
                                Text(channel.rawValue)
                                    .font(.piks(12.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                selected
                                    ? c.accent
                                    : (modified ? c.accent.opacity(0.26) : Color.white.opacity(0.08))
                            )
                            .clipShape(Capsule())
                            .animation(.easeInOut(duration: 0.15), value: selected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Single active adjustment slider with 1-tap value reset
            VStack(spacing: 4) {
                HStack {
                    Text(activeAdjust.rawValue)
                        .font(.piks(12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Spacer()
                    Button {
                        PiksHaptics.tick()
                        resetActiveChannel()
                    } label: {
                        Text(activeChannelDisplayText)
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                    }
                    .buttonStyle(.plain)
                }
                Slider(
                    value: activeChannelBinding,
                    in: activeChannelRange,
                    onEditingChanged: { editing in
                        if !editing {
                            if let start = dragStartParams, start != params {
                                undoStack = Array((undoStack + [start]).suffix(30))
                                redoStack = []
                            }
                            dragStartParams = nil
                        }
                    }
                )
                .tint(c.accent)
            }
        }
    }

    /// Only color/filter/sharpen require CoreImage preview re-rendering; geometry (rotate, flip, straighten)
    /// and vignette run directly on GPU at 120fps.
    private var previewRenderSignature: String {
        "\(params.exposure)_\(params.brightness)_\(params.contrast)_\(params.saturation)_\(params.warmth)_\(params.tint)_\(params.fade)_\(params.sharpen)_\(params.filter.rawValue)_\(params.filterIntensity)"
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
        case .exposure: return params.exposure != 0
        case .brightness: return params.brightness != 0
        case .contrast: return params.contrast != 1
        case .saturation: return params.saturation != 1
        case .warmth: return params.warmth != 0
        case .tint: return params.tint != 0
        case .fade: return params.fade != 0
        case .vignette: return params.vignette != 0
        case .sharpen: return params.sharpen != 0
        }
    }

    private func resetActiveChannel() {
        var next = params
        switch activeAdjust {
        case .exposure: next.exposure = 0
        case .brightness: next.brightness = 0
        case .contrast: next.contrast = 1
        case .saturation: next.saturation = 1
        case .warmth: next.warmth = 0
        case .tint: next.tint = 0
        case .fade: next.fade = 0
        case .vignette: next.vignette = 0
        case .sharpen: next.sharpen = 0
        }
        commitEdit(next)
    }

    private var activeChannelBinding: Binding<Float> {
        Binding(
            get: {
                switch activeAdjust {
                case .exposure: return params.exposure
                case .brightness: return params.brightness
                case .contrast: return params.contrast
                case .saturation: return params.saturation
                case .warmth: return params.warmth
                case .tint: return params.tint
                case .fade: return params.fade
                case .vignette: return params.vignette
                case .sharpen: return params.sharpen
                }
            },
            set: { v in
                if dragStartParams == nil { dragStartParams = params }
                switch activeAdjust {
                case .exposure: params.exposure = v
                case .brightness: params.brightness = v
                case .contrast: params.contrast = v
                case .saturation: params.saturation = v
                case .warmth: params.warmth = v
                case .tint: params.tint = v
                case .fade: params.fade = v
                case .vignette: params.vignette = v
                case .sharpen: params.sharpen = v
                }
            }
        )
    }

    private var activeChannelRange: ClosedRange<Float> {
        switch activeAdjust {
        case .exposure: return -100...100
        case .brightness: return -50...50
        case .contrast: return 0.5...1.5
        case .saturation: return 0...2
        case .warmth: return -50...50
        case .tint: return -50...50
        case .fade: return 0...100
        case .vignette: return 0...100
        case .sharpen: return 0...100
        }
    }

    private var activeChannelDisplayText: String {
        switch activeAdjust {
        case .exposure:
            let ev = params.exposure / 100.0
            return String(format: "%@%.2f EV", ev > 0 ? "+" : "", ev)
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
        case .tint:
            let v = Int(params.tint.rounded())
            return v > 0 ? "+\(v)" : "\(v)"
        case .fade:
            return "\(Int(params.fade.rounded()))%"
        case .vignette:
            return "\(Int(params.vignette.rounded()))%"
        case .sharpen:
            return "\(Int(params.sharpen.rounded()))%"
        }
    }

    private func editorQuickAction(icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.piks(18, weight: .medium))
                    .foregroundStyle(active ? c.accent : .white)
                Text(label)
                    .font(.piks(11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 12)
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
                    .font(.piks(13.5, weight: .semibold))
                Text(label)
                    .font(.piks(12.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(c.accent)
                        .matchedGeometryEffect(id: "editorTab", in: tabNamespace)
                }
            }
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
        // Generate live filter preview thumbnails asynchronously off the main thread
        let tiny = await Task.detached(priority: .utility) {
            PhotoEditEngine.downsampleForPreview(downsampled, maxDimension: 140)
        }.value
        let renderedThumbs: [PhotoFilterPreset: UIImage] = await Task.detached(priority: .utility) {
            var map: [PhotoFilterPreset: UIImage] = [.original: tiny]
            for preset in PhotoFilterPreset.allCases where preset != .original {
                let p = PhotoEditParams(filter: preset, filterIntensity: 1.0)
                if let img = PhotoEditEngine.render(image: tiny, params: p, applyCrop: false) {
                    map[preset] = img
                }
            }
            return map
        }.value
        filterThumbnails = renderedThumbs
    }

    private func applyAspect(_ preset: CropAspectPreset) {
        guard let img = previewBaseImage ?? sourceImage else { return }
        let rotated = (params.rotationDegrees % 180) != 0
        let w = rotated ? img.size.height : img.size.width
        let h = rotated ? img.size.width : img.size.height
        let imgAspect = Float(w / max(1, h))
        var next = params
        next.crop = NormalizedCropRect.forAspectRatio(imageAspect: imgAspect, targetAspect: preset.ratio)
        commitEdit(next)
    }

    private func schedulePreviewRender() {
        // Latest-wins coalescing loop: never cancels an in-flight GPU render mid-slide (zero starvation/stutter)
        if previewRenderTask != nil {
            needsAnotherPreviewRender = true
            return
        }
        previewRenderTask = Task {
            repeat {
                needsAnotherPreviewRender = false
                guard let base = previewBaseImage ?? sourceImage else { break }
                var colorOnly = params
                colorOnly.rotationDegrees = 0
                colorOnly.straightenDegrees = 0
                colorOnly.flipHorizontal = false
                colorOnly.flipVertical = false
                colorOnly.vignette = 0
                if !colorOnly.hasColorChanges && colorOnly.sharpen <= 0.05 {
                    previewImage = base
                } else {
                    let snapshot = colorOnly
                    let rendered = await Task.detached(priority: .userInitiated) {
                        PhotoEditEngine.render(image: base, params: snapshot, applyCrop: false)
                    }.value
                    guard !Task.isCancelled else { break }
                    if let rendered { previewImage = rendered }
                }
            } while needsAnotherPreviewRender && !Task.isCancelled
            previewRenderTask = nil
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
        vm.editingMedia = nil
        vm.container.appLockManager.suppressNextLockOnce()
        try? await Task.sleep(nanoseconds: 350_000_000)
        PiksSharePresenter.present(items: [fileURL])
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
