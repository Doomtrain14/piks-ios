import SwiftUI
import PiksCore

/// Speech-bubble shape with a smooth curved tail on the bottom-right (`isMine`) or bottom-left (`!isMine`).
private struct ChatBubbleShape: Shape {
    let isMine: Bool
    let cornerRadius: CGFloat = 16
    let tailWidth: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, rect.height / 2, (rect.width - tailWidth) / 2)
        let tw = tailWidth
        var path = Path()

        if isMine {
            let right = rect.maxX - tw
            let bottom = rect.maxY
            path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            path.addLine(to: CGPoint(x: right - r, y: rect.minY))
            path.addArc(
                center: CGPoint(x: right - r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: right, y: bottom - 12))
            // Smooth bottom-right outgoing tail
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: bottom - 1),
                control: CGPoint(x: right, y: bottom - 3)
            )
            path.addQuadCurve(
                to: CGPoint(x: right - 9, y: bottom),
                control: CGPoint(x: right - 2, y: bottom + 1)
            )
            path.addLine(to: CGPoint(x: rect.minX + r, y: bottom))
            path.addArc(
                center: CGPoint(x: rect.minX + r, y: bottom - r),
                radius: r,
                startAngle: .degrees(90),
                endAngle: .degrees(180),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addArc(
                center: CGPoint(x: rect.minX + r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        } else {
            let left = rect.minX + tw
            let bottom = rect.maxY
            path.move(to: CGPoint(x: left + r, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addArc(
                center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(-90),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: bottom - r))
            path.addArc(
                center: CGPoint(x: rect.maxX - r, y: bottom - r),
                radius: r,
                startAngle: .degrees(0),
                endAngle: .degrees(90),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: left + 9, y: bottom))
            // Smooth bottom-left incoming tail
            path.addQuadCurve(
                to: CGPoint(x: rect.minX, y: bottom - 1),
                control: CGPoint(x: left + 2, y: bottom + 1)
            )
            path.addQuadCurve(
                to: CGPoint(x: left, y: bottom - 12),
                control: CGPoint(x: left, y: bottom - 3)
            )
            path.addLine(to: CGPoint(x: left, y: rect.minY + r))
            path.addArc(
                center: CGPoint(x: left + r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        }

        path.closeSubpath()
        return path
    }
}

/// Bounds of the pressed chat bubble, keyed by comment id, for positioning the actions overlay.
private struct ChatBubbleBoundsKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// Places the actions panel below the pressed bubble (or above it when there is no room),
/// aligned to the bubble's side and kept inside the screen.
private struct ChatActionPanelLayout: Layout {
    let anchor: CGRect
    let alignTrailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let size = panel.sizeThatFits(.unspecified)
        let margin: CGFloat = 12
        let gap: CGFloat = 12
        let below = anchor.maxY + gap
        let above = anchor.minY - gap - size.height
        let y: CGFloat
        if below + size.height <= bounds.height - margin {
            y = below
        } else if above >= margin {
            y = above
        } else {
            y = max(margin, bounds.height - margin - size.height)
        }
        let rawX = alignTrailing ? anchor.maxX - size.width : anchor.minX
        let x = min(max(margin, rawX), max(margin, bounds.width - margin - size.width))
        panel.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: .unspecified)
    }
}

/// Emoji that springs in shortly after the reaction bar appears (staggered by position).
private struct ReactionPopButton: View {
    @Environment(\.piksColors) private var c
    let emoji: String
    let index: Int
    let selected: Bool
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        Button(action: action) {
            Text(emoji)
                .font(.system(size: 26))
                .frame(width: 42, height: 42)
                .background(Circle().fill(selected ? c.accentSoft : Color.clear))
        }
        .buttonStyle(.plain)
        .scaleEffect(shown ? 1 : 0.2)
        .opacity(shown ? 1 : 0)
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55).delay(0.04 + Double(index) * 0.035)) {
                shown = true
            }
        }
    }
}

