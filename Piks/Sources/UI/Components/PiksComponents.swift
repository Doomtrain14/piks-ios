import SwiftUI
import UIKit
import PiksCore

// MARK: - 4-Blade Geometric Piks Shutter Logo (Static & Animated)

public struct PiksShutterLogo: View {
    public var size: CGFloat = 28
    public var animating: Bool = false

    @State private var pulsePhase: Bool = false

    public init(size: CGFloat = 28, animating: Bool = false) {
        self.size = size
        self.animating = animating
    }

    public var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 512.0
            let ox = (canvasSize.width - 512.0 * s) / 2.0
            let oy = (canvasSize.height - 512.0 * s) / 2.0

            func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
                CGRect(x: ox + x0 * s, y: oy + y0 * s, width: (x1 - x0) * s, height: (y1 - y0) * s)
            }

            let r = 24.0 * s
            // Top: Coral Red
            ctx.fill(Path(roundedRect: rect(40, 40, 316, 176), cornerRadius: r), with: .color(Color(hex: 0xEA4335)))
            // Right: Amber
            ctx.fill(Path(roundedRect: rect(336, 40, 472, 316), cornerRadius: r), with: .color(Color(hex: 0xFBBC04)))
            // Bottom: Emerald Green
            ctx.fill(Path(roundedRect: rect(196, 336, 472, 472), cornerRadius: r), with: .color(Color(hex: 0x34A853)))
            // Left: Signature Piks Blue
            ctx.fill(Path(roundedRect: rect(40, 196, 176, 472), cornerRadius: r), with: .color(Color(hex: 0x448AFF)))
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(animating && pulsePhase ? 360 : 0))
        .scaleEffect(animating && pulsePhase ? 1.07 : 1.0)
        .animation(
            animating
                ? .linear(duration: 2.2).repeatForever(autoreverses: false)
                : .easeOut(duration: 0.25),
            value: pulsePhase
        )
        .onAppear {
            if animating { pulsePhase = true }
        }
        .onChange(of: animating) { _, newVal in
            pulsePhase = newVal
        }
    }
}

// MARK: - Uniform Compact 42pt Inputs & Big-Dot Password Field

public struct PiksTextField: View {
    @Environment(\.piksColors) private var c
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var autocapitalization: TextInputAutocapitalization = .never
    var leadingIcon: String? = nil

    public init(
        _ placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default,
        autocapitalization: TextInputAutocapitalization = .never,
        leadingIcon: String? = nil
    ) {
        self.placeholder = placeholder
        self._text = text
        self.keyboard = keyboard
        self.autocapitalization = autocapitalization
        self.leadingIcon = leadingIcon
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let icon = leadingIcon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(c.muted)
            }
            TextField(placeholder, text: $text)
                .font(.piks(14))
                .foregroundStyle(c.ink)
                .keyboardType(keyboard)
                .textInputAutocapitalization(autocapitalization)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(c.borderStrong, lineWidth: 1)
        )
    }
}

public struct PiksPasswordField: View {
    @Environment(\.piksColors) private var c
    let placeholder: String
    @Binding var text: String
    var onSubmitAction: (() -> Void)? = nil
    @State private var revealed = false

    public init(_ placeholder: String, text: Binding<String>, onSubmit: (() -> Void)? = nil) {
        self.placeholder = placeholder
        self._text = text
        self.onSubmitAction = onSubmit
    }

