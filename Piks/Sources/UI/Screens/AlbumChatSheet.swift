import SwiftUI
import PiksCore

/// Shared Album Conversation sheet supporting:
/// - Album-wide messages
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
    @State private var loading = true
    @State private var sending = false
    @State private var serverUnsupported = false
    @State private var errorMessage: String? = nil

    @State private var draftText = ""
    @State private var replyingTo: AlbumComment? = nil
    @State private var reactionPickerTargetId: String? = nil

    private static let quickEmojis = ["❤️", "😂", "👍", "🔥", "😮", "🎉"]

    public init(vm: PiksViewModel, album: AlbumSummary, initialMedia: MediaItem? = nil) {
        self.vm = vm
        self.album = album
        self._attachedMedia = State(initialValue: initialMedia)
    }

    private var commentsById: [String: AlbumComment] {
        Dictionary(uniqueKeysWithValues: comments.map { ($0.id, $0) })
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
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(comments) { comment in
                                    commentRow(comment)
                                        .id(comment.id)
                                }
                            }
                            .padding(14)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .onChange(of: comments.count) { _, _ in
                            if let lastId = comments.last?.id {
                                withAnimation(.easeOut(duration: 0.2)) {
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: album.id) {
                await loadComments(initial: true)
                await vm.markAlbumCommentsRead(albumId: album.id)
                // Lightweight live poll while chat is open
                while !Task.isCancelled && !serverUnsupported {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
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

    private func commentRow(_ comment: AlbumComment) -> some View {
        let isMine = comment.userId == vm.user?.id
        let canDelete = isMine || (!album.isSharedWithMe)
        let parent = comment.parentId.flatMap { commentsById[$0] }
        let replyAuthor = comment.replyToDisplayName ?? parent?.displayName
        let replySnippet = comment.replyToBody ?? parent?.body

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                PiksAvatarView(
                    userId: comment.userId,
                    displayName: comment.displayName,
                    hasAvatar: comment.hasAvatar,
                    avatarVersion: comment.avatarUpdatedAt,
                    prefetcher: vm.container.prefetcher,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(comment.displayName)
                            .font(.piks(13.5, weight: .semibold))
                            .foregroundStyle(isMine ? c.accent : c.ink)
                            .lineLimit(1)
                        Text(relativeTime(comment.createdAt))
                            .font(.piks(11))
                            .foregroundStyle(c.subtle)
                        Spacer()
                        Button {
                            PiksHaptics.tick()
                            withAnimation(.easeInOut(duration: 0.16)) {
                                reactionPickerTargetId = (reactionPickerTargetId == comment.id) ? nil : comment.id
                            }
                        } label: {
                            Image(systemName: "face.smiling")
                                .font(.system(size: 14))
                                .foregroundStyle(c.muted)
                                .frame(width: 26, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            PiksHaptics.tick()
                            replyingTo = comment
                        } label: {
                            Image(systemName: "arrowshape.turn.up.left")
                                .font(.system(size: 13))
                                .foregroundStyle(c.muted)
                                .frame(width: 26, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if canDelete {
                            Button {
                                PiksHaptics.tap()
                                Task { await deleteComment(comment) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(c.danger.opacity(0.85))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Quoted reply stripe when replying to another comment or reply
                    if let replyAuthor, let replySnippet, !replySnippet.isEmpty {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(c.accent)
                                .frame(width: 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(replyAuthor)
                                    .font(.piks(11, weight: .semibold))
                                    .foregroundStyle(c.accentInk)
                                Text(replySnippet)
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(c.surfaceSubtle)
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
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Commented on a photo")
                                        .font(.piks(12, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("Tap to view in Lightbox")
                                        .font(.piks(11))
                                        .foregroundStyle(c.accent)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(c.subtle)
                            }
                            .padding(6)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                    Text(comment.body)
                        .font(.piks(14))
                        .foregroundStyle(c.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    // Quick emoji reaction bar (toggled per message)
                    if reactionPickerTargetId == comment.id {
                        HStack(spacing: 6) {
                            ForEach(Self.quickEmojis, id: \.self) { emoji in
                                Button {
                                    PiksHaptics.tick()
                                    reactionPickerTargetId = nil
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
                        .background(c.surfaceSubtle)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(c.border, lineWidth: 1))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }

                    // Existing reaction pills (tap to toggle your reaction)
                    if !comment.reactions.isEmpty {
                        FlowChipsView(items: comment.reactions.filter { $0.count > 0 }) { rx in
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
                                .background(rx.reactedByMe ? c.accentSoft : c.surfaceSubtle)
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
                    }
                }
            }
        }
        .padding(10)
        .background(c.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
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
                        replyingTo = nil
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
                        attachedMedia = nil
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
            }

            HStack(spacing: 8) {
                TextField(
                    replyingTo != nil ? "Write a reply…" : (attachedMedia != nil ? "Comment on this photo…" : "Message members…"),
                    text: $draftText,
                    axis: .vertical
                )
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
            comments = res.comments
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
            comments.append(created)
            draftText = ""
            replyingTo = nil
            attachedMedia = nil
        } catch let err as ApiException where err.status == 404 {
            serverUnsupported = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteComment(_ comment: AlbumComment) async {
        do {
            try await vm.container.api.deleteAlbumComment(albumId: album.id, commentId: comment.id)
            comments.removeAll { $0.id == comment.id }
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
                comments[idx] = updated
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
