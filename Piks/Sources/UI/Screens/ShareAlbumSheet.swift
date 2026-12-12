import SwiftUI
import UIKit
import PiksCore

/// Full zero-knowledge Album Sharing sheet matching Android's ShareAlbumSheet 1:1:
/// - Share with other Piks users (Can upload, Allow download, Include encrypted)
/// - E2EE X25519 Album Share Key (ASK) wrapping, Sync Keys & Rotate Share Key
/// - Public Share Links with label, password, expiry, download toggle & `#k=` URL-fragment key
public struct ShareAlbumSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel
    let album: AlbumSummary

    @State private var details: AlbumShareDetails? = nil
    @State private var loading = true
    @State private var busy = false
    @State private var userSearch = ""
    @State private var searchResults: [ShareableUser] = []

    // New recipient permissions
    @State private var newCanUpload = false
    @State private var newAllowDownload = true
    @State private var newIncludeEncrypted = false

    // Public link creation
    @State private var linkLabel = ""
    @State private var linkPassword = ""
    @State private var linkExpiryKey: String = "never" // "never" | "24h" | "7d" | "30d"
    @State private var linkAllowDownload = true
    @State private var linkIncludeEncrypted = false
    @State private var latestCreatedUrl: String? = nil
    @State private var showRotateKeyConfirm = false
    @State private var e2eeInfoExpanded = false
    @State private var shareUrlToPresent: URL? = nil
    @State private var didAutoSync = false

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    } else if let details {
                        // Encrypted Key Sync Banner
                        if details.encryptedItemCount > 0 {
                            encryptedKeyCard(details)
                        }

                        // Share with Piks Users
                        PiksCard {
                            Text("Share with Piks Users")
                                .font(.piks(15, weight: .bold))
                                .foregroundStyle(c.ink)

                            PiksTextField("Search username or name...", text: $userSearch, leadingIcon: "magnifyingglass")
                                .onChange(of: userSearch) { _, q in
                                    Task { searchResults = (try? await vm.container.api.searchShareableUsers(query: q)) ?? [] }
                                }

                            VStack(spacing: 6) {
                                Toggle("Can upload", isOn: $newCanUpload).font(.piks(13)).tint(c.accent)
                                Toggle("Allow download", isOn: $newAllowDownload).font(.piks(13)).tint(c.accent)
                                Toggle("Include encrypted items", isOn: $newIncludeEncrypted)
                                    .font(.piks(13))
                                    .tint(c.accent)
                                    .disabled(!vm.vault.isUnlocked())
                            }

                            let existingRecipientIds = Set(details.recipients.map(\.userId))
                            let filteredCandidates = searchResults.filter { candidate in
                                !existingRecipientIds.contains(candidate.id) && candidate.id != vm.user?.id
                            }

                            if !filteredCandidates.isEmpty {
                                Divider().background(c.border)
                                ForEach(filteredCandidates) { candidate in
                                    HStack(spacing: 10) {
                                        PiksAvatarView(
                                            userId: candidate.id,
                                            displayName: candidate.displayName,
                                            hasAvatar: candidate.hasAvatar,
                                            avatarVersion: candidate.avatarUpdatedAt,
                                            prefetcher: vm.container.prefetcher,
                                            size: 34
                                        )
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(candidate.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink)
                                            Text("@\(candidate.username)\(candidate.hasVault ? " · Vault ready" : "")")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.muted)
                                        }
                                        Spacer()
                                        Button("Add") {
                                            PiksHaptics.tap()
                                            Task { await addRecipient(candidate) }
                                        }
                                        .font(.piks(12.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(c.accent)
                                        .clipShape(Capsule())
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            if !details.recipients.isEmpty {
                                Divider().background(c.border)
                                Text("Shared with (\(details.recipients.count))")
                                    .font(.piks(12, weight: .semibold))
                                    .foregroundStyle(c.muted)
                                ForEach(details.recipients) { r in
                                    recipientRow(r, hasEncryptedItems: details.encryptedItemCount > 0)
                                }
                            }
                        }

                        // Public Share Links
                        PiksCard {
                            HStack {
                                Text("Public Share Links")
                                    .font(.piks(15, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Spacer()
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        e2eeInfoExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "info.circle").font(.system(size: 13))
                                        Text(e2eeInfoExpanded ? "Hide E2EE info" : "How E2EE works")
                                            .font(.piks(11.5, weight: .semibold))
                                    }
                                    .foregroundStyle(c.accent)
                                }
                                .buttonStyle(.plain)
                            }

                            if e2eeInfoExpanded {
                                Text("Anyone with the link can view this album. For encrypted albums, Piks embeds the zero-knowledge Album Share Key in the URL fragment (#k=...) which browsers never send to the server.")
                                    .font(.piks(12))
                                    .foregroundStyle(c.muted)
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(c.surfaceSubtle)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .transition(.opacity)
                            }

                            PiksTextField("Label (optional)", text: $linkLabel, autocapitalization: .words)
                            PiksPasswordField("Password protection (optional)", text: $linkPassword)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Expires").font(.piks(11.5, weight: .medium)).foregroundStyle(c.muted)
                                PiksSegmentedBar(
                                    options: [("never", "Never"), ("24h", "24 hours"), ("7d", "7 days"), ("30d", "30 days")],
                                    selected: linkExpiryKey
                                ) { linkExpiryKey = $0 }
                            }

                            Toggle("Allow download", isOn: $linkAllowDownload).font(.piks(13)).tint(c.accent)
                            Toggle("Include encrypted items (#k=...)", isOn: $linkIncludeEncrypted)
                                .font(.piks(13))
                                .tint(c.accent)
                                .disabled(!vm.vault.isUnlocked())

                            PiksPrimaryButton(title: "Create & Copy Public Link", icon: "link.badge.plus", loading: busy) {
                                PiksHaptics.tap()
                                Task { await createPublicLink() }
                            }

                            if let createdUrl = latestCreatedUrl {
                                HStack(spacing: 10) {
                                    Text(createdUrl)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(c.accent)
                                        .lineLimit(2)
                                    Spacer()
                                    Button {
                                        PiksHaptics.tap()
                                        UIPasteboard.general.string = createdUrl
                                        vm.showToast("Share link copied")
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(c.accent)
                                    }
                                    .buttonStyle(.plain)
                                    if let u = URL(string: createdUrl) {
                                        ShareLink(item: u) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(c.accent)
                                        }
                                    }
                                }
                                .padding(10)
                                .background(c.accentSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }

                            if !details.publicLinks.isEmpty {
                                Divider().background(c.border)
                                ForEach(details.publicLinks) { link in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(link.label.isEmpty ? "Public Link" : link.label)
                                                .font(.piks(13.5, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                            Text("\(link.allowDownload ? "Downloads on" : "View only")\(link.includeEncrypted ? " · E2EE" : "")\(link.hasPassword ? " · Password" : "")")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.muted)
                                        }
                                        Spacer()
                                        Button {
                                            PiksHaptics.tap()
                                            Task { await copyPublicLink(link) }
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .foregroundStyle(c.accent)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Copy link")

                                        Button {
                                            PiksHaptics.tap()
                                            Task {
                                                if let u = await resolvedPublicLinkURL(link) {
                                                    shareUrlToPresent = u
                                                }
                                            }
                                        } label: {
                                            Image(systemName: "square.and.arrow.up")
                                                .foregroundStyle(c.accent)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Share link")

                                        Button {
                                            PiksHaptics.tap()
                                            Task { await revokePublicLink(link.id) }
                                        } label: {
                                            Image(systemName: "trash")
                                                .foregroundStyle(c.danger)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Revoke link")
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .navigationTitle("Share \"\(album.name)\"")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await reloadShares()
                searchResults = (try? await vm.container.api.searchShareableUsers(query: "")) ?? []
                await autoSyncPendingKeysIfNeeded()
            }
            .sheet(isPresented: Binding(
                get: { shareUrlToPresent != nil },
                set: { if !$0 { shareUrlToPresent = nil } }
            )) {
                if let url = shareUrlToPresent {
                    ShareActivitySheet(items: [url]) {
                        shareUrlToPresent = nil
                    }
                }
            }
            .alert("Rotate Album Share Key?", isPresented: $showRotateKeyConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Rotate Key", role: .destructive) {
                    Task { await syncOrRotateKeys(rotate: true) }
                }
            } message: {
                Text("Rotating generates a new zero-knowledge Album Share Key and re-wraps keys for current Piks recipients. Any existing public #k= share links for encrypted items will stop working and must be re-shared.")
            }
        }
    }

    private func encryptedKeyCard(_ d: AlbumShareDetails) -> some View {
        let missingKeys = d.encryptedItemCount - d.wrappedItemCount
        return PiksCard {
            HStack {
                Image(systemName: "lock.shield.fill").foregroundStyle(missingKeys > 0 ? c.warning : c.success)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Zero-Knowledge Album Keys (v\(d.askVersion))")
                        .font(.piks(13.5, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("\(d.wrappedItemCount)/\(d.encryptedItemCount) encrypted items synced")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                }
            }
            HStack(spacing: 8) {
                PiksSecondaryButton(title: "Sync Keys", icon: "arrow.triangle.2.circlepath") {
                    PiksHaptics.tap()
                    Task { await syncOrRotateKeys(rotate: false) }
                }
                PiksSecondaryButton(title: "Rotate Key", icon: "key.radiowaves.forward") {
                    PiksHaptics.tap()
                    showRotateKeyConfirm = true
                }
            }
            .disabled(!vm.vault.isUnlocked() || busy)
        }
    }

    private func recipientRow(_ r: AlbumShareRecipient, hasEncryptedItems: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PiksAvatarView(
                    userId: r.userId,
                    displayName: r.displayName,
                    hasAvatar: r.hasAvatar,
                    avatarVersion: r.avatarUpdatedAt,
                    prefetcher: vm.container.prefetcher,
                    size: 34
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink)
                    Text("@\(r.username)").font(.piks(11.5)).foregroundStyle(c.muted)
                }
                Spacer()
                Button {
                    PiksHaptics.tap()
                    Task { await removeRecipient(r.userId) }
                } label: {
                    Image(systemName: "trash").foregroundStyle(c.danger)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                permBadge("Upload", active: r.canUpload) {
                    Task { await updateRecipient(r, canUpload: !r.canUpload) }
                }
                permBadge("Download", active: r.allowDownload) {
                    Task { await updateRecipient(r, allowDownload: !r.allowDownload) }
                }
                permBadge("Encrypted", active: r.includeEncrypted) {
                    Task { await updateRecipient(r, includeEncrypted: !r.includeEncrypted) }
                }
            }

            if hasEncryptedItems && r.includeEncrypted && !r.hasWrappedAsk {
                if let pub = r.sharePublicKeyB64, !pub.isEmpty {
                    Button {
                        PiksHaptics.tap()
                        Task { await syncRecipientKey(r) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .semibold))
                            Text("Sync key").font(.piks(11.5, weight: .semibold))
                        }
                        .foregroundStyle(c.accentInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(c.accentSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.vault.isUnlocked() || busy)
                } else {
                    Text("Waiting for user to unlock Vault")
                        .font(.piks(11.5, weight: .medium))
                        .foregroundStyle(c.warning)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func permBadge(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.piks(11, weight: .semibold))
                .foregroundStyle(active ? .white : c.muted)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? c.accent : c.surfaceSubtle)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions & E2EE Key Management

    private func reloadShares() async {
        loading = true
        defer { loading = false }
        details = try? await vm.container.api.getAlbumShares(albumId: album.id)
    }

    private func ensureAlbumShareKey() async throws -> Data {
        if let existing = await vm.vault.resolveAlbumShareKey(album: album) {
            return existing
        }
        guard let mk = vm.vault.getMasterKeyCopy() else {
            throw NSError(domain: "ShareAlbum", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unlock Vault first"])
        }
        let ask = PiksCryptoEngine.generateAlbumShareKey()
        let (ownerWrapped, ownerIv) = try PiksCryptoEngine.wrapAlbumShareKeyForOwner(masterKey: mk, albumShareKey: ask)
        details = try await vm.container.api.putAlbumShareKey(
            albumId: album.id,
            ownerWrappedAskB64: ownerWrapped,
            ownerAskIvB64: ownerIv
        )
        vm.vault.registerAlbumShareKey(albumId: album.id, ask: ask)
        return ask
    }

    private func autoSyncPendingKeysIfNeeded() async {
        guard !didAutoSync, vm.vault.isUnlocked(), let d = details else { return }
        didAutoSync = true
        let hasUnsyncedItems = d.encryptedItemCount > 0 && d.wrappedItemCount < d.encryptedItemCount
        let hasUnsyncedRecipients = d.recipients.contains {
            $0.includeEncrypted && !$0.hasWrappedAsk && !($0.sharePublicKeyB64?.isEmpty ?? true)
        }
        if hasUnsyncedItems || hasUnsyncedRecipients {
            await syncOrRotateKeys(rotate: false, silentToast: true)
        }
    }

    private func syncRecipientKey(_ r: AlbumShareRecipient) async {
        guard let pub = r.sharePublicKeyB64, !pub.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let ask = try await ensureAlbumShareKey()
            let wrapped = try PiksCryptoEngine.wrapAlbumShareKeyForRecipient(recipientPublicKeyB64: pub, albumShareKey: ask)
            details = try await vm.container.api.updateAlbumUserShare(
                albumId: album.id,
                targetUserId: r.userId,
                includeEncrypted: true,
                wrappedAsk: wrapped
            )
            await vm.loadAlbums()
            vm.showToast("Synced key for \(r.displayName)")
        } catch {
            vm.showToast("Key sync failed: \(error.localizedDescription)")
        }
    }

    private func fetchAllAlbumMediaPaginated() async -> [MediaItem] {
        var all: [MediaItem] = []
        var cursor: String? = nil
        var pages = 0
        while pages < 40 {
            pages += 1
            guard let page = try? await vm.container.api.listMedia(cursor: cursor, limit: 250, albumId: album.id) else {
                break
            }
            all.append(contentsOf: page.items)
            guard let next = page.nextCursor, !next.isEmpty, !page.items.isEmpty else { break }
            cursor = next
        }
        return all
    }

    private func syncOrRotateKeys(rotate: Bool, silentToast: Bool = false) async {
        guard let mk = vm.vault.getMasterKeyCopy(), let cur = details else { return }
        busy = true
        defer { busy = false }
        do {
            let ask: Data
            if rotate {
                ask = PiksCryptoEngine.generateAlbumShareKey()
            } else {
                ask = try await ensureAlbumShareKey()
            }
            let (ownerWrapped, ownerIv) = try PiksCryptoEngine.wrapAlbumShareKeyForOwner(masterKey: mk, albumShareKey: ask)

            // Cursor-paginated wrapping for ALL encrypted items in album (handles albums > 500 items)
            let albumMedia = await fetchAllAlbumMediaPaginated()
            var itemKeys: [(String, String, String)] = []
            for m in albumMedia where m.isEncrypted {
                if var fek = vm.vault.unwrapItemFileKey(m) {
                    defer { fek.zeroOut() }
                    let (wf, wiv) = try PiksCryptoEngine.wrapFileKeyForAlbum(albumShareKey: ask, fileKey: fek)
                    itemKeys.append((m.id, wf, wiv))
                }
            }

            // Re-wrap ASK for all eligible encrypted recipients
            var recipKeys: [(String, PiksCryptoEngine.RecipientWrappedAsk)] = []
            for r in cur.recipients where r.includeEncrypted {
                if let pub = r.sharePublicKeyB64, !pub.isEmpty,
                   let wrapped = try? PiksCryptoEngine.wrapAlbumShareKeyForRecipient(recipientPublicKeyB64: pub, albumShareKey: ask) {
                    recipKeys.append((r.userId, wrapped))
                }
            }

            details = try await vm.container.api.putAlbumShareKey(
                albumId: album.id,
                ownerWrappedAskB64: ownerWrapped,
                ownerAskIvB64: ownerIv,
                rotate: rotate,
                itemKeys: itemKeys,
                recipientKeys: recipKeys
            )
            vm.vault.registerAlbumShareKey(albumId: album.id, ask: ask)
            await vm.loadAlbums()
            if !silentToast {
                vm.showToast(rotate ? "Album share key rotated" : "Encrypted album keys synced")
            }
        } catch {
            if !silentToast {
                vm.showToast("Key sync failed: \(error.localizedDescription)")
            }
        }
    }

    private func addRecipient(_ candidate: ShareableUser) async {
        busy = true
        defer { busy = false }
        do {
            var wrappedAsk: PiksCryptoEngine.RecipientWrappedAsk? = nil
            if newIncludeEncrypted, let pub = candidate.sharePublicKeyB64, !pub.isEmpty {
                let ask = try await ensureAlbumShareKey()
                wrappedAsk = try PiksCryptoEngine.wrapAlbumShareKeyForRecipient(recipientPublicKeyB64: pub, albumShareKey: ask)
            }
            details = try await vm.container.api.upsertAlbumUserShare(
                albumId: album.id,
                userId: candidate.id,
                canUpload: newCanUpload,
                allowDownload: newAllowDownload,
                includeEncrypted: newIncludeEncrypted,
                wrappedAsk: wrappedAsk
            )
            if newIncludeEncrypted { await syncOrRotateKeys(rotate: false) }
            await vm.loadAlbums()
            vm.showToast("Shared with \(candidate.displayName)")
        } catch {
            vm.showToast("Share failed: \(error.localizedDescription)")
        }
    }

    private func updateRecipient(
        _ r: AlbumShareRecipient,
        canUpload: Bool? = nil,
        allowDownload: Bool? = nil,
        includeEncrypted: Bool? = nil
    ) async {
        busy = true
        defer { busy = false }
        do {
            var wrappedAsk: PiksCryptoEngine.RecipientWrappedAsk? = nil
            if includeEncrypted == true {
                if let pub = r.sharePublicKeyB64, !pub.isEmpty {
                    let ask = try await ensureAlbumShareKey()
                    wrappedAsk = try PiksCryptoEngine.wrapAlbumShareKeyForRecipient(recipientPublicKeyB64: pub, albumShareKey: ask)
                } else {
                    vm.showToast("\(r.displayName) needs to enable & unlock their Vault first")
                }
            }
            details = try await vm.container.api.updateAlbumUserShare(
                albumId: album.id,
                targetUserId: r.userId,
                canUpload: canUpload,
                allowDownload: allowDownload,
                includeEncrypted: includeEncrypted,
                wrappedAsk: wrappedAsk
            )
            if includeEncrypted == true {
                await syncOrRotateKeys(rotate: false)
            } else {
                await vm.loadAlbums()
            }
        } catch {
            vm.showToast("Update failed: \(error.localizedDescription)")
        }
    }

    private func removeRecipient(_ userId: String) async {
        do {
            details = try await vm.container.api.removeAlbumUserShare(albumId: album.id, targetUserId: userId)
            await vm.loadAlbums()
            vm.showToast("Removed recipient")
        } catch {
            vm.showToast("Remove failed: \(error.localizedDescription)")
        }
    }

    private func createPublicLink() async {
        busy = true
        defer { busy = false }
        do {
            var askForFragment: Data? = nil
            if linkIncludeEncrypted {
                askForFragment = try await ensureAlbumShareKey()
                await syncOrRotateKeys(rotate: false)
            }
            var expIso: String? = nil
            switch linkExpiryKey {
            case "24h":
                expIso = ISO8601DateFormatter().string(from: Date().addingTimeInterval(24 * 3600))
            case "7d":
                expIso = ISO8601DateFormatter().string(from: Date().addingTimeInterval(7 * 86400))
            case "30d":
                expIso = ISO8601DateFormatter().string(from: Date().addingTimeInterval(30 * 86400))
            default:
                expIso = nil
            }
            let resp = try await vm.container.api.createAlbumPublicLink(
                albumId: album.id,
                label: linkLabel,
                password: linkPassword,
                expiresAt: expIso,
                allowDownload: linkAllowDownload,
                includeEncrypted: linkIncludeEncrypted
            )
            details = resp.shares
            var url = "\(vm.container.api.baseUrl())/share/\(resp.link.token)"
            if let ask = askForFragment {
                url += "#k=\(PiksCryptoEngine.toBase64Url(ask))"
            }
            latestCreatedUrl = url
            UIPasteboard.general.string = url
            linkLabel = ""
            linkPassword = ""
            await vm.loadAlbums()
            vm.showToast("Public link created & copied")
        } catch {
            vm.showToast("Failed: \(error.localizedDescription)")
        }
    }

    private func resolvedPublicLinkURL(_ link: AlbumPublicLink) async -> URL? {
        var url = "\(vm.container.api.baseUrl())/share/\(link.token)"
        if link.includeEncrypted, let ask = await vm.vault.resolveAlbumShareKey(album: album) {
            url += "#k=\(PiksCryptoEngine.toBase64Url(ask))"
        }
        return URL(string: url)
    }

    private func copyPublicLink(_ link: AlbumPublicLink) async {
        guard let url = await resolvedPublicLinkURL(link) else { return }
        UIPasteboard.general.string = url.absoluteString
        vm.showToast("Share link copied")
    }

    private func revokePublicLink(_ linkId: String) async {
        do {
            details = try await vm.container.api.deleteAlbumPublicLink(albumId: album.id, linkId: linkId)
            await vm.loadAlbums()
            vm.showToast("Public link revoked")
        } catch {
            vm.showToast("Revoke failed: \(error.localizedDescription)")
        }
    }
}