/// Reaction bar for the pressed bubble (the chat dims everything else) with a
/// Reply / Copy / Delete menu directly below it.
private struct ChatActionsOverlay: View {
    @Environment(\.piksColors) private var c
    let rect: CGRect
    let container: CGSize
    let isMine: Bool
    let emojis: [String]
    let myReactions: Set<String>
    let onReact: (String) -> Void
    let onReply: () -> Void
    let onCopy: (() -> Void)?
    let onDelete: (() -> Void)?
    let onDismiss: () -> Void
    @State private var shown = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The chat itself draws the dimming; this layer only catches taps outside the menu
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)

            ChatActionPanelLayout(anchor: rect, alignTrailing: isMine) {
                panel
                    .scaleEffect(shown ? 1 : 0.7, anchor: isMine ? .topTrailing : .topLeading)
                    .opacity(shown ? 1 : 0)
            }
            .frame(width: container.width, height: container.height)
        }
        .frame(width: container.width, height: container.height)
        .onAppear {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) { shown = true }
        }
    }

    private var panel: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Array(emojis.enumerated()), id: \.offset) { index, emoji in
                    ReactionPopButton(
                        emoji: emoji,
                        index: index,
                        selected: myReactions.contains(emoji),
                        action: { onReact(emoji) }
                    )
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Capsule().fill(c.surfaceRaised))
            .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)

            VStack(spacing: 0) {
                menuRow("Reply", systemImage: "arrowshape.turn.up.left", tint: c.ink, action: onReply)
                if let onCopy {
                    Divider()
                    menuRow("Copy", systemImage: "doc.on.doc", tint: c.ink, action: onCopy)
                }
                if let onDelete {
                    Divider()
                    menuRow("Delete", systemImage: "trash", tint: c.danger, action: onDelete)
                }
            }
            .frame(width: 230)
            .background(RoundedRectangle(cornerRadius: 14).fill(c.surfaceRaised))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: Color.black.opacity(0.2), radius: 14, y: 6)
        }
    }

    private func menuRow(_ title: String, systemImage: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 16))
                Spacer()
                Image(systemName: systemImage)
                    .font(.system(size: 16))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Caps the width offered to a chat bubble column without making it greedy, so short
/// messages still hug their text while long ones wrap at a readable width on iPad.
private struct ChatBubbleWidthCap: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        return child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private enum ChatEntrancePhase: Equatable {
    /// Page still sliding in or first load pending: rows stay hidden.
    case waiting
    /// Rows grow in, newest first.
    case revealing
    /// Rows created from now on (scrolling back, new messages) appear without the entrance.
    case settled
}

/// Chat page entrance matching the photo grid's bubble-grow (0.62 → 1 spring, short wave stagger).
/// Rows beyond the stagger window are off screen, so they simply appear.
private struct ChatEntranceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let phase: ChatEntrancePhase
    let order: Int
    let anchor: UnitPoint
    @State private var shown: Bool

    init(phase: ChatEntrancePhase, order: Int, anchor: UnitPoint) {
        self.phase = phase
        self.order = order
        self.anchor = anchor
        self._shown = State(initialValue: phase == .settled)
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.62, anchor: anchor)
            .opacity(shown ? 1 : 0)
            .task(id: phase) {
                guard phase != .waiting, !shown else { return }
                if reduceMotion || phase == .settled || order >= 14 {
                    shown = true
                    return
                }
                if order > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(order) * 30_000_000)
                }
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.64)) {
                    shown = true
                }
            }
    }
}

/// Animates newly sent or received chat bubbles in with a crisp directional spring pop.
private struct ChatBubblePopModifier: ViewModifier {
    let isMine: Bool
    let animate: Bool
    @State private var shown: Bool

    init(isMine: Bool, animate: Bool) {
        self.isMine = isMine
        self.animate = animate
        self._shown = State(initialValue: !animate)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.84, anchor: isMine ? .bottomTrailing : .bottomLeading)
            .offset(x: shown ? 0 : (isMine ? 28 : -28), y: shown ? 0 : 12)
            .onAppear {
                guard animate && !shown else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                    shown = true
                }
            }
    }
}