    public var body: some View {
        HStack(spacing: 8) {
            if revealed {
                TextField(placeholder, text: $text)
                    .font(.piks(14))
                    .foregroundStyle(c.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            } else {
                SecureField(placeholder, text: $text)
                    .font(.piks(16, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { onSubmitAction?() }
            }
            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.system(size: 14))
                    .foregroundStyle(c.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(c.borderStrong, lineWidth: 1)
        )
    }
}

// MARK: - Buttons & Cards

public struct PiksPrimaryButton: View {
    @Environment(\.piksColors) private var c
    let title: String
    var icon: String? = nil
    var loading: Bool = false
    var danger: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if loading {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.8)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(title)
                    .font(.piks(14, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background((danger ? c.danger : c.accent).opacity(disabled || loading ? 0.5 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .disabled(disabled || loading)
        .buttonStyle(.plain)
    }
}

public struct PiksSecondaryButton: View {
    @Environment(\.piksColors) private var c
    let title: String
    var icon: String? = nil
    var danger: Bool = false
    let action: () -> Void

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.piks(13.5, weight: .semibold))
            }
            .foregroundStyle(danger ? c.danger : c.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background(danger ? c.dangerSoft : c.surfaceSubtle)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(danger ? c.danger.opacity(0.35) : c.borderStrong, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

public struct PiksCard<Content: View>: View {
    @Environment(\.piksColors) private var c
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(c.border, lineWidth: 1)
        )
    }
}

// MARK: - Media Thumbnail & Avatar Views

public struct PiksAvatarView: View {
    @Environment(\.piksColors) private var c
    let userId: String
    let displayName: String
    let hasAvatar: Bool
    let avatarVersion: String?
    let prefetcher: MediaPrefetcher
    var size: CGFloat = 36

    @State private var image: UIImage?

    public var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    c.accentSoft
                    Text(FormatUtils.initials(displayName))
                        .font(.piks(size * 0.38, weight: .bold))
                        .foregroundStyle(c.accentInk)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
        .task(id: "\(userId)_\(avatarVersion ?? "")_\(hasAvatar)") {
            guard hasAvatar else { image = nil; return }
            image = await prefetcher.loadAvatar(userId: userId, version: avatarVersion)
        }
    }
}

public struct PiksMediaThumbView: View {
    @Environment(\.piksColors) private var c
    let item: MediaItem
    let prefetcher: MediaPrefetcher
    let vaultUnlocked: Bool
    var shareKeyVersion: Int64 = 0
    var maxPixelSize: Int = 360

    @State private var uiImage: UIImage?
    @State private var loaded = false

    public var body: some View {
        GeometryReader { geo in
            ZStack {
                c.surfaceSubtle
                if let uiImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else if item.isEncrypted && !vaultUnlocked {
                    VStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(c.muted)
                        Text("Locked")
                            .font(.piks(10, weight: .semibold))
                            .foregroundStyle(c.subtle)
                    }
                } else if !loaded {
                    ShimmerBlock()
                } else {
                    Image(systemName: item.isVideo ? "video.fill" : "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(c.subtle)
                }
            }
        }
        .task(id: "\(item.id)_\(vaultUnlocked)_\(shareKeyVersion)") {
            if let cached = prefetcher.cachedThumbnail(mediaId: item.id) {
                uiImage = cached
                loaded = true
                return
            }
            if item.isEncrypted && !vaultUnlocked {
                uiImage = nil
                loaded = true
                return
            }
            loaded = false
            uiImage = await prefetcher.loadThumbnail(for: item, maxPixelSize: maxPixelSize)
            loaded = true
        }
    }
}

public struct ShimmerBlock: View {
    @Environment(\.piksColors) private var c
    @State private var phase: CGFloat = -1

    public var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [c.surfaceSubtle, c.surfaceRaised.opacity(0.9), c.surfaceSubtle],
                    startPoint: UnitPoint(x: phase, y: 0),
                    endPoint: UnitPoint(x: phase + 1, y: 1)
                )
            )
            .onAppear {
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                    phase = 1.5
                }
            }
    }
}

// MARK: - Global 5-Second Undo Countdown Toast Banner

public struct ToastBannerState: Equatable, Identifiable {
    public let id: Int64
    public let message: String
    public let undoLabel: String?
    public let durationMs: Int64
    public let expiresAtMs: Int64
    public let onUndo: (() -> Void)?

    public static func == (lhs: ToastBannerState, rhs: ToastBannerState) -> Bool {
        lhs.id == rhs.id && lhs.message == rhs.message && lhs.expiresAtMs == rhs.expiresAtMs
    }
}

