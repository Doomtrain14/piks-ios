import SwiftUI
import UIKit
import PiksCore

/// Native iOS SwiftUI navigation shell:
/// - Standard iOS `TabView` (Photos, Favorites, Albums, Places, Settings)
/// - `NavigationStack` per tab with native `.searchable(...)` & `.searchSuggestions` on library tabs
/// - Native top toolbar with animated Piks activity logo + live progress popover, Vault quick-lock pill with auto-lock countdown, and Upload button
/// - Clean offline / server-unreachable banner with Retry
/// - Automatic tab-bar hiding during multi-select so the floating action dock stays unobstructed
public struct PiksAppShell: View {
    @Environment(\.piksColors) private var c
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Bindable var vm: PiksViewModel

    @State private var showActivityPopover = false
    @State private var vaultCountdownText: String = "Unlocked"
    @State private var vaultNearExpiry = false

    private enum RootTab: Hashable {
        case photos
        case albums
        case places
        case settings
    }

    public init(vm: PiksViewModel) {
        self.vm = vm
    }

    private var hasActiveBackgroundTask: Bool {
        vm.pendingUploadCount > 0 || vm.activeDownloadCount > 0 || vm.emptyTrashJob?.isRunning == true || vm.bulkTransferProgress != nil
    }

    private var activeTab: RootTab {
        switch vm.section {
        case .photos: return .photos
        case .albums, .favorites: return .albums
        case .places: return .places
        case .settings, .backup, .trash, .admin: return .settings
        }
    }

    private var isInAlbumsSubView: Bool {
        vm.selectedAlbumId != nil || vm.activeSmartAlbum != nil || vm.selectedOnDeviceFolder != nil
    }

