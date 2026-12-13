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

/// Shared Album Conversation sheet supporting:
/// - Distinct outgoing (right, accent + right tail) & incoming (left, neutral + left tail) chat bubbles
/// - Spring pop + slide animations when sending and receiving messages
/// - Threaded replies to any comment or reply
/// - Emoji reactions on any message (tap pill to toggle, or pick from quick bar)
/// - Photo-linked comments (pre-attached from Lightbox or tapped inline to jump to the photo)
/// - Live auto-refresh & automatic notification read marking
public struct AlbumChatSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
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
    @State private var reactionPickerTargetId: String? = nil
    @FocusState private var isComposerFocused: Bool

    private static let quickEmojis = ["❤️", "😂", "👍", "🔥", "😮", "🎉"]

    public init(vm: PiksViewModel, album: AlbumSummary, initialMedia: MediaItem? = nil) {
        self.vm = vm
        self.album = album
        self._attachedMedia = State(initialValue: initialMedia)
    }

    private var commentsById: [String: AlbumComment] {
        Dictionary(comments.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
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
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(comments) { comment in
                                    let isMine = comment.userId == vm.user?.id
                                    commentRow(comment, isMine: isMine)
                                        .modifier(
                                            ChatBubblePopModifier(
                                                isMine: isMine,
                                                animate: animatedCommentIds.contains(comment.id)
                                            )
                                        )
                                        .id(comment.id)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                        }
                        .scrollDismissesKeyboard(.immediately)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isComposerFocused { isComposerFocused = false }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 6).onChanged { _ in
                                if isComposerFocused { isComposerFocused = false }
                            }
                        )
                        .onChange(of: comments.last?.id) { _, lastId in
                            if let lastId {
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

                if let err = errorMessage, !serverUnsupported {
                    Text(err)
                        .font(.piks(11.5))
                        .foregroundStyle(c.danger)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                }

                composerBar
            }
            .background(c.canvas)
            .navigationTitle("\(album.name) · Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("\(album.name) · Chat")
                            .font(.piks(15, weight: .bold))
                            .foregroundStyle(c.ink)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Circle()
                                .fill(vm.sseConnected ? c.success : c.subtle)
                                .frame(width: 6, height: 6)
                            Text(vm.sseConnected ? "Live" : "Syncing…")
                                .font(.piks(10.5, weight: .medium))
                                .foregroundStyle(vm.sseConnected ? c.success : c.muted)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: vm.realtimeEventSequence) { _, _ in
                guard let evt = vm.latestRealtimeEvent, evt.albumId == album.id else { return }
                switch evt.type {
                case "comment_created":
                    if let created = evt.comment, !comments.contains(where: { $0.id == created.id }) {
                        animatedCommentIds.insert(created.id)
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                            comments.append(created)
                        }
                        Task { await vm.markAlbumCommentsRead(albumId: album.id) }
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
                default:
                    break
                }
            }
            .task(id: album.id) {
                vm.startRealtimeStream()
                await loadComments(initial: true)
                await vm.markAlbumCommentsRead(albumId: album.id)
                // Smart fallback: 20s when SSE is live, 3s if SSE is reconnecting
                while !Task.isCancelled && !serverUnsupported {
                    let waitNs: UInt64 = vm.sseConnected ? 20_000_000_000 : 3_000_000_000
                    try? await Task.sleep(nanoseconds: waitNs)
                    guard !Task.isCancelled else { break }
                    await loadComments(initial: false)
                }
            }
        }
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

    private func commentRow(_ comment: AlbumComment, isMine: Bool) -> some View {
        let canDelete = isMine || (!album.isSharedWithMe)
        let parent = comment.parentId.flatMap { commentsById[$0] }
        let replyAuthor = comment.replyToDisplayName ?? parent?.displayName
        let replySnippet = comment.replyToBody ?? parent?.body

        let primaryText: Color = isMine ? .white : c.ink
        let secondaryText: Color = isMine ? Color.white.opacity(0.78) : c.subtle
        let actionTint: Color = isMine ? Color.white.opacity(0.82) : c.muted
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

            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                // Bubble body with left/right curved tail
                VStack(alignment: .leading, spacing: 6) {
                    // Top metadata row (sender name for others, timestamp + quick actions)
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

                        Spacer(minLength: 8)

                        Button {
                            PiksHaptics.tick()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                reactionPickerTargetId = (reactionPickerTargetId == comment.id) ? nil : comment.id
                            }
                        } label: {
                            Image(systemName: "face.smiling")
                                .font(.system(size: 13))
                                .foregroundStyle(actionTint)
                                .frame(width: 22, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            PiksHaptics.tick()
                            withAnimation(.easeOut(duration: 0.16)) {
                                replyingTo = comment
                            }
                        } label: {
                            Image(systemName: "arrowshape.turn.up.left")
                                .font(.system(size: 12))
                                .foregroundStyle(actionTint)
                                .frame(width: 22, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if canDelete {
                            Button {
                                PiksHaptics.tap()
                                Task { await deleteComment(comment) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isMine ? Color.white.opacity(0.82) : c.danger.opacity(0.85))
                                    .frame(width: 20, height: 20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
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
                            dismiss()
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

                // Quick emoji reaction bar (toggled per message)
                if reactionPickerTargetId == comment.id {
                    HStack(spacing: 5) {
                        ForEach(Self.quickEmojis, id: \.self) { emoji in
                            Button {
                                PiksHaptics.tick()
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                                    reactionPickerTargetId = nil
                                }
                                Task { await toggleReaction(comment: comment, emoji: emoji) }
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 18))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(c.surfaceRaised)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(5)
                    .background(c.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(c.border, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.08), radius: 4, y: 2)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }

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
            }

            if !isMine {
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
                    await vm.markAlbumCommentsRead(albumId: album.id)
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
