import SwiftUI
import UIKit
import PiksCore

/// Main Piks navigation shell matching Android's PiksAppShell 1:1:
/// - Slide-out navigation drawer with user avatar, storage quota bar, section badges, live Vault auto-lock countdown, theme toggle & logout
/// - Top bar with animated Piks activity logo + live progress popup, interactive Search bar (Quick filters, Recent searches, Top tags), and Upload button
/// - Offline / Server-Unreachable connectivity banner with Retry
/// - Bottom navigation bar (Photos, Favorites, Albums, Places)
public struct PiksAppShell<Content: View>: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let showBottomBar: Bool
    let content: Content

    @State private var drawerOpen = false
    @State private var drawerDragOffset: CGFloat = 0
    @State private var searchFocused = false
    @State private var showActivityPopover = false
    @State private var vaultCountdownText: String = "Unlocked"
    @State private var vaultNearExpiry = false
    @FocusState private var searchFieldFocused: Bool

    private let drawerWidth: CGFloat = 292

    public init(vm: PiksViewModel, showBottomBar: Bool = true, @ViewBuilder content: () -> Content) {
        self.vm = vm
        self.showBottomBar = showBottomBar
        self.content = content()
    }

    private var hasActiveBackgroundTask: Bool {
        vm.pendingUploadCount > 0 || vm.emptyTrashJob?.isRunning == true || vm.bulkTransferProgress != nil
    }

    private var drawerOffsetX: CGFloat {
        if drawerOpen {
            return min(0, max(-drawerWidth, drawerDragOffset))
        } else {
            return -drawerWidth + min(drawerWidth, max(0, drawerDragOffset))
        }
    }

    private var drawerProgress: CGFloat {
        min(1, max(0, (drawerOffsetX + drawerWidth) / drawerWidth))
    }

    private func dismissSearchKeyboard() {
        searchFieldFocused = false
        searchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func openDrawer() {
        dismissSearchKeyboard()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
            drawerOpen = true
            drawerDragOffset = 0
        }
    }

    private func closeDrawer() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
            drawerOpen = false
            drawerDragOffset = 0
        }
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topBar
                if vm.offlineBannerState != "online" {
                    offlineBanner
                }
                ZStack(alignment: .top) {
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .scrollDismissesKeyboard(.immediately)
                        .simultaneousGesture(
                            TapGesture().onEnded {
                                if searchFocused || searchFieldFocused {
                                    dismissSearchKeyboard()
                                }
                            }
                        )
                    if searchFocused && vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Color.black.opacity(0.001)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                dismissSearchKeyboard()
                            }
                        searchSuggestionsPanel
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                if showBottomBar && vm.selectedIds.isEmpty {
                    bottomBar
                }
            }
            .background(c.canvas)
            .zIndex(0)

            // Left-edge swipe-to-open gesture strip (smartly disabled on Places map so map panning stays unobstructed)
            if !drawerOpen && vm.section != .places {
                Color.clear
                    .frame(width: 22)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onChanged { val in
                                guard !drawerOpen else { return }
                                if val.translation.width > 0 && abs(val.translation.width) > abs(val.translation.height) * 0.8 {
                                    drawerDragOffset = min(drawerWidth, val.translation.width)
                                }
                            }
                            .onEnded { val in
                                guard !drawerOpen else { return }
                                if val.translation.width > 70 || val.predictedEndTranslation.width > 140 {
                                    PiksHaptics.tick()
                                    openDrawer()
                                } else {
                                    closeDrawer()
                                }
                            }
                    )
                    .zIndex(5)
            }

            // Scrim overlay — always animated smoothly on BOTH open and close
            Color.black
                .opacity(0.45 * Double(drawerProgress))
                .ignoresSafeArea()
                .allowsHitTesting(drawerOpen)
                .onTapGesture { closeDrawer() }
                .zIndex(10)

            // Slide-out Navigation Drawer — offset-driven for butter-smooth open, close, edge-swipe open, and swipe-left dismiss
            drawerSheet
                .frame(width: drawerWidth)
                .offset(x: drawerOffsetX)
                .allowsHitTesting(drawerOpen)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { val in
                            guard drawerOpen else { return }
                            if val.translation.width < 0 {
                                drawerDragOffset = val.translation.width
                            }
                        }
                        .onEnded { val in
                            guard drawerOpen else { return }
                            if val.translation.width < -70 || val.predictedEndTranslation.width < -140 {
                                closeDrawer()
                            } else {
                                openDrawer()
                            }
                        }
                )
                .zIndex(11)
            .onChange(of: vm.section) { _, _ in
                if searchFocused || searchFieldFocused {
                    dismissSearchKeyboard()
                }
            }
            .onChange(of: vm.lightboxIndex) { _, idx in
                if idx != nil && (searchFocused || searchFieldFocused) {
                    dismissSearchKeyboard()
                }
            }
        }
        .animation(.easeOut(duration: 0.18), value: searchFocused)
        .task(id: "\(vm.vault.status)_\(vm.vault.autoLockDeadlineEpochMs ?? 0)") {
            guard vm.vault.status == .unlocked else {
                vaultNearExpiry = false
                vaultCountdownText = "Unlocked"
                return
            }
            while !Task.isCancelled && vm.vault.status == .unlocked {
                if vm.vault.checkAutoLockExpiration() {
                    vaultNearExpiry = false
                    vm.refreshCacheStats()
                    break
                }
                if let dl = vm.vault.autoLockDeadlineEpochMs {
                    let remMs = max(0, dl - Int64(Date().timeIntervalSince1970 * 1000))
                    vaultNearExpiry = remMs < 120_000
                    if remMs <= 0 {
                        vaultCountdownText = "Unlocked"
                    } else if remMs < 60_000 {
                        vaultCountdownText = "Unlocked · <1m"
                    } else {
                        let mins = Int((remMs + 59_999) / 60_000)
                        if mins >= 60 {
                            let hrs = mins / 60
                            let r = mins % 60
                            vaultCountdownText = r > 0 ? "Unlocked · \(hrs)h\(r)m" : "Unlocked · \(hrs)h"
                        } else {
                            vaultCountdownText = "Unlocked · \(mins)m"
                        }
                    }
                } else {
                    vaultNearExpiry = false
                    vaultCountdownText = "Unlocked"
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                openDrawer()
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                dismissSearchKeyboard()
                if hasActiveBackgroundTask {
                    showActivityPopover.toggle()
                } else {
                    vm.navigate(to: .photos)
                }
            } label: {
                PiksShutterLogo(size: 24, animating: hasActiveBackgroundTask)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showActivityPopover) {
                activityPopupContent
                    .presentationCompactAdaptation(.popover)
            }

            // Spacious pill search bar matching Android PiksTopBar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundStyle(searchFocused ? c.accent : c.subtle)
                TextField("Search Piks…", text: Binding(
                    get: { vm.searchQuery },
                    set: {
                        vm.setSearchQuery($0)
                        if vm.section == .settings || vm.section == .admin || vm.section == .backup {
                            vm.navigate(to: .photos)
                        }
                    }
                ))
                .font(.piks(13.5))
                .foregroundStyle(c.ink)
                .focused($searchFieldFocused)
                .submitLabel(.search)
                .onSubmit {
                    let trimmed = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.count >= 2 { vm.settings.recordRecentSearch(trimmed) }
                    searchFieldFocused = false
                }
                .onChange(of: searchFieldFocused) { _, focused in
                    searchFocused = focused
                }
                if !vm.searchQuery.isEmpty {
                    Button {
                        vm.setSearchQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(c.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(c.surfaceSubtle.opacity(0.9))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(searchFocused ? c.accent.opacity(0.6) : c.border, lineWidth: 1))

            // Upload button with live inline count (matches Android PiksTopBar)
            Button {
                dismissSearchKeyboard()
                vm.showUploadSheet = true
            } label: {
                HStack(spacing: 4) {
                    PiksIconUpload(size: 18, color: .white)
                    if vm.pendingUploadCount > 0 {
                        Text("\(vm.pendingUploadCount)")
                            .font(.piks(11.5, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, vm.pendingUploadCount > 0 ? 10 : 11)
                .frame(height: 38)
                .background(c.accent)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Upload")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(c.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border).frame(height: 1)
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: vm.offlineBannerState == "offline" ? "wifi.slash" : "exclamationmark.icloud")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(c.warning)
            Text(vm.offlineBannerState == "offline" ? "You're offline — showing cached data" : "Server unreachable")
                .font(.piks(12.5, weight: .medium))
                .foregroundStyle(c.ink)
            Spacer()
            Button("Retry") {
                Task { await vm.retryConnection() }
            }
            .font(.piks(12, weight: .bold))
            .foregroundStyle(c.accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(c.warningSoft)
    }

    private var searchSuggestionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("QUICK FILTERS")
                    .font(.piks(10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(c.subtle)
                Spacer()
                Button {
                    PiksHaptics.tap()
                    dismissSearchKeyboard()
                } label: {
                    Text("Close")
                        .font(.piks(11.5, weight: .semibold))
                        .foregroundStyle(c.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickFilterChip(label: "Photos", icon: "photo", active: vm.typeFilter == "photo") {
                        vm.applyQuickSearchFilter("photo")
                        dismissSearchKeyboard()
                    }
                    quickFilterChip(label: "Videos", icon: "video", active: vm.typeFilter == "video") {
                        vm.applyQuickSearchFilter("video")
                        dismissSearchKeyboard()
                    }
                    quickFilterChip(label: "Favorites", icon: "heart", active: vm.section == .favorites) {
                        vm.applyQuickSearchFilter("favorite")
                        dismissSearchKeyboard()
                    }
                    quickFilterChip(label: "Encrypted", icon: "lock.shield", active: vm.encFilter == "true") {
                        vm.applyQuickSearchFilter("encrypted")
                        dismissSearchKeyboard()
                    }
                }
            }

            if !vm.settings.recentSearches.isEmpty {
                HStack {
                    Text("Recent searches")
                        .font(.piks(11.5, weight: .semibold))
                        .foregroundStyle(c.muted)
                    Spacer()
                    Button("Clear") { vm.settings.clearRecentSearches() }
                        .font(.piks(11.5, weight: .semibold))
                        .foregroundStyle(c.accent)
                }
                FlowChipsView(items: vm.settings.recentSearches) { q in
                    HStack(spacing: 4) {
                        Button {
                            vm.setSearchQuery(q)
                            dismissSearchKeyboard()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 11))
                                Text(q).font(.piks(12, weight: .medium))
                            }
                            .foregroundStyle(c.ink)
                        }
                        .buttonStyle(.plain)
                        Button {
                            vm.settings.removeRecentSearch(q)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(c.muted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(c.surfaceSubtle)
                    .clipShape(Capsule())
                }
            }

            if !vm.topTags.isEmpty {
                Text("Top tags")
                    .font(.piks(11.5, weight: .semibold))
                    .foregroundStyle(c.muted)
                FlowChipsView(items: vm.topTags) { tag in
                    Button {
                        vm.setSearchQuery(tag)
                        dismissSearchKeyboard()
                    } label: {
                        Text("#\(tag)")
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(c.accentSoft)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(c.borderStrong).frame(height: 1) }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
    }

    private func quickFilterChip(label: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12))
                Text(label).font(.piks(12.5, weight: .semibold))
            }
            .foregroundStyle(active ? .white : c.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(active ? c.accent : c.surfaceSubtle)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var activityPopupContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Background Activity")
                .font(.piks(14, weight: .bold))
                .foregroundStyle(c.ink)

            if vm.pendingUploadCount > 0 {
                Button {
                    showActivityPopover = false
                    vm.showUploadSheet = true
                } label: {
                    HStack {
                        Image(systemName: "arrow.up.circle.fill").foregroundStyle(c.accent)
                        Text("\(vm.pendingUploadCount) upload\(vm.pendingUploadCount == 1 ? "" : "s") in progress")
                            .font(.piks(13, weight: .medium))
                            .foregroundStyle(c.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(c.muted)
                    }
                }
                .buttonStyle(.plain)
            }

            if let job = vm.emptyTrashJob, job.isRunning {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Emptying Trash: \(job.deleted)/\(job.total) (\(job.progressPct)%)")
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.danger)
                    ProgressView(value: Double(job.progressPct), total: 100)
                        .tint(c.danger)
                    Text("Freed \(FormatUtils.formatBytes(job.freedBytes))")
                        .font(.piks(11.5))
                        .foregroundStyle(c.muted)
                }
            }

            if let bulk = vm.bulkTransferProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(bulk.label): \(bulk.processed)/\(bulk.total)")
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.ink)
                    ProgressView(value: Double(bulk.progressPct), total: 100)
                        .tint(c.accent)
                    if let fn = bulk.currentFileName {
                        Text(fn).font(.piks(11)).foregroundStyle(c.muted).lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 260)
        .background(c.surface)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 0) {
            bottomTab(.photos, label: "Photos")
            bottomTab(.favorites, label: "Favorites")
            bottomTab(.albums, label: "Albums")
            bottomTab(.places, label: "Places")
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(c.surface.opacity(0.96))
        .overlay(alignment: .top) { Rectangle().fill(c.border).frame(height: 1) }
    }

    private func tabActiveColor(_ target: NavSection) -> Color {
        switch target {
        case .favorites: return Color(hex: 0xF43F5E)
        case .trash: return c.danger
        default: return c.accent
        }
    }

    @ViewBuilder
    private func navSectionIcon(_ target: NavSection, active: Bool, inactiveTint: Color? = nil) -> some View {
        switch target {
        case .photos:
            PiksIconPhotos(active: active, size: 20, inactiveTint: inactiveTint)
        case .favorites:
            PiksIconFavorites(active: active, size: 20, inactiveTint: inactiveTint)
        case .albums:
            PiksIconAlbums(active: active, size: 20, inactiveTint: inactiveTint)
        case .places:
            PiksIconPlaces(active: active, size: 20, inactiveTint: inactiveTint)
        case .trash:
            PiksIconTrash(active: active, size: 20, inactiveTint: inactiveTint)
        case .settings:
            PiksIconSettings(active: active, size: 20, inactiveTint: inactiveTint)
        case .admin:
            PiksIconAdmin(active: active, size: 20, inactiveTint: inactiveTint)
        case .backup:
            Image(systemName: "icloud.and.arrow.up")
                .font(.system(size: 16, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? c.accent : (inactiveTint ?? c.muted))
                .frame(width: 20, height: 20)
        }
    }

    private func bottomTab(_ target: NavSection, label: String) -> some View {
        let active = vm.section == target
        let activeTint = tabActiveColor(target)
        let labelColor = active ? activeTint : c.subtle
        return Button {
            dismissSearchKeyboard()
            if !active { PiksHaptics.tick() }
            vm.navigate(to: target)
        } label: {
            VStack(spacing: 3) {
                navSectionIcon(target, active: active, inactiveTint: c.subtle)
                    .scaleEffect(active ? 1.08 : 1.0)
                    .animation(.spring(response: 0.30, dampingFraction: 0.65), value: active)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(active ? activeTint.opacity(0.13) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .animation(.easeInOut(duration: 0.20), value: active)
                Text(label)
                    .font(.piks(11, weight: active ? .semibold : .medium))
                    .foregroundStyle(labelColor)
                    .animation(.easeInOut(duration: 0.18), value: active)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Slide-out Navigation Drawer (matches Android PiksDrawerContent 1:1)

    private var drawerSheet: some View {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.1"
        let settingsActive = vm.section == .settings || vm.section == .backup

        return VStack(alignment: .leading, spacing: 0) {
            // Brand header matching Android & Web sidebar
            HStack(spacing: 12) {
                PiksShutterLogo(size: 34, animating: hasActiveBackgroundTask)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Piks")
                        .font(.piks(19, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("PRIVATE VAULT · v\(appVersion)")
                        .font(.piks(10, weight: .semibold))
                        .tracking(1.0)
                        .foregroundStyle(c.subtle)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(height: 66)

            Rectangle().fill(c.border).frame(height: 1)

            // Scrollable LIBRARY & WORKSPACE nav sections
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LIBRARY")
                            .font(.piks(10.5, weight: .semibold))
                            .tracking(1.0)
                            .foregroundStyle(c.subtle)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)

                        drawerItem(.photos, label: "Photos")
                        drawerItem(.favorites, label: "Favorites")
                        drawerItem(.albums, label: "Albums", badge: vm.albums.count)
                        drawerItem(.places, label: "Places")
                        drawerItem(.trash, label: "Trash", badge: vm.user?.trashCount ?? 0)
                    }

                    if vm.user?.isAdmin == true {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("WORKSPACE")
                                .font(.piks(10.5, weight: .semibold))
                                .tracking(1.0)
                                .foregroundStyle(c.subtle)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)

                            drawerItem(.admin, label: "Administration")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
            }

            Rectangle().fill(c.border).frame(height: 1)

            // Bottom quick controls (equal-width animated Vault + Theme) + Storage card + Profile/Settings/Logout footer
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    // Equal-width animated Vault Lock button
                    Button {
                        PiksHaptics.tap()
                        closeDrawer()
                        vm.handleVaultAction()
                    } label: {
                        HStack(spacing: 5) {
                            ZStack {
                                vaultStatusIcon
                                    .id("\(vm.vault.status)_\(vaultNearExpiry)")
                                    .transition(.scale(scale: 0.72).combined(with: .opacity))
                            }
                            .animation(.spring(response: 0.30, dampingFraction: 0.68), value: vm.vault.status)
                            .animation(.easeInOut(duration: 0.22), value: vaultNearExpiry)

                            Text(drawerVaultCompactLabel)
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(vaultTint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(vaultSoftBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(vaultBorderColor, lineWidth: 1)
                        )
                        .animation(.easeInOut(duration: 0.22), value: vm.vault.status)
                        .animation(.easeInOut(duration: 0.22), value: vaultNearExpiry)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    // Equal-width animated Dark/Light Theme toggle button
                    Button {
                        PiksHaptics.tap()
                        vm.toggleLightDarkTheme()
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Image(systemName: c.isDark ? "moon.fill" : "sun.max.fill")
                                    .id(c.isDark)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                    .rotationEffect(.degrees(c.isDark ? 0 : 180))
                                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                            }
                            .animation(.spring(response: 0.42, dampingFraction: 0.65), value: c.isDark)

                            Text(c.isDark ? "Dark" : "Light")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.ink)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.isDark ? "Switch to light mode" : "Switch to dark mode")
                }

                // Storage card with cyan-blue gradient bar & folder path
                if let u = vm.user {
                    let quotaPct: Int? = u.quotaBytes > 0
                        ? min(100, max(0, Int((Double(u.usedBytes) / Double(u.quotaBytes)) * 100.0)))
                        : nil

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            HStack(spacing: 6) {
                                PiksIconDriveStorage(size: 15)
                                Text("Storage")
                                    .font(.piks(12, weight: .medium))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            Text(FormatUtils.formatBytes(u.usedBytes))
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.ink)
                        }

                        if let pct = quotaPct {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(c.border)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(
                                            pct > 90
                                                ? AnyShapeStyle(c.danger)
                                                : AnyShapeStyle(
                                                    LinearGradient(
                                                        colors: [c.accent, Color(hex: 0x06B6D4)],
                                                        startPoint: .leading,
                                                        endPoint: .trailing
                                                    )
                                                )
                                        )
                                        .frame(width: geo.size.width * max(0.04, CGFloat(pct) / 100.0))
                                }
                            }
                            .frame(height: 6)

                            Text("\(pct)% of \(FormatUtils.formatBytes(u.quotaBytes))")
                                .font(.piks(11))
                                .foregroundStyle(c.subtle)
                        } else {
                            Text("Folder: \(u.username.lowercased())/")
                                .font(.piks(11))
                                .foregroundStyle(c.subtle)
                        }
                    }
                    .padding(12)
                    .background(c.surfaceSubtle.opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.border, lineWidth: 1))

                    // Profile / Settings / Logout footer row
                    HStack(spacing: 4) {
                        Button {
                            PiksHaptics.tap()
                            vm.navigate(to: .settings)
                            closeDrawer()
                        } label: {
                            HStack(spacing: 10) {
                                PiksAvatarView(
                                    userId: u.id,
                                    displayName: u.displayName,
                                    hasAvatar: u.hasAvatar,
                                    avatarVersion: u.avatarUpdatedAt,
                                    prefetcher: vm.container.prefetcher,
                                    size: 34
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(u.displayName)
                                        .font(.piks(13.5, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                        .lineLimit(1)
                                    Text("@\(u.username)")
                                        .font(.piks(11.5))
                                        .foregroundStyle(c.subtle)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            PiksHaptics.tap()
                            vm.navigate(to: .settings)
                            closeDrawer()
                        } label: {
                            PiksIconSettings(active: settingsActive, size: 19, inactiveTint: c.subtle)
                                .frame(width: 36, height: 36)
                                .background(settingsActive ? c.accentSoft : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(settingsActive ? c.accent.opacity(0.25) : Color.clear, lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Settings")

                        Button {
                            PiksHaptics.tap()
                            closeDrawer()
                            Task { await vm.logout() }
                        } label: {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(c.subtle)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Sign out")
                    }
                }
            }
            .padding(14)
        }
        .background(c.surface)
        .overlay(alignment: .trailing) { Rectangle().fill(c.borderStrong).frame(width: 1) }
    }

    private var drawerVaultCompactLabel: String {
        switch vm.vault.status {
        case .unlocked: return vaultCountdownText
        case .locked: return "Locked"
        case .notSetup, .loading: return "Vault"
        }
    }

    private func drawerItem(_ target: NavSection, label: String, badge: Int = 0) -> some View {
        let active = vm.section == target
        let activeTint = tabActiveColor(target)
        let activeBg: Color = {
            switch target {
            case .favorites: return Color(hex: 0xF43F5E).opacity(c.isDark ? 0.16 : 0.12)
            case .trash: return c.dangerSoft
            default: return c.accentSoft
            }
        }()
        return Button {
            PiksHaptics.tap()
            vm.navigate(to: target)
            closeDrawer()
        } label: {
            HStack(spacing: 12) {
                navSectionIcon(target, active: active)
                    .frame(width: 22)
                Text(label)
                    .font(.piks(14, weight: active ? .semibold : .medium))
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.piks(11.5, weight: .bold))
                        .foregroundStyle(active ? .white : c.muted)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(active ? activeTint : c.surfaceSubtle)
                        .clipShape(Capsule())
                }
            }
            .foregroundStyle(active ? activeTint : c.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? activeBg : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var vaultStatusIcon: some View {
        switch vm.vault.status {
        case .unlocked:
            PiksIconVaultShield(active: true, size: 19)
        case .locked:
            PiksIconVaultLocked(size: 19)
        case .notSetup, .loading:
            PiksIconVaultShield(active: false, size: 19)
        }
    }

    private var vaultTint: Color {
        switch vm.vault.status {
        case .unlocked: return vaultNearExpiry ? c.warning : c.success
        case .locked: return c.warning
        case .notSetup, .loading: return c.muted
        }
    }

    private var vaultSoftBackground: Color {
        switch vm.vault.status {
        case .unlocked: return vaultNearExpiry ? c.warningSoft : c.successSoft
        case .locked: return c.warningSoft
        case .notSetup, .loading: return c.surfaceSubtle
        }
    }

    private var vaultBorderColor: Color {
        switch vm.vault.status {
        case .unlocked: return (vaultNearExpiry ? c.warning : c.success).opacity(0.35)
        case .locked: return c.warning.opacity(0.35)
        case .notSetup, .loading: return c.border
        }
    }

    private var vaultStatusLabel: String {
        switch vm.vault.status {
        case .unlocked: return vaultCountdownText
        case .locked: return "Locked · Tap to unlock"
        case .notSetup: return "Not configured · Set up"
        case .loading: return "Checking..."
        }
    }
}