    private var tabSelectionBinding: Binding<RootTab> {
        Binding(
            get: { activeTab },
            set: { next in
                PiksHaptics.tick()
                switch next {
                case .photos:
                    vm.navigate(to: .photos)
                case .albums:
                    if vm.section == .albums && isInAlbumsSubView {
                        vm.closeAlbumDetail()
                    } else {
                        vm.navigate(to: .albums)
                    }
                case .places:
                    vm.navigate(to: .places)
                case .settings:
                    vm.navigate(to: .settings)
                }
            }
        )
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { vm.searchQuery },
            set: { vm.setSearchQuery($0) }
        )
    }

    public var body: some View {
        Group {
            if usesSidebar {
                sidebarShell
            } else {
                tabShell
            }
        }
        .tint(c.accent)
    }

    // MARK: - iPhone Animated Bottom Tab Bar Shell (shrinks on scroll down, grows back at top or on any tab tap)

    private var tabShell: some View {
        Group {
            switch activeTab {
            case .photos:
                libraryTab(title: "Photos", section: .photos) {
                    GalleryScreen(vm: vm)
                }
            case .albums:
                libraryTab(
                    title: isInAlbumsSubView ? "" : "Albums",
                    section: .albums,
                    showAlbumBackButton: vm.selectedAlbumId != nil
                ) {
                    AlbumsScreen(vm: vm)
                }
            case .places:
                placesStack
            case .settings:
                settingsTabStack
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if vm.selectedIds.isEmpty {
                animatedBottomTabBar
            }
        }
    }

    private var animatedBottomTabBar: some View {
        let compact = vm.isBottomBarCompact
        let tabs: [(RootTab, String, String, String)] = [
            (.photos, "Photos", "photo.on.rectangle", "photo.fill.on.rectangle.fill"),
            (.albums, "Albums", "rectangle.stack", "rectangle.stack.fill"),
            (.places, "Places", "map", "map.fill"),
            (.settings, "Settings", "gearshape", "gearshape.fill"),
        ]

        return VStack(spacing: 0) {
            Rectangle()
                .fill(c.border)
                .frame(height: 0.75)

            HStack(spacing: 0) {
                ForEach(tabs, id: \.0) { tab, title, icon, activeIcon in
                    let isSelected = activeTab == tab
                    Button {
                        PiksHaptics.tick()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            vm.expandBottomBar()
                        }
                        switch tab {
                        case .photos:
                            vm.navigate(to: .photos)
                        case .albums:
                            if vm.section == .albums && isInAlbumsSubView {
                                vm.closeAlbumDetail()
                            } else {
                                vm.navigate(to: .albums)
                            }
                        case .places:
                            vm.navigate(to: .places)
                        case .settings:
                            vm.navigate(to: .settings)
                        }
                    } label: {
                        VStack(spacing: compact ? 0 : 3) {
                            Image(systemName: isSelected ? activeIcon : icon)
                                .font(.piks(compact ? 17 : 20, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? c.accent : c.subtle)
                                .scaleEffect(compact ? 0.94 : 1.0)

                            if !compact {
                                Text(title)
                                    .font(.piks(11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? c.accent : c.subtle)
                                    .lineLimit(1)
                                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: compact ? 36 : 54)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, compact ? 2 : 4)
            .padding(.bottom, compact ? 2 : 2)
        }
        .background(c.surface.opacity(0.92))
        .background(.ultraThinMaterial)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: compact)
    }

    // MARK: - iPad Sidebar Shell

    /// iPad in a regular-width window keeps a sidebar on screen; iPhone and narrow iPad
    /// multitasking windows use the tab bar.
    private var usesSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

    private var sidebarSelection: Binding<NavSection?> {
        Binding(
            get: { vm.section },
            set: { next in
                guard let next, next != vm.section else { return }
                PiksHaptics.tick()
                vm.navigate(to: next)
            }
        )
    }

    private var sidebarShell: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: sidebarSelection) {
                Section("Library") {
                    Label("Photos", systemImage: "photo.on.rectangle")
                        .tag(NavSection.photos)
                    Label("Albums", systemImage: "rectangle.stack")
                        .badge(vm.albums.count + vm.sharedAlbums.count)
                        .tag(NavSection.albums)
                    Label("Places", systemImage: "map")
                        .tag(NavSection.places)
                }
                Section("Piks") {
                    Label("Trash", systemImage: "trash")
                        .badge(vm.user?.trashCount ?? 0)
                        .tag(NavSection.trash)
                    Label("Auto Backup", systemImage: "arrow.triangle.2.circlepath")
                        .tag(NavSection.backup)
                    Label("Settings", systemImage: "gearshape")
                        .tag(NavSection.settings)
                    if vm.user?.isAdmin == true {
                        Label("Administration", systemImage: "person.badge.shield.checkmark")
                            .tag(NavSection.admin)
                    }
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarProfileFooter
            }
            .navigationTitle("Piks")
            // Inline like the detail bar, so both headers share one bottom edge
            .navigationBarTitleDisplayMode(.inline)
            .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
            .toolbar(removing: .sidebarToggle)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    leadingActivityButton
                }
            }
        } detail: {
            sidebarDetail
                .overlay(alignment: .bottomTrailing) {
                    if showsFloatingUpload {
                        floatingUploadButton
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: showsFloatingUpload)
                .overlay {
                    // The conversation covers the detail pane only; the sidebar stays usable
                    if let chat = vm.chatTarget {
                        AlbumChatSheet(vm: vm, album: chat.album, initialMedia: chat.media)
                            .id(chat.id)
                            .transition(.identity)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: vm.chatTarget?.id) { _, chatId in
            // The Lightbox is full screen above the panes, so close it when a chat opens from it
            if chatId != nil {
                vm.lightboxIndex = nil
                vm.customLightboxItems = nil
            }
        }
    }

    /// Signed-in account at the foot of the iPad sidebar; opens Settings.
    @ViewBuilder
    private var sidebarProfileFooter: some View {
        if let user = vm.user {
            Button {
                PiksHaptics.tap()
                vm.navigate(to: .settings)
            } label: {
                HStack(spacing: 10) {
                    PiksAvatarView(
                        userId: user.id,
                        displayName: user.displayName,
                        hasAvatar: user.hasAvatar,
                        avatarVersion: user.avatarUpdatedAt,
                        prefetcher: vm.container.prefetcher,
                        size: 34
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(user.displayName)
                            .font(.piks(14, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .lineLimit(1)
                        Text("@\(user.username)")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "gearshape")
                        .font(.piks(15))
                        .foregroundStyle(c.subtle)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .accessibilityLabel("\(user.displayName), open Settings")
        }
    }

    @ViewBuilder
    private var sidebarDetail: some View {
        switch vm.section {
        case .photos:
            libraryTab(title: "Photos", section: .photos) {
                GalleryScreen(vm: vm)
            }
        case .favorites:
            libraryTab(title: "Favorites", section: .favorites) {
                GalleryScreen(vm: vm)
            }
        case .albums:
            libraryTab(
                title: isInAlbumsSubView ? "" : "Albums",
                section: .albums,
                showAlbumBackButton: vm.selectedAlbumId != nil
            ) {
                AlbumsScreen(vm: vm)
            }
        case .places:
            placesStack
        case .settings, .backup, .trash, .admin:
            settingsTabStack
        }
    }

    // MARK: - Places

    private var placesStack: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if vm.offlineBannerState != "online" {
                    offlineBanner
                }
                PlacesScreen(vm: vm)
            }
            .background(c.canvas)
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                leadingActivityToolbarItem
                trailingActionsToolbarItems(includeThemeQuickToggle: false)
            }
        }
    }

    // MARK: - Library Tab Wrapper (Native NavigationStack + .searchable)

    @ViewBuilder
    private func libraryTab<TabContent: View>(
        title: String,
        section: NavSection,
        showAlbumBackButton: Bool = false,
        @ViewBuilder content: () -> TabContent
    ) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                if vm.offlineBannerState != "online" {
                    offlineBanner
                }
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(c.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: searchTextBinding,
                // iPad: search sits in the navigation bar, keeping the header one row like the sidebar's
                placement: usesSidebar ? SearchFieldPlacement.toolbar : .navigationBarDrawer(displayMode: .automatic),
                prompt: "Search Piks…"
            ) {
                searchSuggestionsContent
            }
            .onSubmit(of: .search) {
                let trimmed = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 2 { vm.settings.recordRecentSearch(trimmed) }
            }
            .toolbar {
                if showAlbumBackButton {
                    albumBackToolbarItem
                } else {
                    leadingActivityToolbarItem
                }
                trailingActionsToolbarItems(includeThemeQuickToggle: false)
            }
            .toolbar(vm.selectedIds.isEmpty ? .visible : .hidden, for: .tabBar)
        }
    }

    // MARK: - Settings & Sub-Pages Tab (Settings, Auto Backup, Trash, Admin)

    private var settingsTabStack: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if vm.offlineBannerState != "online" {
                    offlineBanner
                }
                Group {
                    switch vm.section {
                    case .backup:
                        BackupSettingsScreen(vm: vm)
                    case .trash:
                        GalleryScreen(vm: vm)
                    case .admin where vm.user?.isAdmin == true:
                        AdminScreen(vm: vm)
                    default:
                        SettingsScreen(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(c.canvas)
            .navigationTitle(settingsSubpageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // In the iPad sidebar these pages are top-level, so they need no way back to Settings
                if !usesSidebar && (vm.section == .backup || vm.section == .trash || vm.section == .admin) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            PiksHaptics.tap()
                            vm.navigate(to: .settings)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.piks(14, weight: .semibold))
                                Text("Settings")
                                    .font(.piks(14, weight: .medium))
                            }
                        }
                    }
                } else {
                    leadingActivityToolbarItem
                }
                trailingActionsToolbarItems(includeThemeQuickToggle: vm.section == .settings)
            }
            .toolbar(vm.selectedIds.isEmpty ? .visible : .hidden, for: .tabBar)
        }
    }

    private var settingsSubpageTitle: String {
        switch vm.section {
        case .backup: return "Auto Backup"
        case .trash: return "Trash"
        case .admin: return "Administration"
        default: return "Settings"
        }
    }

    // MARK: - Native Toolbar Items (flat, no iOS 26 Liquid Glass capsule on logo/vault/upload)

    private var leadingActivityButton: some View {
        Button {
            if hasActiveBackgroundTask {
                showActivityPopover.toggle()
            } else {
                vm.navigate(to: .photos)
            }
        } label: {
            PiksShutterLogo(size: 24, animating: hasActiveBackgroundTask)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hasActiveBackgroundTask ? "Background activity" : "Piks home")
        .popover(isPresented: $showActivityPopover) {
            activityPopupContent
                .presentationCompactAdaptation(.popover)
        }
    }

    @ToolbarContentBuilder
    private var leadingActivityToolbarItem: some ToolbarContent {
        // On iPad the logo lives in the sidebar header instead of beside every page title
        if !usesSidebar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) {
                    leadingActivityButton
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    leadingActivityButton
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var albumBackToolbarItem: some ToolbarContent {
        let backBtn = Button {
            PiksHaptics.tap()
            vm.closeAlbumDetail()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.piks(14, weight: .semibold))
                Text("Albums")
                    .font(.piks(14, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(c.accent)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)

        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) {
                backBtn
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) {
                backBtn
            }
        }
    }

    @ViewBuilder
    private func trailingActionsRow(includeThemeQuickToggle: Bool) -> some View {
        HStack(spacing: 10) {
            if includeThemeQuickToggle {
                Button {
                    PiksHaptics.tap()
                    vm.toggleLightDarkTheme()
                } label: {
                    Image(systemName: c.isDark ? "moon.fill" : "sun.max.fill")
                        .font(.piks(15, weight: .semibold))
                        .foregroundStyle(c.accent)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.isDark ? "Switch to light mode" : "Switch to dark mode")
            }

            // Only show Unlock pill if Vault unexpectedly requires a passphrase (timer & unlocked pill retired)
            if vm.vault.status == .locked {
                Button {
                    PiksHaptics.tap()
                    vm.handleVaultAction()
                } label: {
                    HStack(spacing: 4) {
                        PiksIconVaultLocked(size: 16)
                        Text("Unlock")
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.warning)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(c.warningSoft)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(c.warning.opacity(0.35), lineWidth: 1))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unlock Vault")
            }

            // Live Downloads shortcut pill whenever downloads are in progress
            if vm.activeDownloadCount > 0 {
                Button {
                    PiksHaptics.tap()
                    vm.openDownloadsSheet()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.piks(18, weight: .semibold))
                        Text("\(vm.activeDownloadCount)")
                            .font(.piks(11.5, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(c.success)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Active downloads")
            }

            // Flat Upload button with non-wrapping live pending count (iPad uses the lower-right floating button)
            if !usesSidebar {
            Button {
                PiksHaptics.tap()
                vm.openUploadsSheet()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.piks(20, weight: .semibold))
                    if vm.pendingUploadCount > 0 {
                        Text("\(vm.pendingUploadCount)")
                            .font(.piks(11.5, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .foregroundStyle(c.accent)
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Upload")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// iPad: Upload as a floating button in the lower right of the detail pane on library pages.
    private var showsFloatingUpload: Bool {
        vm.selectedIds.isEmpty && vm.chatTarget == nil &&
            (vm.section == .photos || vm.section == .favorites || vm.section == .albums)
    }

    private var floatingUploadButton: some View {
        Button {
            PiksHaptics.tap()
            vm.openUploadsSheet()
        } label: {
            Label(
                vm.pendingUploadCount > 0 ? "Upload · \(vm.pendingUploadCount)" : "Upload",
                systemImage: "arrow.up"
            )
            .font(.piks(15, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Capsule().fill(c.accent))
            .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 24)
        .padding(.bottom, 24)
        .accessibilityLabel("Upload")
    }

    @ToolbarContentBuilder
    private func trailingActionsToolbarItems(includeThemeQuickToggle: Bool) -> some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarTrailing) {
                trailingActionsRow(includeThemeQuickToggle: includeThemeQuickToggle)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                trailingActionsRow(includeThemeQuickToggle: includeThemeQuickToggle)
            }
        }
    }

    // MARK: - Native Search Suggestions

    @ViewBuilder
    private var searchSuggestionsContent: some View {
        Section("Quick Filters") {
            Button {
                vm.applyQuickSearchFilter("photo")
            } label: {
                Label("Photos", systemImage: "photo")
            }
            Button {
                vm.applyQuickSearchFilter("video")
            } label: {
                Label("Videos", systemImage: "video")
            }
            Button {
                vm.applyQuickSearchFilter("favorite")
            } label: {
                Label("Favorites", systemImage: "heart")
            }
            Button {
                vm.applyQuickSearchFilter("encrypted")
            } label: {
                Label("Encrypted", systemImage: "lock.shield")
            }
        }

        if !vm.settings.recentSearches.isEmpty {
            Section {
                ForEach(vm.settings.recentSearches, id: \.self) { q in
                    HStack {
                        Button {
                            vm.setSearchQuery(q)
                        } label: {
                            Label(q, systemImage: "clock.arrow.circlepath")
                        }
                        Spacer()
                        Button {
                            vm.settings.removeRecentSearch(q)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(c.subtle)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("Recent Searches")
                    Spacer()
                    Button("Clear") { vm.settings.clearRecentSearches() }
                        .font(.caption)
                        .textCase(nil)
                }
            }
        }

        if !vm.topTags.isEmpty {
            Section("Top Tags") {
                ForEach(vm.topTags.prefix(8), id: \.self) { tag in
                    Button {
                        vm.setSearchQuery(tag)
                    } label: {
                        Label("#\(tag)", systemImage: "tag")
                    }
                }
            }
        }
    }

    // MARK: - Offline Banner & Background Activity Popover

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: vm.offlineBannerState == "offline" ? "wifi.slash" : "exclamationmark.icloud")
                .font(.piks(13, weight: .semibold))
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

    private var activityPopupContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Background Activity")
                .font(.piks(14, weight: .bold))
                .foregroundStyle(c.ink)

            if vm.pendingUploadCount > 0 {
                Button {
                    showActivityPopover = false
                    vm.openUploadsSheet()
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

            if vm.activeDownloadCount > 0 {
                Button {
                    showActivityPopover = false
                    vm.openDownloadsSheet()
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(c.success)
                            Text("\(vm.activeDownloadCount) download\(vm.activeDownloadCount == 1 ? "" : "s") (\(vm.overallDownloadProgressPct)%)")
                                .font(.piks(13, weight: .medium))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(c.muted)
                        }
                        ProgressView(value: Double(vm.overallDownloadProgressPct), total: 100)
                            .tint(c.success)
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
                        Text(fn).font(.piks(11.5)).foregroundStyle(c.muted).lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 260)
        .background(c.surface)
    }

    // MARK: - Vault Styling Helpers

    @ViewBuilder
    private var vaultStatusIcon: some View {
        switch vm.vault.status {
        case .unlocked:
            PiksIconVaultShield(active: true, size: 17)
        case .locked:
            PiksIconVaultLocked(size: 17)
        case .notSetup, .loading:
            PiksIconVaultShield(active: false, size: 17)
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
        case .unlocked: return "Vault unlocked (\(vaultCountdownText))"
        case .locked: return "Vault locked — tap to unlock"
        case .notSetup: return "Set up Encryption Vault"
        case .loading: return "Checking Vault"
        }
    }
}

/// Lightweight UIKit KVO observer attached inside any SwiftUI `ScrollView` to report
/// vertical scroll offset at 120fps on iOS 17+ for the animated shrink-on-scroll bottom tab bar.
struct PiksScrollBarObserver: UIViewRepresentable {
    let onOffsetChange: @MainActor (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOffsetChange: onOffsetChange)
    }

    func makeUIView(context: Context) -> UIView {
        let view = ObserverAnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onAttached = { [weak coordinator = context.coordinator] sv in
            coordinator?.attach(to: sv)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onOffsetChange = onOffsetChange
        if let anchor = uiView as? ObserverAnchorView {
            anchor.tryFindScrollView()
        }
    }

    final class ObserverAnchorView: UIView {
        var onAttached: ((UIScrollView) -> Void)?
        private weak var attachedScrollView: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            tryFindScrollView()
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            tryFindScrollView()
        }

        func tryFindScrollView() {
            guard attachedScrollView == nil else { return }
            var cur: UIView? = superview
            while let parent = cur {
                if let sv = parent as? UIScrollView {
                    attachedScrollView = sv
                    onAttached?(sv)
                    return
                }
                cur = parent.superview
            }
        }
    }

    final class Coordinator: NSObject {
        var onOffsetChange: @MainActor (CGFloat) -> Void
        private var observation: NSKeyValueObservation?
        private weak var scrollView: UIScrollView?

        init(onOffsetChange: @escaping @MainActor (CGFloat) -> Void) {
            self.onOffsetChange = onOffsetChange
        }

        deinit {
            observation?.invalidate()
        }

        func attach(to sv: UIScrollView) {
            guard scrollView !== sv else { return }
            observation?.invalidate()
            scrollView = sv
            observation = sv.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                let offsetY = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
                Task { @MainActor [weak self] in
                    self?.onOffsetChange(offsetY)
                }
            }
        }
    }
}
