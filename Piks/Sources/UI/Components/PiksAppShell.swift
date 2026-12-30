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
    @State private var showProfileMenu = false
    @State private var showSettingsModal = false
    @State private var showAdminModal = false
    @State private var showSignOutConfirm = false
    @State private var vaultCountdownText: String = "Unlocked"
    @State private var vaultNearExpiry = false

    private enum RootTab: Hashable {
        case photos
        case albums
        case library
        case search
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
        case .albums: return .albums
        case .library, .recent, .favorites, .places, .trash: return .library
        case .search: return .search
        case .settings, .backup, .admin: return .library
        }
    }

    private var isInAlbumsSubView: Bool {
        vm.selectedAlbumId != nil || vm.activeSmartAlbum != nil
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
                case .library:
                    vm.closeOnDeviceFolder()
                    vm.navigate(to: .library)
                case .search:
                    vm.navigate(to: .search)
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
        .sheet(isPresented: $showProfileMenu) {
            PiksProfileMenuSheet(
                vm: vm,
                onOpenUpload: {
                    showProfileMenu = false
                    vm.openUploadsSheet()
                },
                onOpenSettings: {
                    showProfileMenu = false
                    if usesSidebar {
                        vm.navigate(to: .settings)
                    } else {
                        showSettingsModal = true
                    }
                },
                onOpenAdmin: {
                    showProfileMenu = false
                    if usesSidebar {
                        vm.navigate(to: .admin)
                    } else {
                        showAdminModal = true
                    }
                },
                onRequestSignOut: {
                    showProfileMenu = false
                    showSignOutConfirm = true
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: vm.openSettingsNonce) { _, _ in
            if usesSidebar {
                vm.navigate(to: .settings)
            } else {
                showSettingsModal = true
            }
        }
        .sheet(isPresented: $showSettingsModal, onDismiss: {
            if vm.section == .settings || vm.section == .backup || vm.section == .admin {
                vm.navigate(to: .library)
            }
        }) {
            NavigationStack {
                Group {
                    if vm.section == .backup {
                        BackupSettingsScreen(vm: vm)
                    } else if vm.section == .admin && vm.user?.isAdmin == true {
                        AdminScreen(vm: vm)
                    } else {
                        SettingsScreen(vm: vm)
                    }
                }
                .navigationTitle(
                    vm.section == .backup ? "Auto Backup" :
                        (vm.section == .admin ? "Administration" : "Settings")
                )
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if vm.section == .backup || vm.section == .admin {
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
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showSettingsModal = false }
                            .fontWeight(.semibold)
                    }
                }
            }
            .tint(c.accent)
        }
        .sheet(isPresented: $showAdminModal) {
            NavigationStack {
                AdminScreen(vm: vm)
                    .navigationTitle("Administration")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAdminModal = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .tint(c.accent)
        }
        .alert("Sign out of Piks?", isPresented: $showSignOutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Sign out", role: .destructive) {
                Task { await vm.logout() }
            }
        } message: {
            Text("You will need to sign in again to access your encrypted library on this iPhone.")
        }
    }

    // MARK: - iPhone Native Liquid Glass Tab Bar Shell (Photos, Albums, Library + separated Search orb on iOS 26+)

    @ViewBuilder
    private var tabShell: some View {
        if #available(iOS 26.0, *) {
            TabView(selection: tabSelectionBinding) {
                Tab("Photos", systemImage: activeTab == .photos ? "photo.fill.on.rectangle.fill" : "photo.on.rectangle", value: RootTab.photos) {
                    libraryTab(title: "Photos", section: .photos) {
                        GalleryScreen(vm: vm)
                    }
                }

                Tab("Albums", systemImage: activeTab == .albums ? "rectangle.stack.fill" : "rectangle.stack", value: RootTab.albums) {
                    libraryTab(
                        title: isInAlbumsSubView ? "" : "Albums",
                        section: .albums,
                        showAlbumBackButton: vm.selectedAlbumId != nil
                    ) {
                        AlbumsScreen(vm: vm)
                    }
                }

                Tab("Library", systemImage: activeTab == .library ? "folder.fill" : "folder", value: RootTab.library) {
                    libraryTab(title: "Library", section: .library) {
                        LibraryScreen(vm: vm)
                    }
                }

                // Native iOS 26 detached Liquid Glass Search button on the right-most side
                Tab(value: RootTab.search, role: .search) {
                    searchTabStack
                } label: {
                    Label("Search", systemImage: "sparkle.magnifyingglass")
                }
            }
            .piksTabBarMinimizeOnScroll(enabled: vm.section != .places)
        } else {
            TabView(selection: tabSelectionBinding) {
                libraryTab(title: "Photos", section: .photos) {
                    GalleryScreen(vm: vm)
                }
                .tabItem {
                    Label("Photos", systemImage: activeTab == .photos ? "photo.fill.on.rectangle.fill" : "photo.on.rectangle")
                }
                .tag(RootTab.photos)

                libraryTab(
                    title: isInAlbumsSubView ? "" : "Albums",
                    section: .albums,
                    showAlbumBackButton: vm.selectedAlbumId != nil
                ) {
                    AlbumsScreen(vm: vm)
                }
                .tabItem {
                    Label("Albums", systemImage: activeTab == .albums ? "rectangle.stack.fill" : "rectangle.stack")
                }
                .tag(RootTab.albums)

                libraryTab(title: "Library", section: .library) {
                    LibraryScreen(vm: vm)
                }
                .tabItem {
                    Label("Library", systemImage: activeTab == .library ? "folder.fill" : "folder")
                }
                .tag(RootTab.library)

                searchTabStack
                    .tabItem {
                        Label("Search", systemImage: "sparkle.magnifyingglass")
                    }
                    .tag(RootTab.search)
            }
        }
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
                    Label("Library", systemImage: "folder")
                        .tag(NavSection.library)
                    Label("Search", systemImage: "sparkle.magnifyingglass")
                        .tag(NavSection.search)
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
        case .recent:
            libraryTab(title: "Recently Uploaded", section: .recent) {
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
        case .library:
            libraryTab(title: "Library", section: .library) {
                LibraryScreen(vm: vm)
            }
        case .places:
            placesStack
        case .search:
            searchTabStack
        case .settings, .backup, .trash, .admin:
            settingsTabStack
        }
    }

    // MARK: - Dedicated AI Search Tab

    private var searchTabStack: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if vm.offlineBannerState != "online" {
                    offlineBanner
                }
                SearchScreen(vm: vm)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(c.canvas)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: searchTextBinding,
                placement: usesSidebar ? SearchFieldPlacement.toolbar : .navigationBarDrawer(displayMode: .always),
                prompt: "Search photos, text, QR, or concepts…"
            )
            .onSubmit(of: .search) {
                let trimmed = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 2 { vm.settings.recordRecentSearch(trimmed) }
                vm.triggerImmediateSmartSearch()
            }
            .toolbar {
                leadingActivityToolbarItem
                trailingActionsToolbarItems(includeThemeQuickToggle: false)
            }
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

    // MARK: - Library Tab Wrapper (Clean NavigationStack — search lives on dedicated Search tab)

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

            // User Profile Photo button (replaces Upload button; opens Profile Menu sheet)
            if let u = vm.user {
                Button {
                    PiksHaptics.tap()
                    showProfileMenu = true
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        PiksAvatarView(
                            userId: u.id,
                            displayName: u.displayName,
                            hasAvatar: u.hasAvatar,
                            avatarVersion: u.avatarUpdatedAt,
                            prefetcher: vm.container.prefetcher,
                            size: 32
                        )
                        .clipShape(Circle())
                        .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))

                        if vm.pendingUploadCount > 0 {
                            Circle()
                                .fill(c.accent)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(c.surface, lineWidth: 1.5))
                        }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Account and Profile")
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