public struct PiksToastBanner: View {
    @Environment(\.piksColors) private var c
    let toast: ToastBannerState
    let onDismiss: () -> Void

    @State private var remainingSec: Int = 5
    @State private var progress: Double = 1.0

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(toast.message)
                    .font(.piks(13.5, weight: .medium))
                    .foregroundStyle(c.ink)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if let undoLabel = toast.undoLabel, let onUndo = toast.onUndo {
                    Button {
                        onUndo()
                        onDismiss()
                    } label: {
                        Text("\(undoLabel) (\(max(1, remainingSec))s)")
                            .font(.piks(12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(c.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if toast.undoLabel != nil {
                GeometryReader { geo in
                    Rectangle()
                        .fill(c.accent)
                        .frame(width: geo.size.width * max(0, min(1, progress)), height: 3)
                }
                .frame(height: 3)
            }
        }
        .background(c.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .padding(.horizontal, 14)
        .task(id: toast.id) {
            while !Task.isCancelled {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                let rem = max(0, toast.expiresAtMs - now)
                remainingSec = Int(ceil(Double(rem) / 1000.0))
                progress = Double(rem) / Double(max(1, toast.durationMs))
                if rem <= 0 {
                    onDismiss()
                    break
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
}

// MARK: - Tag Editor Sheet (Quick Tagging & Bulk Tagging)

public struct TagEditorSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss

    let title: String
    let initialTags: [String]
    let recentTags: [String]
    let suggestedTags: [String]
    let onSave: ([String]) -> Void

    @State private var tags: [String] = []
    @State private var inputText: String = ""

    public init(
        title: String,
        initialTags: [String],
        recentTags: [String],
        suggestedTags: [String],
        onSave: @escaping ([String]) -> Void
    ) {
        self.title = title
        self.initialTags = initialTags
        self.recentTags = recentTags
        self.suggestedTags = suggestedTags
        self.onSave = onSave
        self._tags = State(initialValue: initialTags)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        PiksTextField("Add a tag...", text: $inputText, leadingIcon: "tag")
                            .onSubmit { addTag(inputText) }
                        Button {
                            addTag(inputText)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .background(c.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }

                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Applied tags")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.muted)
                            FlowChipsView(items: tags) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                        .font(.piks(12.5, weight: .semibold))
                                    Button {
                                        tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(c.accentInk)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(c.accentSoft)
                                .clipShape(Capsule())
                            }
                        }
                    }

                    if !recentTags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Recently used")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.muted)
                            FlowChipsView(items: recentTags.filter { r in !tags.contains { $0.caseInsensitiveCompare(r) == .orderedSame } }) { tag in
                                Button {
                                    addTag(tag)
                                } label: {
                                    Text("+ \(tag)")
                                        .font(.piks(12, weight: .medium))
                                        .foregroundStyle(c.ink)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(c.surfaceSubtle)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !suggestedTags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Suggested")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.muted)
                            FlowChipsView(items: suggestedTags.filter { s in !tags.contains { $0.caseInsensitiveCompare(s) == .orderedSame } }) { tag in
                                Button {
                                    addTag(tag)
                                } label: {
                                    Text("+ \(tag)")
                                        .font(.piks(12, weight: .medium))
                                        .foregroundStyle(c.muted)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(c.surfaceSubtle)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(c.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            addTag(inputText)
                        }
                        onSave(tags)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func addTag(_ raw: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !clean.isEmpty else { return }
        if !tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            tags.append(clean)
        }
        inputText = ""
    }
}

public struct FlowChipsView<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    public init(items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    public var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                content(item)
            }
        }
    }
}

public struct FlowLayout: Layout {
    public var spacing: CGFloat = 8

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for sv in subviews {
            let sz = sv.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW.isFinite ? maxW : x, height: y + rowH)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sv in subviews {
            let sz = sv.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sv.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Native UIActivityViewController Share Sheet

public struct ShareActivitySheet: UIViewControllerRepresentable {
    public let items: [Any]
    public var onComplete: (() -> Void)? = nil

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in
            onComplete?()
        }
        return vc
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