/// Full-screen Shared Album Conversation page supporting:
/// - Distinct outgoing (right, accent + right tail) & incoming (left, neutral + left tail) chat bubbles
/// - Spring pop + slide animations when sending and receiving messages
/// - Threaded replies to any comment or reply
/// - Press & hold any message for emoji reactions plus Reply / Copy / Delete
/// - Emoji reaction pills (tap to toggle)
/// - Photo-linked comments (pre-attached from Lightbox or tapped inline to jump to the photo)
/// - Live auto-refresh & automatic notification read marking
public struct AlbumChatSheet: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    let album: AlbumSummary
    @State private var attachedMedia: MediaItem?

    @State private var comments: [AlbumComment] = []
    @State private var initialLoadDone = false
    @State private var animatedCommentIds: Set<String> = []
    @State private var sendPulse = false
    @State private var loading = true
    @State private var sending = false
    @State private var serverUnsupported = false
    @State private var errorMessage: String? = nil

    @State private var draftText = ""
    @State private var replyingTo: AlbumComment? = nil
    @State private var actionTarget: AlbumComment? = nil
    @State private var edgeDragX: CGFloat = 0
    @State private var receipts: [String: AlbumChatReceipt] = [:]
    @State private var typingPeers: [String: TypingPeer] = [:]
    @State private var typingAnnounced = false
    @State private var lastTypingSentAt = Date.distantPast
    @State private var typingIdleTask: Task<Void, Never>? = nil
    @FocusState private var isComposerFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    private static let quickEmojis = ["❤️", "😂", "👍", "🔥", "😮", "🎉"]
    /// Darkness of everything except the pressed message while its menu is open.
    private static let dimAlpha: Double = 0.6
    private static let dimmedRowOpacity: Double = 0.22

    /// Page slide-in progress; the offset is applied at render time so every bubble moves with the page.
    @State private var presented = false
    private static let slideSpring = Animation.spring(response: 0.38, dampingFraction: 0.92)
    /// Bubbles stay hidden while the page slides in, then grow in newest-first like the photo grid.
    @State private var slideFinished = false
    @State private var entrancePhase: ChatEntrancePhase = .waiting

    public init(vm: PiksViewModel, album: AlbumSummary, initialMedia: MediaItem? = nil) {
        self.vm = vm
        self.album = album
        self._attachedMedia = State(initialValue: initialMedia)
        let cached = vm.chatCache[album.id]
        let myId = vm.user?.id
        self._comments = State(initialValue: cached?.comments ?? [])
        self._loading = State(initialValue: (cached?.comments ?? []).isEmpty)
        self._receipts = State(
            initialValue: Dictionary(
                (cached?.receipts ?? []).filter { $0.userId != myId }.map { ($0.userId, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
        )
    }

    private var commentsById: [String: AlbumComment] {
        Dictionary(comments.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    public var body: some View {
        let dimmed = actionTarget != nil
        VStack(spacing: 0) {
            chatHeader
                .overlay { Color.black.opacity(dimmed ? Self.dimAlpha : 0).allowsHitTesting(false) }

            if serverUnsupported {
                unsupportedBanner
            }

            if loading && comments.isEmpty {
                Spacer()
                ProgressView("Loading conversation…")
                    .tint(c.accent)
                Spacer()
            } else if comments.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 36))
                        .foregroundStyle(c.subtle)
                    Text("No messages yet")
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("Start a conversation about \"\(album.name)\" or comment on a specific photo.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    isComposerFocused = false
                }
                Spacer()
            } else {
                messageList(dimmed: dimmed)
            }

            if let err = errorMessage, !serverUnsupported {
                Text(err)
                    .font(.piks(11.5))
                    .foregroundStyle(c.danger)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
            }

            composerBar
                .overlay { Color.black.opacity(dimmed ? Self.dimAlpha : 0).allowsHitTesting(false) }
        }
        .background(c.canvas)
        .overlayPreferenceValue(ChatBubbleBoundsKey.self) { anchors in
            GeometryReader { proxy in
                if let target = actionTarget, let anchor = anchors[target.id] {
                    actionsOverlay(for: target, rect: proxy[anchor], container: proxy.size)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.18), value: dimmed)
        .onChange(of: vm.realtimeEventSequence) { _, _ in
            for evt in vm.drainChatEvents() where evt.albumId == album.id {
                handleChatEvent(evt)
            }
        }
        .task(id: album.id) {
            vm.startRealtimeStream()
            await loadComments(initial: true)
            if scenePhase == .active {
                await vm.markAlbumCommentsRead(albumId: album.id)
            }
            // Smart fallback: 20s when SSE is live, 3s if SSE is reconnecting
            while !Task.isCancelled && !serverUnsupported {
                let waitNs: UInt64 = vm.sseConnected ? 20_000_000_000 : 3_000_000_000
                try? await Task.sleep(nanoseconds: waitNs)
                guard !Task.isCancelled else { break }
                // Polling marks messages seen on the server, so only poll while the chat is on screen
                if scenePhase == .active {
                    await loadComments(initial: false)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, initialLoadDone else { return }
            Task {
                await loadComments(initial: false)
                await vm.markAlbumCommentsRead(albumId: album.id)
            }
        }
        .onChange(of: comments.map(\.id)) { _, ids in
            if let target = actionTarget, !ids.contains(target.id) { actionTarget = nil }
        }
        .onChange(of: draftText) { _, text in
            handleDraftChanged(text)
        }
        .task(id: typingPeers.isEmpty) {
            // Drop typing indicators that stopped refreshing (sender left, lost connection…)
            while !typingPeers.isEmpty && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let now = Date()
                let alive = typingPeers.filter { $0.value.expiresAt > now }
                if alive.count != typingPeers.count {
                    withAnimation(.easeOut(duration: 0.2)) { typingPeers = alive }
                }
            }
        }
        .onDisappear {
            typingIdleTask?.cancel()
            if typingAnnounced {
                vm.sendTyping(albumId: album.id, typing: false)
            }
        }
        .background(c.canvas.ignoresSafeArea())
        .visualEffect { [presented, edgeDragX] content, proxy in
            content.offset(x: presented ? edgeDragX : proxy.size.width)
        }
        .onAppear {
            withAnimation(Self.slideSpring, completionCriteria: .logicallyComplete) {
                presented = true
            } completion: {
                slideFinished = true
                startEntranceIfReady()
            }
        }
        .onChange(of: loading) { _, _ in startEntranceIfReady() }
        .onChange(of: comments.isEmpty) { _, _ in startEntranceIfReady() }
        .overlay(alignment: .leading) {
            // Swipe from the left edge to go back, like a pushed navigation page
            Color.clear
                .frame(width: 22)
                .contentShape(Rectangle())
                .padding(.top, 64)
                .gesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .global)
                        .onChanged { value in
                            edgeDragX = max(0, value.translation.width)
                        }
                        .onEnded { value in
                            if value.translation.width > 110 || value.predictedEndTranslation.width > 260 {
                                close()
                            } else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { edgeDragX = 0 }
                            }
                        }
                )
        }
    }

    /// Plain header (no system toolbar, so no glass button background): back, centered title + status.
    private var chatHeader: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(album.name)
                    .font(.piks(16, weight: .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                if let typing = typingLabel {
                    Text(typing)
                        .font(.piks(11.5, weight: .medium))
                        .foregroundStyle(c.accent)
                        .lineLimit(1)
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(vm.sseConnected ? c.success : c.subtle)
                            .frame(width: 6, height: 6)
                        Text(vm.sseConnected ? "Live" : "Syncing…")
                            .font(.piks(11, weight: .medium))
                            .foregroundStyle(vm.sseConnected ? c.success : c.muted)
                    }
                }
            }
            .padding(.horizontal, 56)

            HStack {
                Button {
                    PiksHaptics.tap()
                    close()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(c.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
            }
            .padding(.leading, 4)
        }
        .frame(height: 50)
        .frame(maxWidth: .infinity)
        .background(c.surface.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border).frame(height: 1)
        }
    }

    private func messageList(dimmed: Bool) -> some View {
        let breaks = dayBreaks
        let lastMine = lastMineId
        let entranceOrder = Dictionary(
            comments.enumerated().map { ($1.id, comments.count - 1 - $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(comments) { comment in
                        let isMine = comment.userId == vm.user?.id
                        let order = entranceOrder[comment.id] ?? 0
                        VStack(spacing: 10) {
                            if let label = breaks[comment.id] {
                                ChatDateBreakView(label: label)
                                    .modifier(ChatEntranceModifier(phase: entrancePhase, order: order, anchor: .center))
                                    .opacity(dimmed ? Self.dimmedRowOpacity : 1)
                            }
                            commentRow(comment, isMine: isMine, isLastMine: comment.id == lastMine)
                                .modifier(
                                    ChatEntranceModifier(
                                        phase: entrancePhase,
                                        order: order,
                                        anchor: isMine ? .bottomTrailing : .bottomLeading
                                    )
                                )
                                .modifier(
                                    ChatBubblePopModifier(
                                        isMine: isMine,
                                        animate: animatedCommentIds.contains(comment.id)
                                    )
                                )
                                .opacity(dimmed && actionTarget?.id != comment.id ? Self.dimmedRowOpacity : 1)
                        }
                        .id(comment.id)
                        .transition(
                            .asymmetric(
                                insertion: .identity,
                                removal: .scale(scale: 0.6, anchor: isMine ? .trailing : .leading)
                                    .combined(with: .opacity)
                            )
                        )
                    }
                    if let typing = typingLabel {
                        TypingIndicatorView(label: typing)
                            .modifier(ChatEntranceModifier(phase: entrancePhase, order: 0, anchor: .bottomLeading))
                            .opacity(dimmed ? Self.dimmedRowOpacity : 1)
                            .id("typing-indicator")
                            .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 14)
            }
            .background(Color.black.opacity(dimmed ? Self.dimAlpha : 0))
            .scrollDismissesKeyboard(.immediately)
            .contentShape(Rectangle())
            .onTapGesture {
                if isComposerFocused { isComposerFocused = false }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6).onChanged { _ in
                    if isComposerFocused { isComposerFocused = false }
                    if actionTarget != nil { dismissActions() }
                }
            )
            .defaultScrollAnchor(.bottom)
            .onChange(of: comments.last?.id) { oldId, lastId in
                guard let lastId else { return }
                if oldId == nil {
                    proxy.scrollTo(lastId, anchor: .bottom)
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
            .onAppear {
                if let lastId = comments.last?.id {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            }
        }
    }

    private func handleChatEvent(_ evt: RealtimeServerEvent) {
        switch evt.type {
        case "comment_created":
            guard let created = evt.comment else { return }
            typingPeers.removeValue(forKey: created.userId)
            if !comments.contains(where: { $0.id == created.id }) {
                animatedCommentIds.insert(created.id)
                withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                    comments.append(created)
                }
                if scenePhase == .active && created.userId != vm.user?.id {
                    Task { await vm.markAlbumCommentsRead(albumId: album.id) }
                }
            }
        case "comment_updated":
            if let updated = evt.comment, let idx = comments.firstIndex(where: { $0.id == updated.id }) {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                    comments[idx] = updated
                }
            }
        case "comment_deleted":
            if let cid = evt.commentId {
                withAnimation(.easeOut(duration: 0.2)) {
                    comments.removeAll { $0.id == cid }
                }
            }
        case "typing":
            guard let uid = evt.userId, uid != vm.user?.id else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                if evt.typing == false {
                    typingPeers.removeValue(forKey: uid)
                } else {
                    typingPeers[uid] = TypingPeer(
                        name: evt.displayName ?? "Someone",
                        expiresAt: Date().addingTimeInterval(6)
                    )
                }
            }
        case "chat_receipt":
            if let receipt = evt.receipt, receipt.userId != vm.user?.id {
                receipts[receipt.userId] = receipt
            }
        default:
            break
        }
    }

    /// Announces typing (refreshed every few seconds), and stops after 5 s idle or when the draft is cleared.
    private func handleDraftChanged(_ text: String) {
        guard !serverUnsupported else { return }
        typingIdleTask?.cancel()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if typingAnnounced {
                vm.sendTyping(albumId: album.id, typing: false)
                typingAnnounced = false
            }
            return
        }
        if !typingAnnounced || Date().timeIntervalSince(lastTypingSentAt) > 3.5 {
            vm.sendTyping(albumId: album.id, typing: true)
            typingAnnounced = true
            lastTypingSentAt = Date()
        }
        let albumId = album.id
        typingIdleTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            vm.sendTyping(albumId: albumId, typing: false)
            typingAnnounced = false
        }
    }

    private var typingLabel: String? {
        let names = typingPeers.values.map { peer -> String in
            let first = peer.name.split(separator: " ").first.map(String.init) ?? peer.name
            return first.isEmpty ? peer.name : first
        }.sorted()
        switch names.count {
        case 0: return nil
        case 1: return "\(names[0]) is typing…"
        case 2: return "\(names[0]) and \(names[1]) are typing…"
        default: return "\(names.count) people are typing…"
        }
    }

    /// First message of each day gets a date break above it.
    private var dayBreaks: [String: String] {
        var out: [String: String] = [:]
        var previous: DateComponents? = nil
        let cal = Calendar.current
        for comment in comments {
            guard let date = Self.parseDate(comment.createdAt) else { continue }
            let day = cal.dateComponents([.year, .month, .day], from: date)
            if day != previous {
                out[comment.id] = Self.dayLabel(for: date)
                previous = day
            }
        }
        return out
    }

    private var lastMineId: String? {
        comments.last(where: { $0.userId == vm.user?.id })?.id
    }

    /// Delivery state of my messages from the other members' receipts (hidden on servers without receipts).
    private func deliveryStatus(_ comment: AlbumComment) -> ChatDeliveryStatus? {
        guard comment.userId == vm.user?.id, !receipts.isEmpty else { return nil }
        if receipts.values.contains(where: { ($0.readAt ?? "") >= comment.createdAt }) { return .seen }
        if receipts.values.contains(where: { ($0.deliveredAt ?? "") >= comment.createdAt }) { return .delivered }
        return .sent
    }

    private func seenCaption(_ comment: AlbumComment) -> String? {
        guard let status = deliveryStatus(comment) else { return nil }
        switch status {
        case .seen:
            let seenBy = receipts.values.filter { ($0.readAt ?? "") >= comment.createdAt }
            if seenBy.count == receipts.count {
                return receipts.count == 1 ? "Seen" : "Seen by everyone"
            }
            let names = seenBy.map { $0.displayName.split(separator: " ").first.map(String.init) ?? $0.displayName }
            return "Seen by " + names.sorted().joined(separator: ", ")
        case .delivered:
            return "Delivered"
        case .sent:
            return "Sent"
        }
    }

    private static func parseDate(_ iso: String) -> Date? {
        if let d = isoFractional.date(from: iso) { return d }
        return isoPlain.date(from: iso)
    }

    private static func dayLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let startToday = cal.startOfDay(for: Date())
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: startToday), date >= weekAgo {
            return date.formatted(.dateTime.weekday(.wide))
        }
        if cal.component(.year, from: date) == cal.component(.year, from: Date()) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain = ISO8601DateFormatter()

    private func close() {
        isComposerFocused = false
        actionTarget = nil
        withAnimation(Self.slideSpring, completionCriteria: .logicallyComplete) {
            presented = false
        } completion: {
            vm.closeAlbumChat()
        }
    }

    /// Starts the bubble entrance once the page is in place and there is something to show
    /// (cached messages pop in right away; otherwise after the first load).
    private func startEntranceIfReady() {
        guard entrancePhase == .waiting, slideFinished, !loading || !comments.isEmpty else { return }
        entrancePhase = .revealing
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            entrancePhase = .settled
        }
    }

    private func dismissActions() {
        withAnimation(.easeOut(duration: 0.16)) { actionTarget = nil }
    }

    private func actionsOverlay(for comment: AlbumComment, rect: CGRect, container: CGSize) -> some View {
        let isMine = comment.userId == vm.user?.id
        let canDelete = isMine || !album.isSharedWithMe
        let messageText = comment.body
        var copyAction: (() -> Void)? = nil
        if !messageText.isEmpty {
            copyAction = {
                UIPasteboard.general.string = messageText
                dismissActions()
                vm.showToast("Message copied")
            }
        }
        var deleteAction: (() -> Void)? = nil
        if canDelete {
            deleteAction = {
                PiksHaptics.tap()
                dismissActions()
                Task { await deleteComment(comment) }
            }
        }
        return ChatActionsOverlay(
            rect: rect,
            container: container,
            isMine: isMine,
            emojis: Self.quickEmojis,
            myReactions: Set(comment.reactions.filter(\.reactedByMe).map(\.emoji)),
            onReact: { emoji in
                PiksHaptics.tick()
                dismissActions()
                Task { await toggleReaction(comment: comment, emoji: emoji) }
            },
            onReply: {
                dismissActions()
                withAnimation(.easeOut(duration: 0.16)) { replyingTo = comment }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { isComposerFocused = true }
            },
            onCopy: copyAction,
            onDelete: deleteAction,
            onDismiss: { dismissActions() }
        )
    }

    private var unsupportedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(c.warning)
            Text("Shared album comments require updating Piks Server with the Comments API.")
                .font(.piks(12))
                .foregroundStyle(c.ink)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(c.warningSoft)
    }

    private func commentRow(_ comment: AlbumComment, isMine: Bool, isLastMine: Bool) -> some View {
        let parent = comment.parentId.flatMap { commentsById[$0] }
        let replyAuthor = comment.replyToDisplayName ?? parent?.displayName
        let replySnippet = comment.replyToBody ?? parent?.body

        let primaryText: Color = isMine ? .white : c.ink
        let secondaryText: Color = isMine ? Color.white.opacity(0.78) : c.subtle
        let innerCardBg: Color = isMine ? Color.white.opacity(0.16) : c.surfaceSubtle
        let innerCardBorder: Color = isMine ? Color.white.opacity(0.22) : c.border
        let bubbleShape = ChatBubbleShape(isMine: isMine)

        return HStack(alignment: .bottom, spacing: 6) {
            if isMine {
                Spacer(minLength: 44)
            } else {
                PiksAvatarView(
                    userId: comment.userId,
                    displayName: comment.displayName,
                    hasAvatar: comment.hasAvatar,
                    avatarVersion: comment.avatarUpdatedAt,
                    prefetcher: vm.container.prefetcher,
                    size: 28
                )
                .padding(.bottom, 2)
            }

            // Keeps long messages readable on iPad instead of spanning the whole screen
            ChatBubbleWidthCap(maxWidth: 560) {
            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                // Bubble body with left/right curved tail
                VStack(alignment: .leading, spacing: 6) {
                    // Top metadata row (sender name for others + timestamp)
                    HStack(spacing: 6) {
                        if !isMine {
                            Text(comment.displayName)
                                .font(.piks(12, weight: .bold))
                                .foregroundStyle(c.accent)
                                .lineLimit(1)
                        }
                        Text(relativeTime(comment.createdAt))
                            .font(.piks(10.5))
                            .foregroundStyle(secondaryText)
                        if let status = deliveryStatus(comment) {
                            DeliveryTicks(status: status)
                        }
                    }

                    // Quoted reply stripe when replying to another comment or reply
                    if let replyAuthor, let replySnippet, !replySnippet.isEmpty {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(isMine ? Color.white.opacity(0.85) : c.accent)
                                .frame(width: 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(replyAuthor)
                                    .font(.piks(11, weight: .semibold))
                                    .foregroundStyle(isMine ? .white : c.accentInk)
                                Text(replySnippet)
                                    .font(.piks(11.5))
                                    .foregroundStyle(isMine ? Color.white.opacity(0.85) : c.muted)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(innerCardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    // Inline tappable photo attachment when commenting on a specific picture
                    if let mediaId = comment.mediaId, !mediaId.isEmpty {
                        Button {
                            PiksHaptics.tap()
                            close()
                            vm.openMediaFromChat(album: album, mediaId: mediaId)
                        } label: {
                            HStack(spacing: 8) {
                                PiksAlbumCoverView(
                                    coverMediaId: mediaId,
                                    isEncrypted: comment.mediaIsEncrypted,
                                    prefetcher: vm.container.prefetcher,
                                    vaultUnlocked: vm.vault.isUnlocked(),
                                    shareKeyVersion: vm.vault.shareKeyVersion,
                                    maxPixelSize: 160
                                )
                                .frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Commented on a photo")
                                        .font(.piks(12, weight: .semibold))
                                        .foregroundStyle(primaryText)
                                    Text("Tap to view")
                                        .font(.piks(11))
                                        .foregroundStyle(isMine ? Color.white.opacity(0.85) : c.accent)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(secondaryText)
                            }
                            .padding(6)
                            .background(innerCardBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(innerCardBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                    Text(comment.body)
                        .font(.piks(14.5))
                        .foregroundStyle(primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 9)
                .padding(.bottom, 10)
                .padding(.leading, isMine ? 12 : 19)
                .padding(.trailing, isMine ? 19 : 12)
                .background(
                    bubbleShape.fill(isMine ? c.accent : c.surface)
                )
                .overlay(
                    bubbleShape.stroke(isMine ? Color.clear : c.border, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(isMine ? 0.10 : 0.04), radius: 3, y: 1)
                .contentShape(bubbleShape)
                .scaleEffect(actionTarget?.id == comment.id ? 1.04 : 1, anchor: isMine ? .trailing : .leading)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: actionTarget?.id == comment.id)
                .anchorPreference(key: ChatBubbleBoundsKey.self, value: .bounds) { anchor in
                    actionTarget?.id == comment.id ? [comment.id: anchor] : [:]
                }
                // Simultaneous so a drag that starts on a bubble still scrolls the conversation
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.35, maximumDistance: 10).onEnded { _ in
                        PiksHaptics.tap()
                        isComposerFocused = false
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            actionTarget = comment
                        }
                    }
                )

                // Existing reaction pills (tap to toggle your reaction)
                let activeReactions = comment.reactions.filter { $0.count > 0 }
                if !activeReactions.isEmpty {
                    FlowChipsView(items: activeReactions) { rx in
                        Button {
                            PiksHaptics.tick()
                            Task { await toggleReaction(comment: comment, emoji: rx.emoji) }
                        } label: {
                            HStack(spacing: 4) {
                                Text(rx.emoji).font(.system(size: 13))
                                Text("\(rx.count)")
                                    .font(.piks(11.5, weight: .semibold))
                                    .foregroundStyle(rx.reactedByMe ? c.accentInk : c.muted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(rx.reactedByMe ? c.accentSoft : c.surface)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(
                                    rx.reactedByMe ? c.accent.opacity(0.45) : c.border,
                                    lineWidth: 1
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(isMine ? .trailing : .leading, 8)
                }

                if isLastMine, let caption = seenCaption(comment) {
                    Text(caption)
                        .font(.piks(11))
                        .foregroundStyle(c.subtle)
                        .padding(.trailing, 8)
                        .transition(.opacity)
                }
            }
            }

            if isMine {
                PiksAvatarView(
                    userId: comment.userId,
                    displayName: comment.displayName,
                    hasAvatar: comment.hasAvatar,
                    avatarVersion: comment.avatarUpdatedAt,
                    prefetcher: vm.container.prefetcher,
                    size: 28
                )
                .padding(.bottom, 2)
            } else {
                Spacer(minLength: 44)
            }
        }
    }

    private var composerBar: some View {
        VStack(spacing: 8) {
            Rectangle().fill(c.border).frame(height: 1)

            // Active reply banner
            if let target = replyingTo {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(c.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Replying to \(target.displayName)")
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                        Text(target.body)
                            .font(.piks(11.5))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { replyingTo = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(c.subtle)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(c.accentSoft)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Attached specific photo chip (from Lightbox)
            if let media = attachedMedia {
                HStack(spacing: 8) {
                    PiksMediaThumbView(
                        item: media,
                        prefetcher: vm.container.prefetcher,
                        vaultUnlocked: vm.vault.isUnlocked(),
                        shareKeyVersion: vm.vault.shareKeyVersion,
                        maxPixelSize: 120
                    )
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Commenting on this \(media.isVideo ? "video" : "photo")")
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(c.ink)
                        Text("Will appear inline in the album conversation")
                            .font(.piks(10.5))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { attachedMedia = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(c.subtle)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(c.surfaceSubtle)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(spacing: 8) {
                TextField(
                    replyingTo != nil ? "Write a reply…" : (attachedMedia != nil ? "Comment on this photo…" : "Message members…"),
                    text: $draftText,
                    axis: .vertical
                )
                .focused($isComposerFocused)
                .lineLimit(1...4)
                .font(.piks(14))
                .foregroundStyle(c.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(c.surfaceSubtle)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(c.border, lineWidth: 1))

                let canSend = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending && !serverUnsupported
                Button {
                    PiksHaptics.tap()
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) {
                        sendPulse = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.7)) {
                            sendPulse = false
                        }
                    }
                    Task { await sendMessage() }
                } label: {
                    Group {
                        if sending {
                            ProgressView().tint(.white).scaleEffect(0.75)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .background(canSend ? c.accent : c.subtle.opacity(0.4))
                    .clipShape(Circle())
                    .scaleEffect(sendPulse ? 0.84 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .background(c.surface)
    }

    private func loadComments(initial: Bool) async {
        if initial { loading = true }
        defer { if initial { loading = false } }
        do {
            let res = try await vm.container.api.listAlbumComments(albumId: album.id)
            vm.chatCache[album.id] = res
            let myId = vm.user?.id
            receipts = Dictionary(
                res.receipts.filter { $0.userId != myId }.map { ($0.userId, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            let existingIds = Set(comments.map(\.id))
            if initialLoadDone {
                let newlyArrived = res.comments.filter { !existingIds.contains($0.id) }
                if !newlyArrived.isEmpty {
                    for cItem in newlyArrived {
                        animatedCommentIds.insert(cItem.id)
                    }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.76)) {
                        comments = res.comments
                    }
                    // Keep notifications marked read while actively viewing this chat
                    if scenePhase == .active {
                        await vm.markAlbumCommentsRead(albumId: album.id)
                    }
                } else {
                    comments = res.comments
                }
            } else {
                comments = res.comments
                initialLoadDone = true
            }
            serverUnsupported = false
            errorMessage = nil
        } catch let err as ApiException where err.status == 404 {
            serverUnsupported = true
        } catch {
            if initial {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func sendMessage() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        errorMessage = nil
        defer { sending = false }
        do {
            let created = try await vm.container.api.postAlbumComment(
                albumId: album.id,
                body: text,
                parentId: replyingTo?.id,
                mediaId: attachedMedia?.id
            )
            animatedCommentIds.insert(created.id)
            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                // The live stream may already have delivered this message before the POST returned
                if let idx = comments.firstIndex(where: { $0.id == created.id }) {
                    comments[idx] = created
                } else {
                    comments.append(created)
                }
                draftText = ""
                replyingTo = nil
                attachedMedia = nil
            }
        } catch let err as ApiException where err.status == 404 {
            serverUnsupported = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteComment(_ comment: AlbumComment) async {
        do {
            try await vm.container.api.deleteAlbumComment(albumId: album.id, commentId: comment.id)
            withAnimation(.easeOut(duration: 0.2)) {
                comments.removeAll { $0.id == comment.id }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleReaction(comment: AlbumComment, emoji: String) async {
        do {
            // One reaction per member: picking a different emoji first removes the previous one
            let current = comments.first(where: { $0.id == comment.id }) ?? comment
            if let previous = current.reactions.first(where: { $0.reactedByMe && $0.emoji != emoji })?.emoji {
                _ = try await vm.container.api.toggleCommentReaction(
                    albumId: album.id,
                    commentId: comment.id,
                    emoji: previous
                )
            }
            let updated = try await vm.container.api.toggleCommentReaction(
                albumId: album.id,
                commentId: comment.id,
                emoji: emoji
            )
            if let idx = comments.firstIndex(where: { $0.id == updated.id }) {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) {
                    comments[idx] = updated
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func relativeTime(_ iso: String) -> String {
        guard let date = FormatUtils.parseIsoDate(iso) else { return "" }
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        return rel.localizedString(for: date, relativeTo: Date())
    }
}

private struct TypingPeer: Equatable {
    let name: String
    let expiresAt: Date
}

private enum ChatDeliveryStatus {
    case sent, delivered, seen
}

/// Double (or single) check mark used for delivery status inside outgoing bubbles.
private struct DeliveryTicks: View {
    let status: ChatDeliveryStatus

    var body: some View {
        HStack(spacing: -6) {
            Image(systemName: "checkmark")
            if status != .sent {
                Image(systemName: "checkmark")
            }
        }
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(Color.white.opacity(status == .seen ? 1 : 0.6))
        .accessibilityLabel(status == .seen ? "Seen" : (status == .delivered ? "Delivered" : "Sent"))
    }
}

private struct ChatDateBreakView: View {
    @Environment(\.piksColors) private var c
    let label: String

    var body: some View {
        Text(label)
            .font(.piks(11.5, weight: .semibold))
            .foregroundStyle(c.muted)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(c.surface))
            .overlay(Capsule().stroke(c.border, lineWidth: 1))
            .frame(maxWidth: .infinity)
    }
}

/// "Alice is typing…" with three bouncing dots in an incoming-style bubble.
private struct TypingIndicatorView: View {
    @Environment(\.piksColors) private var c
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        let phase = (t / 1.1 - Double(i) * 0.18).truncatingRemainder(dividingBy: 1)
                        let local = phase < 0 ? phase + 1 : phase
                        let lift = local < 0.4 ? sin(local / 0.4 * .pi) : 0
                        Circle()
                            .fill(c.muted)
                            .frame(width: 7, height: 7)
                            .offset(y: -5 * lift)
                            .opacity(0.45 + 0.55 * lift)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16).fill(c.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.border, lineWidth: 1))

            Text(label)
                .font(.piks(11))
                .foregroundStyle(c.subtle)
                .lineLimit(1)
        }
        .padding(.leading, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