// MARK: - Profile Photo Menu Sheet (User Card, Segmented Photo/Video Storage Bar, Versions, Settings, Sign Out)

private struct PiksProfileMenuSheet: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    let onOpenUpload: () -> Void
    let onOpenSettings: () -> Void
    let onOpenAdmin: () -> Void
    let onRequestSignOut: () -> Void

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.51"
    }

    var body: some View {
        let user = vm.user
        let emailOrHandle = (user?.email?.isEmpty == false ? user?.email : nil) ?? "@\(user?.username ?? "")"
        let photoBytes = max(Int64(0), user?.photoBytes ?? 0)
        let videoBytes = max(Int64(0), user?.videoBytes ?? 0)
        let usedBytes = max(Int64(0), user?.usedBytes ?? 0)
        let quotaBytes = user?.quotaBytes ?? 0
        let denom = Double(quotaBytes > 0 ? quotaBytes : max(Int64(1), photoBytes + videoBytes, usedBytes))
        let photoFrac = min(1.0, max(0.0, Double(photoBytes) / denom))
        let videoFrac = min(max(0.0, 1.0 - photoFrac), max(0.0, Double(videoBytes) / denom))
        let serverVer = (user?.serverVersion?.isEmpty == false ? user?.serverVersion : nil) ?? appVersion

        ScrollView {
            VStack(spacing: 14) {
                // User Card + Segmented Storage Bar with Sanka accent gradient wash
                VStack(alignment: .leading, spacing: 12) {
                    if let u = user {
                        HStack(spacing: 12) {
                            PiksAvatarView(
                                userId: u.id,
                                displayName: u.displayName,
                                hasAvatar: u.hasAvatar,
                                avatarVersion: u.avatarUpdatedAt,
                                prefetcher: vm.container.prefetcher,
                                size: 50
                            )
                            .clipShape(Circle())
                            .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(u.displayName.isEmpty ? u.username : u.displayName)
                                    .font(.piks(.headline, weight: .bold))
                                    .foregroundStyle(c.ink)
                                    .lineLimit(1)
                                Text(emailOrHandle)
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                    }

                    // Segmented Storage Usage Bar (Photos vs Videos portions)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("Storage", systemImage: "internaldrive")
                                .font(.piks(.footnote, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Text(
                                quotaBytes > 0
                                    ? "\(FormatUtils.formatBytes(usedBytes)) / \(FormatUtils.formatBytes(quotaBytes))"
                                    : "\(FormatUtils.formatBytes(usedBytes)) · Unlimited"
                            )
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .monospacedDigit()
                        }

                        GeometryReader { geo in
                            let w = max(1, geo.size.width)
                            ZStack(alignment: .leading) {
                                Capsule().fill(c.border)
                                HStack(spacing: 0) {
                                    if photoFrac > 0 {
                                        Rectangle()
                                            .fill(c.accent)
                                            .frame(width: max(4, w * photoFrac))
                                    }
                                    if videoFrac > 0 {
                                        Rectangle()
                                            .fill(Color(hex: 0x8B5CF6))
                                            .frame(width: max(4, w * videoFrac))
                                    }
                                    Spacer(minLength: 0)
                                }
                                .clipShape(Capsule())
                            }
                        }
                        .frame(height: 8)

                        HStack {
                            HStack(spacing: 5) {
                                Circle().fill(c.accent).frame(width: 8, height: 8)
                                Text("Photos \(FormatUtils.formatBytes(photoBytes))")
                                    .font(.piks(.caption2))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            HStack(spacing: 5) {
                                Circle().fill(Color(hex: 0x8B5CF6)).frame(width: 8, height: 8)
                                Text("Videos \(FormatUtils.formatBytes(videoBytes))")
                                    .font(.piks(.caption2))
                                    .foregroundStyle(c.muted)
                            }
                        }
                    }
                    .padding(12)
                    .background(c.surfaceSubtle.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                }
                .padding(14)
                .background(
                    ZStack(alignment: .top) {
                        c.surfaceRaised
                        LinearGradient(
                            colors: [c.accent.opacity(c.isDark ? 0.18 : 0.11), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 70)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.border, lineWidth: 1))

                // Action Rows
                VStack(spacing: 0) {
                    Button {
                        PiksHaptics.tap()
                        onOpenUpload()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.piks(18, weight: .semibold))
                                .foregroundStyle(c.accent)
                            Text("Upload Photos & Videos")
                                .font(.piks(.subheadline, weight: .medium))
                                .foregroundStyle(c.ink)
                            Spacer()
                            if vm.pendingUploadCount > 0 {
                                Text("\(vm.pendingUploadCount) active")
                                    .font(.piks(.caption2, weight: .bold))
                                    .foregroundStyle(c.accentInk)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(c.accentSoft)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle().fill(c.border).frame(height: 1).padding(.leading, 14)

                    Button {
                        PiksHaptics.tap()
                        onOpenSettings()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "gearshape")
                                .font(.piks(18))
                                .foregroundStyle(c.muted)
                            Text("Settings")
                                .font(.piks(.subheadline, weight: .medium))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.subtle)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if user?.isAdmin == true {
                        Rectangle().fill(c.border).frame(height: 1).padding(.leading, 14)
                        Button {
                            PiksHaptics.tap()
                            onOpenAdmin()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.badge.shield.checkmark")
                                    .font(.piks(18))
                                    .foregroundStyle(c.muted)
                                Text("Administration")
                                    .font(.piks(.subheadline, weight: .medium))
                                    .foregroundStyle(c.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.piks(12, weight: .semibold))
                                    .foregroundStyle(c.subtle)
                            }
                            .padding(14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Rectangle().fill(c.border).frame(height: 1).padding(.leading, 14)

                    Button {
                        PiksHaptics.tap()
                        onRequestSignOut()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(.piks(18, weight: .semibold))
                                .foregroundStyle(c.danger)
                            Text("Sign out")
                                .font(.piks(.subheadline, weight: .semibold))
                                .foregroundStyle(c.danger)
                            Spacer()
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .background(c.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))

                Text("App v\(appVersion) · Server v\(serverVer)")
                    .font(.piks(.caption2))
                    .foregroundStyle(c.subtle)
                    .monospacedDigit()
                    .padding(.top, 2)
            }
            .padding(16)
        }
        .background(c.surface)
    }
}
