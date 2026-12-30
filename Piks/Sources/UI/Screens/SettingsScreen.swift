import SwiftUI
import PhotosUI
import PiksCore

/// Grouped Settings screen with focused modal bottom sheets matching Android's SettingsScreen 1:1.
public struct SettingsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var displayNameInput = ""
    @State private var customHexInput = ""
    @State private var avatarPickerItem: PhotosPickerItem? = nil

    // Focused modal sheets & dialogs
    @State private var showEditProfile = false
    @State private var showCustomAccent = false
    @State private var showCacheSheet = false
    @State private var showThumbCacheSheet = false
    @State private var showCloudPlansSheet = false
    @State private var cloudBillingYearly = false
    @State private var cloudCardsVisible = false
    @State private var showVaultSheet = false
    @State private var showAppLockSheet = false
    @State private var showSmartSearchSheet = false
    @State private var showRegroupPeopleOptions = false
    @State private var showFreeUpSpaceSheet = false
    @State private var showFolderStructureSheet = false
    @State private var confirmCleanup = false

    // Change password sheet
    @State private var showChangePassword = false
    @State private var currentPw = ""
    @State private var newPw = ""
    @State private var pwError: String? = nil

    // App Lock PIN sheet (setup, change with current PIN check, or disable with current PIN check)
    private enum PinSheetMode: Identifiable {
        case setup
        case change
        case disableVerify
        var id: Self { self }
    }
    @State private var pinSheetMode: PinSheetMode? = nil
    @State private var currentPin = ""
    @State private var newPin = ""
    @State private var confirmPin = ""
    @State private var pinError: String? = nil

    // In-app diagnostics & sign out
    @State private var showDiagnostics = false
    @State private var showSignOutConfirm = false
    @State private var showMessageNotifications = false
    @State private var showGridSheet = false
    /// Same width the photo grid gets, so column counts shown here match the grid.
    @State private var contentWidth: CGFloat = 0

    private var sanitizedUserFolder: String {
        let raw = (vm.user?.username ?? "user").lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._-")
        return String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }

    private var isCustomAccent: Bool {
        !PIKS_ACCENT_PRESETS.contains { $0.hex.caseInsensitiveCompare(vm.settings.accentColorHex) == .orderedSame }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                piksSettingsCard {
                    accountSectionContent
                        .padding(14)
                }

                if vm.user?.isAdmin == true {
                    libraryAndWorkspaceSection
                }
                appearanceSection
                notificationsSection
                backupAndStorageSection
                securityAndPrivacySection
                aboutSection
                signOutSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(
            LinearGradient(
                stops: [
                    .init(color: c.accent.opacity(c.isDark ? 0.14 : 0.09), location: 0.0),
                    .init(color: c.accent.opacity(0.025), location: 0.28),
                    .init(color: c.canvas, location: 0.55),
                    .init(color: c.canvas, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            contentWidth = width
        }
        .onAppear {
            displayNameInput = vm.user?.displayName ?? ""
            customHexInput = vm.settings.accentColorHex
            vm.refreshCacheStats()
            Task { await vm.scanLocalCleanup(clearSummary: false) }
            if vm.pendingOpenSmartSearchSheet {
                vm.pendingOpenSmartSearchSheet = false
                showSmartSearchSheet = true
            }
        }
        .onChange(of: avatarPickerItem) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self),
                   let img = MediaPrefetcher.decodeImage(from: data, maxPixelSize: 512),
                   let jpg = img.jpegData(compressionQuality: 0.85) {
                    await vm.uploadAvatar(jpegData: jpg)
                }
                avatarPickerItem = nil
            }
        }
        .sheet(isPresented: $showEditProfile) { editProfileSheet }
        .sheet(isPresented: $showCustomAccent) { customAccentSheet }
        .sheet(isPresented: $showCacheSheet) { mediaCacheSheet }
        .sheet(isPresented: $showThumbCacheSheet) { thumbCacheSheet }
        .sheet(isPresented: $showCloudPlansSheet) { cloudPlansSheet }
        .sheet(isPresented: $showVaultSheet) { vaultSettingsSheet }
        .sheet(isPresented: $showAppLockSheet) { appLockSettingsSheet }
        .sheet(isPresented: $showSmartSearchSheet) { smartSearchSettingsSheet }
        .sheet(isPresented: $showFreeUpSpaceSheet, onDismiss: {
            if vm.localCleanupProgress == nil {
                vm.localCleanupSummary = nil
            }
        }) { freeUpSpaceSheet }
        .sheet(isPresented: $showFolderStructureSheet) { folderStructureSheet }
        .sheet(isPresented: $showChangePassword) { changePasswordSheet }
        .sheet(item: $pinSheetMode) { mode in pinActionSheet(mode: mode) }
        .sheet(isPresented: $showDiagnostics) { diagnosticsSheet }
        .sheet(isPresented: $showGridSheet) { photoGridSheet }
        .sheet(isPresented: $showMessageNotifications) {
            MessageNotificationsSheet(vm: vm) { showMessageNotifications = false }
        }
        .alert("Sign Out?", isPresented: $showSignOutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                Task { await vm.logout() }
            }
        } message: {
            Text("Signing out locks your Vault and clears cached encrypted thumbnails from this iPhone.")
        }
    }

    // MARK: - 1. Account Section (Avatar + Cloud Storage Progress Bar)

    @ViewBuilder
    private var accountSectionContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let u = vm.user {
                HStack(spacing: 12) {
                    PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            ZStack {
                                PiksAvatarView(
                                    userId: u.id,
                                    displayName: u.displayName,
                                    hasAvatar: u.hasAvatar,
                                    avatarVersion: u.avatarUpdatedAt,
                                    prefetcher: vm.container.prefetcher,
                                    size: 50
                                )
                                if vm.uploadingAvatar {
                                    Circle()
                                        .fill(.black.opacity(0.45))
                                        .frame(width: 50, height: 50)
                                    ProgressView().tint(.white).scaleEffect(0.75)
                                }
                            }
                            Image(systemName: "camera")
                                .font(.piks(9.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                                .frame(width: 18, height: 18)
                                .background(c.surfaceRaised)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.uploadingAvatar)

                    Button {
                        PiksHaptics.tap()
                        displayNameInput = u.displayName
                        showEditProfile = true
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(u.displayName)
                                        .font(.piks(15.5, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                        .lineLimit(1)
                                    if u.isAdmin {
                                        statusBadge("ADMIN", fg: c.accentInk, bg: c.accentSoft)
                                    }
                                }
                                Text("@\(u.username)")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            Image(systemName: "pencil")
                                .font(.piks(14, weight: .medium))
                                .foregroundStyle(c.subtle)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                // Cloud Storage progress bar
                let quotaFraction: Double? = u.quotaBytes > 0
                    ? min(1.0, max(0.0, Double(u.usedBytes) / Double(u.quotaBytes)))
                    : nil

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        HStack(spacing: 6) {
                            PiksIconDriveStorage(size: 15)
                            Text("Cloud storage")
                                .font(.piks(12, weight: .medium))
                                .foregroundStyle(c.muted)
                        }
                        Spacer()
                        Text(
                            u.quotaBytes > 0
                                ? "\(FormatUtils.formatBytes(u.usedBytes)) / \(FormatUtils.formatBytes(u.quotaBytes))"
                                : "\(FormatUtils.formatBytes(u.usedBytes)) used"
                        )
                        .font(.piks(12, weight: .semibold))
                        .foregroundStyle(c.ink)
                    }
                    if let frac = quotaFraction {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 2).fill(c.border)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(frac > 0.9 ? c.danger : c.accent)
                                    .frame(width: geo.size.width * max(0.02, CGFloat(frac)))
                            }
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
    }

    // MARK: - 1b. Workspace Section (Admin only; Trash lives in Library)

    private var libraryAndWorkspaceSection: some View {
        piksSettingsCard(title: "WORKSPACE") {
            settingsNavRow(
                icon: "person.badge.shield.checkmark",
                title: "Administration",
                subtitle: "Users, quotas, storage & server policies"
            ) {
                vm.navigate(to: .admin)
            }
        }
    }

    // MARK: - 2. Appearance Section

    private var appearanceSection: some View {
        piksSettingsCard(title: "APPEARANCE") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Theme")
                        .font(.piks(14, weight: .medium))
                        .foregroundStyle(c.ink)
                    Spacer()
                    Picker("Theme", selection: Binding(
                        get: { vm.settings.themeMode },
                        set: { mode in
                            vm.settings.setThemeMode(mode)
                            Task { await vm.syncProfilePreferences() }
                        }
                    )) {
                        Text("System").tag(ThemeMode.system)
                        Text("Light").tag(ThemeMode.light)
                        Text("Dark").tag(ThemeMode.dark)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }

                // Single-line 8 presets + 9th eyedropper custom hex picker
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Accent")
                            .font(.piks(14, weight: .medium))
                            .foregroundStyle(c.ink)
                        Spacer()
                        if vm.settings.accentColorHex.caseInsensitiveCompare(SettingsStore.defaultAccentColorHex) != .orderedSame {
                            Button {
                                PiksHaptics.tap()
                                vm.resetAccentColor()
                                customHexInput = SettingsStore.defaultAccentColorHex
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.piks(11, weight: .semibold))
                                    Text("Reset")
                                        .font(.piks(11.5, weight: .medium))
                                }
                                .foregroundStyle(c.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 0) {
                        ForEach(PIKS_ACCENT_PRESETS) { preset in
                            let selected = vm.settings.accentColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            Button {
                                PiksHaptics.tick()
                                vm.settings.setAccentColorHex(preset.hex)
                                customHexInput = preset.hex
                                Task { await vm.syncProfilePreferences() }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(accentHex: preset.hex))
                                        .frame(width: 26, height: 26)
                                        .overlay(
                                            Circle().stroke(selected ? c.ink : Color.clear, lineWidth: 2)
                                        )
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.piks(11, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(preset.name)
                        }

                        Button {
                            PiksHaptics.tap()
                            customHexInput = vm.settings.accentColorHex
                            showCustomAccent = true
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(isCustomAccent ? c.accent : c.surfaceSubtle)
                                    .frame(width: 26, height: 26)
                                    .overlay(
                                        Circle().stroke(
                                            isCustomAccent ? c.ink : c.borderStrong,
                                            lineWidth: isCustomAccent ? 2 : 1
                                        )
                                    )
                                Image(systemName: "eyedropper")
                                    .font(.piks(11, weight: .semibold))
                                    .foregroundStyle(isCustomAccent ? .white : c.muted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Custom hex color")
                    }
                }
            }
            .padding(14)

            cardDivider

            settingsNavRow(
                icon: "square.grid.3x3",
                title: "Photo Grid",
                subtitle: gridSummary
            ) {
                showGridSheet = true
            }

            cardDivider

            HStack(spacing: 12) {
                iconBadge("map", tint: c.accent, bg: c.accentSoft)
                Text("Places Map")
                    .font(.piks(14, weight: .semibold))
                    .foregroundStyle(c.ink)
                Spacer()
                Picker("Places Map", selection: Binding(
                    get: { vm.settings.mapTheme },
                    set: { m in
                        vm.settings.setMapTheme(m)
                        Task { await vm.syncProfilePreferences() }
                    }
                )) {
                    Text("Match App").tag(ThemeMode.system)
                    Text("Light").tag(ThemeMode.light)
                    Text("Dark").tag(ThemeMode.dark)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var gridSummary: String {
        var parts = ["\(shownColumns(vm.settings.gridDensity.columns)) columns"]
        parts.append(vm.settings.gridAspect == .portrait ? "Portrait" : "Square")
        switch vm.settings.gridSpacing {
        case .none: parts.append("No gaps")
        case .tight: parts.append("Tight")
        case .normal: break
        case .wide: parts.append("Wide gaps")
        }
        if vm.settings.roundedGridCorners { parts.append("Rounded") }
        return parts.joined(separator: " · ")
    }

    /// Columns the photo grid really shows for a density at this screen width (more on iPad and in landscape).
    private func shownColumns(_ base: Int) -> Int {
        PiksAdaptiveGrid.columns(base: base, width: contentWidth)
    }

    private var photoGridSheet: some View {
        NavigationStack {
            Form {
                Section {
                    PhotoGridPreview(
                        columns: shownColumns(vm.settings.gridDensity.columns),
                        portrait: vm.settings.gridAspect == .portrait,
                        spacing: vm.settings.gridSpacing,
                        rounded: vm.settings.roundedGridCorners,
                        accent: c.accent
                    )
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Columns")
                        Picker("Columns", selection: Binding(
                            get: { vm.settings.gridDensity },
                            set: { d in
                                vm.settings.setGridDensity(d)
                                Task { await vm.syncProfilePreferences() }
                            }
                        )) {
                            Text("\(shownColumns(GridDensity.large.columns))").tag(GridDensity.large)
                            Text("\(shownColumns(GridDensity.comfortable.columns))").tag(GridDensity.comfortable)
                            Text("\(shownColumns(GridDensity.compact.columns))").tag(GridDensity.compact)
                            Text("\(shownColumns(GridDensity.condensed.columns))").tag(GridDensity.condensed)
                            Text("\(shownColumns(GridDensity.dense.columns))").tag(GridDensity.dense)
                            Text("\(shownColumns(GridDensity.ultra.columns))").tag(GridDensity.ultra)
                            Text("\(shownColumns(GridDensity.micro.columns))").tag(GridDensity.micro)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Album Columns")
                        Picker("Album Columns", selection: Binding(
                            get: { vm.settings.albumGridColumns },
                            set: { cols in
                                vm.settings.setAlbumGridColumns(cols)
                                Task { await vm.syncProfilePreferences() }
                            }
                        )) {
                            Text("\(shownColumns(1))").tag(1)
                            Text("\(shownColumns(2))").tag(2)
                            Text("\(shownColumns(3))").tag(3)
                            Text("\(shownColumns(4))").tag(4)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(.vertical, 2)

                    LabeledContent("Tile Shape") {
                        Picker("Tile Shape", selection: Binding(
                            get: { vm.settings.gridAspect },
                            set: { aspect in
                                vm.settings.setGridAspect(aspect)
                                Task { await vm.syncProfilePreferences() }
                            }
                        )) {
                            Text("Square").tag(GridAspect.square)
                            Text("Portrait").tag(GridAspect.portrait)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 200)
                    }

                    Picker("Spacing", selection: Binding(
                        get: { vm.settings.gridSpacing },
                        set: { sp in
                            vm.settings.setGridSpacing(sp)
                            Task { await vm.syncProfilePreferences() }
                        }
                    )) {
                        Text("None").tag(GridSpacing.none)
                        Text("Tight").tag(GridSpacing.tight)
                        Text("Normal").tag(GridSpacing.normal)
                        Text("Wide").tag(GridSpacing.wide)
                    }
                    .pickerStyle(.menu)

                    Toggle("Rounded Corners", isOn: Binding(
                        get: { vm.settings.roundedGridCorners },
                        set: { r in
                            vm.settings.setRoundedGridCorners(r)
                            Task { await vm.syncProfilePreferences() }
                        }
                    ))
                    .tint(c.accent)
                }
            }
            .font(.piks(14, weight: .medium))
            .scrollContentBackground(.hidden)
            .background(c.canvas)
            .navigationTitle("Photo Grid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showGridSheet = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }
    // MARK: - 3. Backup & Storage Section

    private var backupAndStorageSection: some View {
        let backupCfg = vm.settings.backupSettings
        let backupSubtitle: String = {
            if !backupCfg.autoBackupEnabled {
                return "Folders, Storage Saver & upload rules"
            }
            var parts = ["\(vm.backedUpCount) backed up"]
            if backupCfg.uploadQuality == .storageSaver { parts.append("Storage Saver") }
            if backupCfg.wifiOnly { parts.append("Wi-Fi") }
            return parts.joined(separator: " · ")
        }()

        let cleanupSubtitle: String = {
            if vm.scanningLocalCleanup { return "Scanning backed-up device media…" }
            if !vm.localCleanupScan.items.isEmpty {
                return "\(vm.localCleanupScan.items.count) backed-up items · \(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes)) reclaimable"
            }
            return "Remove local copies of already backed-up media"
        }()

        let maxBytes = Int64(vm.settings.maxCacheSizeMb) * 1024 * 1024
        let cacheSubtitle = vm.settings.maxCacheSizeMb == 0
            ? "Off"
            : "\(FormatUtils.formatBytes(vm.cacheStats.usedBytes)) used · \(FormatUtils.formatBytes(maxBytes)) max"

        let maxThumbBytes = Int64(vm.settings.maxThumbCacheSizeMb) * 1024 * 1024
        let thumbCacheSubtitle = vm.settings.maxThumbCacheSizeMb == 0
            ? "Off"
            : "\(FormatUtils.formatBytes(vm.cacheStats.thumbUsedBytes)) used · \(FormatUtils.formatBytes(maxThumbBytes)) max"

        return piksSettingsCard(title: "BACKUP & STORAGE") {
            settingsNavRow(
                icon: "icloud.and.arrow.up",
                title: "Background Auto-Backup",
                subtitle: backupSubtitle,
                badge: backupCfg.autoBackupEnabled ? ("ON", c.success, c.successSoft) : ("OFF", c.subtle, c.surfaceSubtle)
            ) {
                vm.navigate(to: .backup)
            }

            cardDivider

            settingsNavRow(
                icon: "externaldrive",
                title: "App Media Cache",
                subtitle: cacheSubtitle
            ) {
                vm.refreshCacheStats()
                showCacheSheet = true
            }

            cardDivider

            settingsNavRow(
                icon: "photo.stack",
                title: "Thumbnail Cache",
                subtitle: thumbCacheSubtitle
            ) {
                vm.refreshCacheStats()
                showThumbCacheSheet = true
            }
        }
    }

    // MARK: - 4. Security & Privacy Section

    private var securityAndPrivacySection: some View {
        let lockCfg = vm.settings.appLockSettings
        let canBio = vm.container.appLockManager.canUseBiometrics()

        let vaultBadge: (String, Color, Color)? = {
            switch vm.vault.status {
            case .unlocked: return ("UNLOCKED", c.success, c.successSoft)
            case .locked: return ("LOCKED", c.warning, c.warningSoft)
            case .notSetup: return ("OFF", c.subtle, c.surfaceSubtle)
            case .loading: return nil
            }
        }()

        let vaultSubtitle: String = {
            switch vm.vault.status {
            case .unlocked: return "Zero-knowledge AES-256-GCM active"
            case .locked: return "Tap to unlock or manage vault settings"
            case .notSetup: return "Set up zero-knowledge encryption"
            case .loading: return "Checking vault…"
            }
        }()

        let appLockSubtitle: String = {
            if !lockCfg.enabled { return "PIN & biometric unlock for App & Vault" }
            var parts = ["PIN"]
            if lockCfg.biometricEnabled && canBio { parts[0] += " & \(vm.container.appLockManager.biometryDisplayName())" }
            parts.append("Unlocks App & Vault")
            switch lockCfg.timeoutSeconds {
            case 0: parts.append("Immediate")
            case 30: parts.append("After 30s")
            case 60: parts.append("After 1m")
            default: parts.append("After 5m")
            }
            return parts.joined(separator: " · ")
        }()

        return piksSettingsCard(title: "SECURITY & PRIVACY") {
            settingsNavRow(
                icon: vm.vault.status == .locked ? "lock" : "shield",
                title: "Encryption Vault",
                subtitle: vaultSubtitle,
                badge: vaultBadge
            ) {
                if vm.vault.status == .notSetup {
                    vm.showVaultSetup = true
                } else {
                    showVaultSheet = true
                }
            }

            cardDivider

            settingsNavRow(
                icon: "iphone",
                title: "App & Vault Lock",
                subtitle: appLockSubtitle,
                badge: lockCfg.enabled ? ("ON", c.accentInk, c.accentSoft) : ("OFF", c.subtle, c.surfaceSubtle)
            ) {
                if !lockCfg.enabled {
                    currentPin = ""; newPin = ""; confirmPin = ""; pinError = nil
                    pinSheetMode = .setup
                } else {
                    showAppLockSheet = true
                }
            }

            cardDivider

            settingsNavRow(
                icon: "sparkles",
                title: "Smart Search & People",
                subtitle: smartSearchRowSubtitle,
                badge: smartSearchRowBadge
            ) {
                showSmartSearchSheet = true
            }

            cardDivider

            settingsNavRow(
                icon: "key",
                title: "Account Password",
                subtitle: "Change your sign-in password"
            ) {
                currentPw = ""; newPw = ""; pwError = nil
                showChangePassword = true
            }
        }
    }

    // MARK: - Notifications Section

    private var notificationsSection: some View {
        piksSettingsCard(title: "NOTIFICATIONS") {
            settingsNavRow(
                icon: "bell.badge",
                title: "Message Notifications",
                subtitle: vm.sseConnected ? "Live · instant while Piks is open" : "Shared album messages & replies",
                badge: vm.sseConnected ? ("LIVE", c.success, c.successSoft) : ("OFFLINE", c.warning, c.warningSoft)
            ) {
                showMessageNotifications = true
            }
        }
    }

    // MARK: - 5. About Section

    private var aboutSection: some View {
        piksSettingsCard(title: "ABOUT") {
            if PiksCoreInfo.isCloudServerURL(vm.serverUrl) || vm.user?.isAdmin == true {
                let defaultFreeBytes = vm.setupStatus?.effectiveFreeQuotaBytes ?? 1_073_741_824
                let effectiveGrantedBytes = resolvedAdminGrantedQuotaBytes(defaultFreeBytes: defaultFreeBytes)
                let currentTier = (vm.user?.subscriptionTier ?? "free").lowercased()
                let freeQuotaLabel = SetupStatusResponse.formatCompactQuota(
                    vm.user?.quotaBytes ?? defaultFreeBytes
                )
                let tierLabel: String = {
                    if vm.user?.isAdmin == true {
                        let adminCap = (vm.user?.quotaBytes ?? 0) > 0
                            ? SetupStatusResponse.formatCompactQuota(vm.user?.quotaBytes ?? 0)
                            : "Unlimited"
                        return "Admin · \(adminCap)"
                    }
                    switch currentTier {
                    case "starter": return "Starter · 50 GB"
                    case "plus": return "Plus · 100 GB"
                    case "pro": return "Pro · 250 GB"
                    case "proplus": return "Pro+ · 500 GB"
                    case "max": return "Max · 1 TB"
                    default:
                        if let granted = effectiveGrantedBytes {
                            let lbl = granted == 0 ? "Unlimited" : SetupStatusResponse.formatCompactQuota(granted)
                            return "Granted · \(lbl) free"
                        }
                        return "Free · \(freeQuotaLabel)"
                    }
                }()
                let planBadge: (String, Color, Color)? = {
                    if vm.user?.isAdmin == true { return ("ADMIN", c.accentInk, c.accentSoft) }
                    if effectiveGrantedBytes != nil && currentTier == "free" {
                        return ("GRANTED", c.success, c.successSoft)
                    }
                    return nil
                }()
                settingsNavRow(
                    icon: "icloud",
                    title: "Piks Cloud Plan",
                    subtitle: "\(tierLabel) · Upgrade or manage",
                    badge: planBadge
                ) {
                    showCloudPlansSheet = true
                    Task { await vm.billing.loadProducts() }
                }

                cardDivider
            }

            settingsNavRow(
                icon: "server.rack",
                title: "Server",
                subtitle: PiksCoreInfo.displayServerLabel(for: vm.serverUrl)
            ) {
                showFolderStructureSheet = true
            }

            cardDivider

            settingsNavRow(
                icon: "wand.and.stars",
                title: "Run Setup Wizard Again",
                subtitle: "Reconfigure Vault, App Lock & Auto-Backup"
            ) {
                vm.showInitialSetupWizard = true
            }

            cardDivider

            settingsNavRow(
                icon: "stethoscope",
                title: "Diagnostics",
                subtitle: "Recent app events you can copy or share"
            ) {
                showDiagnostics = true
            }
        }
    }

    // Sign Out sits in its own card so it is never tapped by accident
    private var signOutSection: some View {
        VStack(spacing: 10) {
            Button(role: .destructive) {
                PiksHaptics.tap()
                showSignOutConfirm = true
            } label: {
                Text("Sign Out")
                    .font(.piks(15, weight: .semibold))
                    .foregroundStyle(c.danger)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(c.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Text("Piks v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · @\(vm.user?.username ?? "")")
                .font(.piks(11.5))
                .foregroundStyle(c.subtle)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: - Sanka-Style Category Card Container (ONE top accent gradient wash per category card!)

    private var cardDivider: some View {
        Rectangle()
            .fill(c.border)
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func piksSettingsCard<Content: View>(
        title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.piks(11.5, weight: .bold))
                    .foregroundStyle(c.subtle)
                    .tracking(0.8)
                    .padding(.leading, 4)
            }
            ZStack(alignment: .top) {
                c.surface
                LinearGradient(
                    colors: [c.accent.opacity(c.isDark ? 0.14 : 0.085), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 64)
                VStack(spacing: 0) {
                    content()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))
        }
    }
    // MARK: - Reusable Row Helpers

    private func iconBadge(_ systemName: String, tint: Color, bg: Color) -> some View {
        Image(systemName: systemName)
            .font(.piks(15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func statusBadge(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.piks(11.5, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func settingsNavRow(
        icon: String,
        title: String,
        subtitle: String,
        badge: (String, Color, Color)? = nil,
        iconTint: Color? = nil,
        iconBg: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            PiksHaptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                iconBadge(icon, tint: iconTint ?? c.accent, bg: iconBg ?? c.accentSoft)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.piks(14, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let badge {
                    statusBadge(badge.0, fg: badge.1, bg: badge.2)
                }
                Image(systemName: "chevron.right")
                    .font(.piks(12, weight: .semibold))
                    .foregroundStyle(c.subtle)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Focused Modal Bottom Sheets

    private var editProfileSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                PiksCard {
                    Text("Display name")
                        .font(.piks(12, weight: .medium))
                        .foregroundStyle(c.muted)
                    PiksTextField("Display name", text: $displayNameInput, autocapitalization: .words)

                    if let u = vm.user {
                        HStack(spacing: 8) {
                            PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                                Text(vm.uploadingAvatar ? "Uploading…" : "Change Avatar")
                                    .font(.piks(13, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(c.surfaceSubtle)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.borderStrong, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            if u.hasAvatar {
                                PiksSecondaryButton(title: "Remove", danger: true) {
                                    Task {
                                        await vm.deleteAvatar()
                                        showEditProfile = false
                                    }
                                }
                            }
                        }
                    }

                    PiksPrimaryButton(
                        title: "Save Profile",
                        disabled: displayNameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        Task {
                            await vm.updateDisplayName(displayNameInput)
                            showEditProfile = false
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showEditProfile = false } }
            }
        }
        .presentationDetents([.medium])
    }

    private var customAccentSheet: some View {
        let validHex = SettingsStore.normalizeAccentHex(customHexInput)
        let preview = Color(accentHex: validHex ?? vm.settings.accentColorHex)
        return NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                PiksCard {
                    Text("Hex color")
                        .font(.piks(12, weight: .medium))
                        .foregroundStyle(c.muted)
                    HStack(spacing: 12) {
                        Circle()
                            .fill(preview)
                            .frame(width: 40, height: 40)
                            .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                        PiksTextField("#448AFF", text: $customHexInput)
                    }
                    PiksPrimaryButton(title: "Apply", disabled: validHex == nil) {
                        if let norm = validHex {
                            PiksHaptics.tap()
                            vm.settings.setAccentColorHex(norm)
                            customHexInput = norm
                            Task { await vm.syncProfilePreferences() }
                            showCustomAccent = false
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle("Custom Accent Color")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showCustomAccent = false } }
            }
        }
        .presentationDetents([.fraction(0.36), .medium])
    }

    private var mediaCacheSheet: some View {
        let maxBytes = Int64(vm.settings.maxCacheSizeMb) * 1024 * 1024
        let usageFrac = maxBytes > 0
            ? min(1.0, max(0.0, Double(vm.cacheStats.usedBytes) / Double(maxBytes)))
            : 0.0
        let presets: [(Int, String)] = [
            (0, "Off"),
            (256, "256M"),
            (512, "512M"),
            (1024, "1G"),
            (2048, "2G"),
            (5120, "5G"),
        ]

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Viewed photos & video chunks are cached locally so replays don't re-download or re-decrypt.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Used: \(FormatUtils.formatBytes(vm.cacheStats.usedBytes))")
                                .font(.piks(13, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Text(vm.settings.maxCacheSizeMb == 0 ? "Cache Off" : "Limit: \(FormatUtils.formatBytes(maxBytes))")
                                .font(.piks(12.5))
                                .foregroundStyle(c.subtle)
                        }
                        if vm.settings.maxCacheSizeMb > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(c.border)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(c.accent)
                                        .frame(width: geo.size.width * CGFloat(usageFrac))
                                }
                            }
                            .frame(height: 6)
                        }
                        if vm.cacheStats.vaultBytes > 0 {
                            Text("Includes \(FormatUtils.formatBytes(vm.cacheStats.vaultBytes)) decrypted Vault cache (wiped automatically when Vault locks).")
                                .font(.piks(12))
                                .foregroundStyle(c.subtle)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Maximum cache size")
                            .font(.piks(12, weight: .medium))
                            .foregroundStyle(c.muted)
                        PiksSegmentedBar(
                            options: presets,
                            selected: vm.settings.maxCacheSizeMb
                        ) { sizeMb in
                            vm.setMaxCacheSizeMb(sizeMb)
                        }
                    }

                    PiksSecondaryButton(
                        title: "Clear Cache (\(FormatUtils.formatBytes(vm.cacheStats.usedBytes)))",
                        icon: "trash"
                    ) {
                        PiksHaptics.tap()
                        vm.clearMediaCache()
                    }
                    .disabled(vm.cacheStats.usedBytes == 0)
                    .opacity(vm.cacheStats.usedBytes == 0 ? 0.5 : 1)
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("App Media Cache")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showCacheSheet = false } }
            }
        }
        .presentationDetents([.medium])
    }

    private var thumbCacheSheet: some View {
        let maxThumbBytes = Int64(vm.settings.maxThumbCacheSizeMb) * 1024 * 1024
        let usageFrac = maxThumbBytes > 0
            ? min(1.0, max(0.0, Double(vm.cacheStats.thumbUsedBytes) / Double(maxThumbBytes)))
            : 0.0
        let presets: [(Int, String)] = [
            (0, "Off"),
            (50, "50M"),
            (100, "100M"),
            (250, "250M"),
            (500, "500M"),
            (1024, "1G"),
        ]

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Dedicated cache for gallery thumbnails so streaming videos or full-size photos never evict them. Encrypted thumbnails stay cached as ciphertext across Vault locks and decrypt instantly on unlock.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Used: \(FormatUtils.formatBytes(vm.cacheStats.thumbUsedBytes))")
                                .font(.piks(13, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Text(vm.settings.maxThumbCacheSizeMb == 0 ? "Cache Off" : "Limit: \(FormatUtils.formatBytes(maxThumbBytes))")
                                .font(.piks(12.5))
                                .foregroundStyle(c.subtle)
                        }
                        if vm.settings.maxThumbCacheSizeMb > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(c.border)
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(c.accent)
                                        .frame(width: geo.size.width * CGFloat(usageFrac))
                                }
                            }
                            .frame(height: 6)
                        }
                        if vm.cacheStats.thumbCipherBytes > 0 {
                            Text("Includes \(FormatUtils.formatBytes(vm.cacheStats.thumbCipherBytes)) encrypted thumbnail ciphertext (safe while Vault is locked).")
                                .font(.piks(12))
                                .foregroundStyle(c.subtle)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Maximum thumbnail cache size")
                            .font(.piks(12, weight: .medium))
                            .foregroundStyle(c.muted)
                        PiksSegmentedBar(
                            options: presets,
                            selected: vm.settings.maxThumbCacheSizeMb
                        ) { sizeMb in
                            vm.setMaxThumbCacheSizeMb(sizeMb)
                        }
                    }

                    PiksSecondaryButton(
                        title: "Clear Thumbnail Cache (\(FormatUtils.formatBytes(vm.cacheStats.thumbUsedBytes)))",
                        icon: "trash"
                    ) {
                        PiksHaptics.tap()
                        vm.clearThumbCache()
                    }
                    .disabled(vm.cacheStats.thumbUsedBytes == 0)
                    .opacity(vm.cacheStats.thumbUsedBytes == 0 ? 0.5 : 1)
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("Thumbnail Cache")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showThumbCacheSheet = false } }
            }
        }
        .presentationDetents([.medium])
    }

    /// Detects admin-granted free storage either from explicit `adminGrantedQuotaBytes`
    /// or (for existing accounts granted before server v0.1.45) when a non-admin free user has
    /// Unlimited (`0`) or a quota larger than the default free tier.
    private func resolvedAdminGrantedQuotaBytes(defaultFreeBytes: Int64) -> Int64? {
        guard let u = vm.user, !u.isAdmin else { return nil }
        if let explicit = u.adminGrantedQuotaBytes {
            return explicit
        }
        let tier = u.subscriptionTier.lowercased()
        if tier == "free" && (u.quotaBytes == 0 || (defaultFreeBytes > 0 && u.quotaBytes > defaultFreeBytes)) {
            return u.quotaBytes
        }
        return nil
    }

    private var cloudPlansSheet: some View {
        let currentTier = (vm.user?.subscriptionTier ?? "free").lowercased()
        let isAdmin = vm.user?.isAdmin == true
        let defaultFreeBytes = vm.setupStatus?.effectiveFreeQuotaBytes ?? 1_073_741_824
        let effectiveGrantedBytes = resolvedAdminGrantedQuotaBytes(defaultFreeBytes: defaultFreeBytes)
        let freeQuotaLabel = SetupStatusResponse.formatCompactQuota(defaultFreeBytes)
        let paidTiers: [(id: String, name: String, storage: String, tagline: String, fallbackMonthly: String, fallbackYearly: String, recommended: Bool, icon: String, accentHex: UInt32)] = [
            ("starter", "Starter", "50 GB", "Everyday backup for your favorite moments", "$1.99", "$19.90", false, "cloud.fill", 0x0E7490),
            ("plus", "Plus", "100 GB", "For growing personal photo libraries", "$2.99", "$29.90", false, "icloud.and.arrow.up.fill", 0x2979FF),
            ("pro", "Pro", "250 GB", "Best value for photos & videos", "$5.49", "$54.90", true, "sparkles", 0x6366F1),
            ("proplus", "Pro+", "500 GB", "For heavy photo & 4K video libraries", "$7.99", "$79.90", false, "bolt.shield.fill", 0x059669),
            ("max", "Max", "1 TB", "Massive encrypted archive for everything", "$10.99", "$109.90", false, "crown.fill", 0xF59E0B),
        ]

        return NavigationStack {
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // Animated Piks Cloud Hero Illustration
                        PiksCloudPlansHeroGraphic()

                        Text("All Piks Cloud plans include zero-knowledge AES-256-GCM encryption, shared albums, and access on iOS, Android & Web.")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)

                        // Billing cadence toggle
                        PiksSegmentedBar(
                            options: [(false, "Monthly"), (true, "Yearly · 2 mos free")],
                            selected: cloudBillingYearly
                        ) { yearly in
                            PiksHaptics.tap()
                            withAnimation(.snappy(duration: 0.25)) {
                                cloudBillingYearly = yearly
                            }
                        }

                        // Admin account banner card
                        if isAdmin {
                            let adminCap = (vm.user?.quotaBytes ?? 0) > 0
                                ? SetupStatusResponse.formatCompactQuota(vm.user?.quotaBytes ?? 0)
                                : "Unlimited Storage"
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Admin · \(adminCap)")
                                        .font(.piks(15, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Spacer()
                                    statusBadge("ADMIN", fg: c.accentInk, bg: c.accentSoft)
                                }
                                Text("Administrator account — full cloud storage managed directly by your server.")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(c.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(c.accent, lineWidth: 1.5)
                            )
                        } else if let granted = effectiveGrantedBytes {
                            let grantLabel = granted == 0 ? "Unlimited" : SetupStatusResponse.formatCompactQuota(granted)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Free Grant · \(grantLabel)")
                                        .font(.piks(15, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Spacer()
                                    statusBadge("GRANTED", fg: c.success, bg: c.successSoft)
                                }
                                Text(
                                    granted == 0
                                        ? "You were granted unlimited storage for free. You can still upgrade to a paid plan anytime."
                                        : "You were granted \(grantLabel) for free. You can still upgrade to a paid plan anytime."
                                )
                                .font(.piks(12.5))
                                .foregroundStyle(c.muted)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(c.successSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(c.success.opacity(0.45), lineWidth: 1.5)
                            )
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Free · \(freeQuotaLabel)")
                                        .font(.piks(14, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Spacer()
                                    if currentTier == "free" {
                                        Text("CURRENT")
                                            .font(.piks(11.5, weight: .bold))
                                            .foregroundStyle(c.accent)
                                    }
                                }
                                Text("$0 · Included with Piks Cloud sign-up")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(currentTier == "free" ? c.accentSoft : c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(currentTier == "free" ? c.accent : c.border, lineWidth: currentTier == "free" ? 1.5 : 1)
                            )
                        }

                        // Paid StoreKit 2 subscription tiers with staggered entrance + tier icons + smooth price transition
                        ForEach(Array(paidTiers.enumerated()), id: \.element.id) { idx, tier in
                            let isCurrent = !isAdmin && currentTier == tier.id
                            let tierTint = Color(hex: tier.accentHex)
                            let pid = PiksCloudProductID.productId(tier: tier.id, yearly: cloudBillingYearly)
                            let storeProduct = pid.flatMap { vm.billing.product(for: $0) }
                            let priceText: String = {
                                if let p = storeProduct {
                                    return "\(p.displayPrice) / \(cloudBillingYearly ? "yr" : "mo")"
                                }
                                return "\(cloudBillingYearly ? tier.fallbackYearly : tier.fallbackMonthly) / \(cloudBillingYearly ? "yr" : "mo")"
                            }()
                            let isThisPurchasing = vm.billing.isPurchasing && vm.billing.purchasingProductId == pid?.rawValue

                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 11) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(
                                                LinearGradient(
                                                    colors: [tierTint.opacity(0.95), tierTint.opacity(0.68)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 38, height: 38)
                                        Image(systemName: tier.icon)
                                            .font(.piks(16, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("\(tier.name) · \(tier.storage)")
                                                .font(.piks(15, weight: .bold))
                                                .foregroundStyle(c.ink)
                                            if tier.recommended && !isCurrent {
                                                Text("BEST VALUE")
                                                    .font(.piks(10.5, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(tierTint)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text(tier.tagline)
                                            .font(.piks(12))
                                            .foregroundStyle(c.muted)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 4)
                                    if isCurrent {
                                        statusBadge("CURRENT", fg: c.accentInk, bg: c.accentSoft)
                                    } else {
                                        Text(priceText)
                                            .font(.piks(14, weight: .bold))
                                            .foregroundStyle(c.ink)
                                            .contentTransition(.numericText())
                                    }
                                }

                                if !isCurrent {
                                    PiksPrimaryButton(
                                        title: isThisPurchasing ? "Processing…" : "Subscribe · \(priceText)",
                                        loading: isThisPurchasing,
                                        disabled: vm.billing.isPurchasing
                                    ) {
                                        PiksHaptics.tap()
                                        Task {
                                            await vm.purchaseCloudPlan(tier: tier.id, yearly: cloudBillingYearly)
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isCurrent ? c.accentSoft : c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(
                                        isCurrent ? c.accent : (tier.recommended ? tierTint.opacity(0.75) : c.border),
                                        lineWidth: (isCurrent || tier.recommended) ? 1.5 : 1
                                    )
                            )
                            .opacity(cloudCardsVisible ? 1 : 0)
                            .offset(y: cloudCardsVisible ? 0 : 12)
                            .animation(
                                .spring(response: 0.42, dampingFraction: 0.82).delay(Double(idx) * 0.045),
                                value: cloudCardsVisible
                            )
                        }

                        if vm.billing.isLoadingProducts {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Loading App Store prices…")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                        }

                        if let err = vm.billing.lastError, !err.isEmpty {
                            Text(err)
                                .font(.piks(12.5, weight: .medium))
                                .foregroundStyle(c.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(c.dangerSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        HStack(spacing: 10) {
                            PiksSecondaryButton(
                                title: "Restore Purchases",
                                icon: "arrow.clockwise"
                            ) {
                                PiksHaptics.tap()
                                Task { await vm.restoreCloudPurchases() }
                            }
                            .disabled(vm.billing.isPurchasing)

                            PiksSecondaryButton(
                                title: "Manage",
                                icon: "creditcard"
                            ) {
                                PiksHaptics.tap()
                                Task { await vm.billing.openManageSubscriptions() }
                            }
                        }

                        Text("Subscriptions automatically renew unless canceled at least 24 hours before the end of the current period. Manage or cancel anytime in your Apple Account Settings.")
                            .font(.piks(11.5))
                            .foregroundStyle(c.subtle)
                            .padding(.top, 2)
                    }
                    .padding(20)
                }
                .background(c.surface)

                // Animated Thank You Celebration Dialog overlay right inside the sheet (avoids iOS dual-sheet conflict!)
                if let info = vm.recentSubscriptionThankYou {
                    PiksSubscriptionThankYouOverlay(info: info) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            vm.recentSubscriptionThankYou = nil
                            showCloudPlansSheet = false
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .zIndex(20)
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.8), value: vm.recentSubscriptionThankYou?.id)
            .navigationTitle("Piks Cloud Plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        vm.recentSubscriptionThankYou = nil
                        showCloudPlansSheet = false
                    }
                }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            cloudCardsVisible = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                cloudCardsVisible = true
            }
            if vm.billing.productsById.isEmpty {
                Task { await vm.billing.loadProducts() }
            }
        }
        .onDisappear {
            cloudCardsVisible = false
        }
    }

    private var vaultSettingsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        if vm.vault.status == .locked {
                            PiksIconVaultLocked(size: 22)
                        } else {
                            PiksIconVaultShield(active: vm.vault.isUnlocked(), size: 22)
                        }
                        Text(vaultBadgeText)
                            .font(.piks(14, weight: .semibold))
                            .foregroundStyle(vm.vault.isUnlocked() ? c.success : c.warning)
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        if vm.vault.status == .locked {
                            PiksPrimaryButton(title: "Unlock Vault", icon: "lock.open.fill") {
                                showVaultSheet = false
                                vm.showVaultUnlock = true
                            }
                        } else if vm.vault.status == .unlocked {
                            PiksSecondaryButton(title: "Lock Now", icon: "lock.fill") {
                                vm.lockVault()
                                showVaultSheet = false
                            }
                            if !(vm.user?.authKeyVersion == 1 && (vm.user?.hasPassword ?? true)) {
                                PiksSecondaryButton(title: "Change Passphrase", icon: "key.horizontal") {
                                    showVaultSheet = false
                                    vm.showRotatePassphrase = true
                                }
                            }
                        }
                    }

                    if vm.vault.status == .unlocked && vm.user?.authKeyVersion == 1 && (vm.user?.hasPassword ?? true) {
                        Text("Your Vault key is automatically synced with your account password.")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }

                    Rectangle().fill(c.border).frame(height: 1)

                    if vm.user?.requireEncryption ?? true {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("End-to-End Encryption").font(.piks(13.5, weight: .medium)).foregroundStyle(c.ink)
                                Text("Always on for all uploads (managed by server admin)")
                                    .font(.piks(11.5)).foregroundStyle(c.subtle)
                            }
                            Spacer()
                            Text("Enforced")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.success)
                        }
                    } else {
                        Toggle(isOn: Binding(
                            get: { vm.user?.encryptByDefault ?? false },
                            set: { v in Task { await vm.updateEncryptByDefault(v) } }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Encrypt uploads by default").font(.piks(13.5, weight: .medium)).foregroundStyle(c.ink)
                                Text("Use PIKS1 encryption for manual uploads").font(.piks(11.5)).foregroundStyle(c.subtle)
                            }
                        }
                        .tint(c.accent)
                    }

                    Rectangle().fill(c.border).frame(height: 1)

                    Text("Vault unlock is unified with App & Vault Lock. Enable PIN or \(vm.container.appLockManager.biometryDisplayName()) under App & Vault Lock to protect both Piks and your encrypted media.")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("Zero-Knowledge Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showVaultSheet = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var appLockSettingsSheet: some View {
        let lockCfg = vm.settings.appLockSettings
        let canBio = vm.container.appLockManager.canUseBiometrics()
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("One unlock secures both Piks and your zero-knowledge Encryption Vault.")
                        .font(.piks(12.5))
                        .foregroundStyle(c.muted)

                    Toggle(isOn: Binding(
                        get: { lockCfg.biometricEnabled && canBio },
                        set: { v in vm.settings.updateAppLockSettings { $0.biometricEnabled = v } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Unlock with \(vm.container.appLockManager.biometryDisplayName())")
                                .font(.piks(13.5, weight: .medium)).foregroundStyle(c.ink)
                            Text(canBio ? "Face ID or Touch ID unlock for App & Vault" : "No biometrics enrolled on device")
                                .font(.piks(11.5)).foregroundStyle(c.subtle)
                        }
                    }
                    .disabled(!canBio)
                    .tint(c.accent)

                    Rectangle().fill(c.border).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lock after leaving app").font(.piks(12, weight: .medium)).foregroundStyle(c.muted)
                        PiksSegmentedBar(
                            options: [(0, "Now"), (30, "30s"), (60, "1m"), (300, "5m")],
                            selected: lockCfg.timeoutSeconds
                        ) { sec in
                            vm.settings.updateAppLockSettings { $0.timeoutSeconds = sec }
                        }
                    }

                    HStack(spacing: 8) {
                        PiksSecondaryButton(title: "Change PIN", icon: "number.square") {
                            showAppLockSheet = false
                            currentPin = ""; newPin = ""; confirmPin = ""; pinError = nil
                            pinSheetMode = vm.container.appLockManager.hasPin() ? .change : .setup
                        }
                        PiksSecondaryButton(title: "Lock Now", icon: "lock.fill") {
                            showAppLockSheet = false
                            vm.lockAppNow()
                        }
                    }

                    PiksPrimaryButton(title: "Disable App Lock", danger: true) {
                        showAppLockSheet = false
                        currentPin = ""; newPin = ""; confirmPin = ""; pinError = nil
                        if vm.container.appLockManager.hasPin() {
                            pinSheetMode = .disableVerify
                        } else {
                            vm.settings.updateAppLockSettings {
                                $0.enabled = false
                                $0.linkVaultUnlock = false
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("App & Vault Lock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showAppLockSheet = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var smartSearchRowSubtitle: String {
        let ss = vm.container.smartSearch
        if !vm.settings.smartSearchEnabled {
            return "Opt-in on-device AI & text search (uncensored)"
        }
        switch ss.modelState {
        case .downloading(let progress, _):
            return "Downloading model · \(Int((progress * 100).rounded()))%"
        case .compiling:
            return "Optimizing model for Neural Engine…"
        case .ready:
            if ss.indexingActive {
                return "Indexing items (\(ss.indexingCompleted)/\(ss.indexingTotal))…"
            }
            let sizeStr = FormatUtils.formatBytes(ss.indexSizeBytes)
            return "Ready · \(ss.indexedCount) items · \(sizeStr) index"
        case .failed(let msg):
            return msg
        case .notDownloaded:
            return "Model not downloaded yet (~110 MB)"
        }
    }

    private var smartSearchRowBadge: (String, Color, Color) {
        if !vm.settings.smartSearchEnabled {
            return ("OFF", c.subtle, c.surfaceSubtle)
        }
        switch vm.container.smartSearch.modelState {
        case .ready: return ("ON", c.success, c.successSoft)
        case .downloading(let p, _): return ("\(Int((p * 100).rounded()))%", c.accentInk, c.accentSoft)
        case .compiling: return ("SETUP", c.accentInk, c.accentSoft)
        case .failed: return ("WAIT", c.warning, c.warningSoft)
        case .notDownloaded: return ("GET", c.accentInk, c.accentSoft)
        }
    }

    private var smartSearchSettingsSheet: some View {
        let ss = vm.container.smartSearch
        let diskBytes = ss.modelDiskUsageBytes()
        let indexBytes = ss.indexSizeBytes
        let capMb = vm.settings.maxSearchIndexSizeMb
        let maxIndexBytes = Int64(capMb) * 1024 * 1024
        let indexFrac: Double? = maxIndexBytes > 0
            ? min(1.0, max(0.0, Double(indexBytes) / Double(maxIndexBytes)))
            : nil
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Search your photos and videos by objects, scenes, or text inside them. Everything runs privately on your device.")
                        .font(.piks(12.5))
                        .foregroundStyle(c.muted)

                    Toggle(isOn: Binding(
                        get: { vm.settings.smartSearchEnabled },
                        set: { v in vm.toggleSmartSearch(v) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Smart Private Search")
                                .font(.piks(14, weight: .semibold)).foregroundStyle(c.ink)
                            Text("Private on-device search for photos & videos")
                                .font(.piks(11.5)).foregroundStyle(c.subtle)
                        }
                    }
                    .tint(c.accent)

                    Rectangle().fill(c.border).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Search Model")
                                .font(.piks(13, weight: .semibold)).foregroundStyle(c.ink)
                            Spacer()
                            switch ss.modelState {
                            case .ready:
                                statusBadge("READY", fg: c.success, bg: c.successSoft)
                            case .downloading(let p, _):
                                statusBadge("\(Int((p * 100).rounded()))%", fg: c.accentInk, bg: c.accentSoft)
                            case .compiling:
                                statusBadge("PREPARING", fg: c.accentInk, bg: c.accentSoft)
                            case .failed:
                                statusBadge("PAUSED", fg: c.warning, bg: c.warningSoft)
                            case .notDownloaded:
                                statusBadge("NOT INSTALLED", fg: c.subtle, bg: c.surfaceSubtle)
                            }
                        }

                        switch ss.modelState {
                        case .downloading(let p, let stage):
                            ProgressView(value: p).tint(c.accent)
                            Text(stage).font(.piks(11.5)).foregroundStyle(c.muted)
                        case .compiling:
                            ProgressView().tint(c.accent)
                            Text("Preparing search model on your iPhone…")
                                .font(.piks(11.5)).foregroundStyle(c.muted)
                        case .ready:
                            Text("Ready · \(ss.indexedCount) items indexed (\(FormatUtils.formatBytes(diskBytes)))")
                                .font(.piks(11.5)).foregroundStyle(c.muted)
                        case .failed(let msg):
                            Text(msg).font(.piks(11.5)).foregroundStyle(c.warning)
                            PiksSecondaryButton(title: "Download Now", icon: "arrow.down.circle") {
                                vm.downloadSmartSearchModel(forceOnCellular: true)
                            }
                        case .notDownloaded:
                            Text("One-time download (~110 MB) stored locally on your iPhone.")
                                .font(.piks(11.5)).foregroundStyle(c.muted)
                            PiksPrimaryButton(title: "Download Search Model (~110 MB)", icon: "arrow.down.circle.fill") {
                                if !vm.settings.smartSearchEnabled {
                                    vm.settings.setSmartSearchEnabled(true)
                                }
                                vm.downloadSmartSearchModel(forceOnCellular: true)
                            }
                        }

                        if let err = ss.lastError, !err.isEmpty {
                            Text(err)
                                .font(.piks(11.5))
                                .foregroundStyle(c.warning)
                        }
                    }

                    // Local Search Index Storage Size & Configurable Cap
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Search Index Limit")
                                .font(.piks(13, weight: .semibold)).foregroundStyle(c.ink)
                            Spacer()
                            Text(
                                maxIndexBytes > 0
                                    ? "\(FormatUtils.formatBytes(indexBytes)) / \(FormatUtils.formatBytes(maxIndexBytes))"
                                    : "\(FormatUtils.formatBytes(indexBytes)) · Unlimited"
                            )
                            .font(.piks(12, weight: .semibold))
                            .foregroundStyle(c.ink)
                        }
                        if let frac = indexFrac {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(c.border)
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(frac > 0.9 ? c.warning : c.accent)
                                        .frame(width: geo.size.width * max(0.02, CGFloat(frac)))
                                }
                            }
                            .frame(height: 4)
                        }

                        PiksSegmentedBar(
                            options: [
                                (10, "10 MB"),
                                (25, "25 MB"),
                                (50, "50 MB"),
                                (100, "100 MB"),
                                (0, "Unlimited"),
                            ],
                            selected: capMb
                        ) { nextMb in
                            vm.setMaxSearchIndexSizeMb(nextMb)
                        }
                    }

                    if ss.indexingActive {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(ss.indexingCompleted), total: Double(max(1, ss.indexingTotal)))
                                .tint(c.accent)
                            Text("Indexing on device: \(ss.indexingCompleted) / \(ss.indexingTotal) items")
                                .font(.piks(11.5)).foregroundStyle(c.muted)
                        }
                    } else if vm.settings.smartSearchEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                PiksSecondaryButton(title: "Index New Items", icon: "sparkles") {
                                    vm.indexSmartSearchNow()
                                }
                                if ss.indexedCount > 0 {
                                    PiksSecondaryButton(title: "Full Rescan", icon: "arrow.clockwise") {
                                        vm.rebuildSmartSearchIndex()
                                    }
                                }
                            }
                            Text("Index New Items scans only new photos & videos. Full Rescan re-indexes your entire library.")
                                .font(.piks(11.5))
                                .foregroundStyle(c.subtle)
                        }
                    }

                    Rectangle().fill(c.border).frame(height: 1)

                    // People & Face Grouping layman-friendly controls
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "person.2.crop.square.stack")
                                .font(.piks(14, weight: .semibold))
                                .foregroundStyle(c.accent)
                            Text("People & Face Grouping")
                                .font(.piks(14, weight: .bold))
                                .foregroundStyle(c.ink)
                        }

                        Text("Choose how strict face matching should be. Named people and cover photos sync end-to-end encrypted with your account.")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)

                        PiksSegmentedBar(
                            options: FaceGroupingStrictness.allCases.map { ($0, $0.label) },
                            selected: vm.settings.faceGroupingStrictness
                        ) { next in
                            PiksHaptics.tick()
                            vm.settings.setFaceGroupingStrictness(next)
                        }

                        Text(vm.settings.faceGroupingStrictness.summary)
                            .font(.piks(11.5))
                            .foregroundStyle(c.subtle)

                        Toggle(isOn: Binding(
                            get: { vm.settings.faceMatchAccessories },
                            set: { v in vm.settings.setFaceMatchAccessories(v) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Match faces wearing masks or glasses")
                                    .font(.piks(13.5, weight: .medium))
                                    .foregroundStyle(c.ink)
                                Text("Off by default to avoid mixing different people. Turn on if one person wears masks or sunglasses.")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.subtle)
                            }
                        }
                        .tint(c.accent)

                        PiksSecondaryButton(
                            title: vm.container.faceClustering.scanning ? "Re-grouping People…" : "Re-group People",
                            icon: "arrow.triangle.2.circlepath"
                        ) {
                            PiksHaptics.tap()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                showRegroupPeopleOptions.toggle()
                            }
                        }
                        .disabled(vm.container.faceClustering.scanning)

                        // Inline chooser directly beneath the tapped button (never floats high up on screen!)
                        if showRegroupPeopleOptions {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Choose how to re-group faces:")
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(c.ink)

                                PiksPrimaryButton(title: "Keep Existing Names (Recommended)", icon: "person.crop.circle.badge.checkmark") {
                                    PiksHaptics.tap()
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showRegroupPeopleOptions = false
                                    }
                                    vm.regroupPeopleNow(preserveNamed: true)
                                }
                                Text("Keeps all named people, chosen cover photos, and learned profiles while re-grouping unnamed faces.")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.muted)

                                PiksPrimaryButton(title: "Start Fresh (Clear All Names)", icon: "arrow.counterclockwise", danger: true) {
                                    PiksHaptics.tap()
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showRegroupPeopleOptions = false
                                    }
                                    vm.regroupPeopleNow(preserveNamed: false)
                                }
                                Text("Removes all names and groups, then re-detects every face from scratch.")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.danger)

                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showRegroupPeopleOptions = false
                                    }
                                } label: {
                                    Text("Cancel")
                                        .font(.piks(12.5, weight: .semibold))
                                        .foregroundStyle(c.muted)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.borderStrong, lineWidth: 1))
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                        } else {
                            Text("Keeps your existing named people by default, or lets you start fresh from scratch.")
                                .font(.piks(11.5))
                                .foregroundStyle(c.subtle)
                        }
                    }
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("Smart Search & People")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { vm.container.smartSearch.refreshIndexStats() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showSmartSearchSheet = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var freeUpSpaceSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Removes local copies from your iPhone for photos and videos already safely backed up to Piks. Your cloud copies remain untouched.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    if let prog = vm.localCleanupProgress {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Removing local copies (\(prog.processed)/\(prog.total)) · Freed \(FormatUtils.formatBytes(prog.freedBytes))")
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                            ProgressView(value: Double(prog.processed), total: Double(max(1, prog.total)))
                                .tint(c.accent)
                        }
                        .padding(14)
                        .background(c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                    }

                    if let summary = vm.localCleanupSummary {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.piks(20))
                                .foregroundStyle(c.success)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Freed \(FormatUtils.formatBytes(summary.freedBytes))")
                                    .font(.piks(15, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("\(summary.deletedCount) local \(summary.deletedCount == 1 ? "item" : "items") deleted from this iPhone.")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.ink)
                                Text("Your cloud copies remain safely stored on Piks.")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.muted)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(c.successSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.success.opacity(0.30), lineWidth: 1))
                    }

                    if vm.localCleanupProgress == nil {
                        if vm.scanningLocalCleanup {
                            HStack {
                                Spacer()
                                ProgressView("Scanning device library…")
                                    .tint(c.accent)
                                    .padding(.vertical, 20)
                                Spacer()
                            }
                        } else if vm.localCleanupScan.items.isEmpty {
                            if vm.localCleanupSummary == nil {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("All clean!")
                                        .font(.piks(14, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("There are no backed-up local files remaining on this iPhone to remove.")
                                        .font(.piks(12.5))
                                        .foregroundStyle(c.muted)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            PiksPrimaryButton(title: "Done") {
                                vm.localCleanupSummary = nil
                                showFreeUpSpaceSheet = false
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))
                                    .font(.piks(22, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("\(vm.localCleanupScan.items.count) backed-up \(vm.localCleanupScan.items.count == 1 ? "item" : "items") ready to remove")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))

                            PiksPrimaryButton(
                                title: "Free Up \(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))",
                                icon: "trash"
                            ) {
                                confirmCleanup = true
                            }

                            PiksSecondaryButton(title: "Rescan Device", icon: "magnifyingglass") {
                                Task { await vm.scanLocalCleanup(clearSummary: true) }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(c.surface)
            .navigationTitle("Free Up Device Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        vm.localCleanupSummary = nil
                        showFreeUpSpaceSheet = false
                    }
                    .disabled(vm.localCleanupProgress != nil)
                }
            }
            .alert("Remove local copies?", isPresented: $confirmCleanup) {
                Button("Cancel", role: .cancel) {}
                Button("Free Up Space", role: .destructive) {
                    Task { await vm.runLocalCleanup() }
                }
            } message: {
                Text("iOS will ask you to confirm deleting \(vm.localCleanupScan.items.count) backed-up photos/videos from your iPhone. Your Piks server copies remain untouched.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var folderStructureSheet: some View {
        let tree = """
        \(sanitizedUserFolder)/
        ├── 2026/12/
        │   └── a1b2c3d4_photo.jpg
        └── vault/2026/12/
            ├── <uuid>.piks.enc
            └── <uuid>.thumb.piks.enc
        """
        return NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(PiksCoreInfo.displayServerLabel(for: vm.serverUrl))
                    .font(.piks(14, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .textSelection(.enabled)

                Text("Your uploads are organized under your username folder in the configured storage directory:")
                    .font(.piks(13))
                    .foregroundStyle(c.muted)

                Text(tree)
                    .font(.piksMono(.caption))
                    .foregroundStyle(c.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))

                Spacer()
            }
            .padding(20)
            .background(c.surface)
            .navigationTitle("Server & Storage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { showFolderStructureSheet = false } }
            }
        }
        .presentationDetents([.fraction(0.40), .medium])
    }

    // MARK: - Sheets

    private var changePasswordSheet: some View {
        NavigationStack {
            VStack(spacing: 14) {
                PiksCard {
                    PiksPasswordField("Current password", text: $currentPw)
                    PiksPasswordField("New password (8+ chars)", text: $newPw)
                    if let pwError {
                        Text(pwError).font(.piks(12.5)).foregroundStyle(c.danger)
                    }
                    PiksPrimaryButton(title: "Update Password", disabled: currentPw.isEmpty || newPw.count < 8) {
                        Task {
                            pwError = await vm.changePassword(current: currentPw, newPassword: newPw)
                            if pwError == nil { showChangePassword = false }
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showChangePassword = false } }
            }
        }
    }

    private func pinActionSheet(mode: PinSheetMode) -> some View {
        let title: String = switch mode {
        case .setup: "Set App Lock PIN"
        case .change: "Change App Lock PIN"
        case .disableVerify: "Disable App Lock"
        }
        let subtitle: String = switch mode {
        case .setup: "Set a 4–6 digit PIN to lock Piks."
        case .change: "Verify your current PIN before setting a new 4–6 digit PIN."
        case .disableVerify: "Enter your current PIN to disable App Lock."
        }
        let actionTitle: String = switch mode {
        case .setup: "Enable Lock"
        case .change: "Save PIN"
        case .disableVerify: "Disable Lock"
        }
        let canSubmit: Bool = switch mode {
        case .setup:
            PinHasher.isValidPin(newPin) && newPin == confirmPin
        case .change:
            PinHasher.isValidPin(currentPin) && PinHasher.isValidPin(newPin) && newPin == confirmPin
        case .disableVerify:
            PinHasher.isValidPin(currentPin)
        }

        return NavigationStack {
            VStack(spacing: 14) {
                PiksCard {
                    Text(subtitle).font(.piks(13)).foregroundStyle(c.muted)
                    if mode == .change || mode == .disableVerify {
                        PiksPinField("Current PIN", text: $currentPin)
                            .onChange(of: currentPin) { _, _ in pinError = nil }
                    }
                    if mode == .setup || mode == .change {
                        PiksPinField("New PIN (4–6 digits)", text: $newPin)
                            .onChange(of: newPin) { _, _ in pinError = nil }
                        PiksPinField("Confirm PIN", text: $confirmPin)
                            .onChange(of: confirmPin) { _, _ in pinError = nil }
                    }
                    if let pinError {
                        Text(pinError).font(.piks(12.5)).foregroundStyle(c.danger)
                    }
                    PiksPrimaryButton(
                        title: actionTitle,
                        danger: mode == .disableVerify,
                        disabled: !canSubmit
                    ) {
                        if mode == .change || mode == .disableVerify {
                            guard vm.container.appLockManager.verifyPin(currentPin) else {
                                pinError = "Current PIN is incorrect"
                                return
                            }
                        }
                        if mode == .disableVerify {
                            vm.settings.updateAppLockSettings {
                                $0.enabled = false
                                $0.linkVaultUnlock = false
                            }
                            vm.container.appLockManager.clearPin()
                            vm.showToast("App Lock disabled")
                            pinSheetMode = nil
                            return
                        }
                        guard PinHasher.isValidPin(newPin) else {
                            pinError = "PIN must be 4 to 6 digits"
                            return
                        }
                        guard newPin == confirmPin else {
                            pinError = "PINs do not match"
                            return
                        }
                        do {
                            try vm.container.appLockManager.setPin(newPin)
                            vm.settings.updateAppLockSettings { $0.enabled = true }
                            vm.showToast(mode == .change ? "App Lock PIN updated" : "App Lock PIN saved")
                            pinSheetMode = nil
                        } catch {
                            pinError = error.localizedDescription
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { pinSheetMode = nil }
                }
            }
        }
    }

    private var diagnosticsSheet: some View {
        NavigationStack {
            List {
                Section("Build & Environment") {
                    diagRow("Version", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.1")
                    diagRow("Build", Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1")
                    diagRow("Server", PiksCoreInfo.displayServerLabel(for: vm.serverUrl))
                    diagRow("Network", vm.isOnline ? "Online" : "Offline")
                    diagRow("Vault Status", "\(vm.vault.status)")
                    diagRow("Cache Used", FormatUtils.formatBytes(vm.cacheStats.usedBytes))
                    diagRow("Vault Cache", FormatUtils.formatBytes(vm.cacheStats.vaultBytes))
                    diagRow("Upload Queue", "\(vm.pendingUploadCount) pending / \(vm.uploadQueue.count) total")
                    diagRow("DB Path", vm.container.database.dbURL.lastPathComponent)
                }
                Section("Recent Events") {
                    ForEach(vm.container.diagnostics.snapshot()) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(entry.category)] \(entry.message)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(c.ink)
                            Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption2)
                                .foregroundStyle(c.subtle)
                        }
                    }
                }
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showDiagnostics = false } }
            }
        }
    }

    private func diagRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.piks(13)).foregroundStyle(c.muted)
            Spacer()
            Text(v).font(.system(.caption, design: .monospaced)).foregroundStyle(c.ink).lineLimit(1)
        }
    }

    private var vaultBadgeText: String {
        switch vm.vault.status {
        case .unlocked: return "Unlocked"
        case .locked: return "Locked"
        case .notSetup: return "Not Setup"
        case .loading: return "Loading"
        }
    }
}

/// Miniature of the gallery grid that updates live as grid options change.
private struct PhotoGridPreview: View {
    let columns: Int
    let portrait: Bool
    let spacing: GridSpacing
    let rounded: Bool
    let accent: Color

    var body: some View {
        Canvas { context, size in
            // Real gaps scaled to the preview's smaller size
            let gap = spacing.points * 0.6
            let cols = CGFloat(columns)
            let tileW = (size.width - gap * (cols - 1)) / cols
            let tileH = portrait ? tileW * 4 / 3 : tileW
            let radius: CGFloat = rounded ? 6 : 0
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                for col in 0..<columns {
                    let shade = 0.16 + Double((row * columns + col) * 7 % 5) * 0.09
                    let rect = CGRect(x: CGFloat(col) * (tileW + gap), y: y, width: tileW, height: tileH)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: radius),
                        with: .color(accent.opacity(shade))
                    )
                }
                y += tileH + gap
                row += 1
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Animated editorial hero graphic for the Piks Cloud Plans modal.
private struct PiksCloudPlansHeroGraphic: View {
    @Environment(\.piksColors) private var c
    @State private var floatUp = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x2979FF).opacity(c.isDark ? 0.36 : 0.20),
                            Color(hex: 0x6366F1).opacity(c.isDark ? 0.30 : 0.16),
                            c.surfaceRaised,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(c.accent.opacity(0.28), lineWidth: 1)
                )

            // Gently pulsing concentric halo rings
            Circle()
                .stroke(c.accent.opacity(pulse ? 0.12 : 0.26), lineWidth: 1.2)
                .frame(width: pulse ? 176 : 148, height: pulse ? 176 : 148)
            Circle()
                .stroke(Color(hex: 0x6366F1).opacity(pulse ? 0.08 : 0.20), lineWidth: 1)
                .frame(width: pulse ? 132 : 108, height: pulse ? 132 : 108)

            // Orbiting twinkling sparkles
            Image(systemName: "sparkle")
                .font(.piks(13, weight: .bold))
                .foregroundStyle(Color(hex: 0x60A5FA))
                .offset(x: -78, y: floatUp ? -32 : -22)
                .opacity(pulse ? 1.0 : 0.45)
            Image(systemName: "sparkle")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(Color(hex: 0xA78BFA))
                .offset(x: 82, y: floatUp ? -28 : -38)
                .opacity(pulse ? 0.55 : 1.0)
            Image(systemName: "lock.shield.fill")
                .font(.piks(14, weight: .semibold))
                .foregroundStyle(Color(hex: 0x10B981))
                .offset(x: 74, y: floatUp ? 28 : 20)

            // Levitating frosted cloud + Piks 4-blade emblem
            VStack(spacing: 6) {
                ZStack {
                    Image(systemName: "cloud.fill")
                        .font(.piks(70, weight: .regular))
                        .foregroundStyle(c.isDark ? Color.white.opacity(0.16) : c.accent.opacity(0.18))
                        .offset(y: 4)

                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color.white)
                        .frame(width: 48, height: 48)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .overlay {
                            PiksShutterLogo(size: 32)
                        }
                }
                .offset(y: floatUp ? -5 : 4)

                Text("Private Zero-Knowledge Cloud")
                    .font(.piks(13, weight: .bold))
                    .foregroundStyle(c.ink)
            }
        }
        .frame(height: 144)
        .clipped()
        .onAppear {
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                floatUp = true
            }
            withAnimation(.easeInOut(duration: 2.1).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// Animated Thank You celebration dialog displayed immediately after a successful subscription.
private struct PiksSubscriptionThankYouOverlay: View {
    @Environment(\.piksColors) private var c
    let info: CloudSubscriptionThankYouInfo
    let onDismiss: () -> Void

    @State private var popped = false
    @State private var ringExpanded = false

    private var tint: Color { Color(hex: info.accentHex) }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 18) {
                // Bursting halo ring + spring-popping checkmark badge
                ZStack {
                    Circle()
                        .stroke(tint.opacity(ringExpanded ? 0.0 : 0.45), lineWidth: 3)
                        .frame(width: ringExpanded ? 124 : 64, height: ringExpanded ? 124 : 64)
                    Circle()
                        .fill(tint.opacity(0.16))
                        .frame(width: 84, height: 84)
                        .scaleEffect(popped ? 1.0 : 0.6)
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [tint, tint.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 64, height: 64)
                        .shadow(color: tint.opacity(0.35), radius: 12, y: 4)
                        .overlay {
                            Image(systemName: "checkmark")
                                .font(.piks(28, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .scaleEffect(popped ? 1.0 : 0.35)

                    // Celebratory floating sparkles
                    ForEach(0..<4, id: \.self) { i in
                        let angles: [Double] = [-45, -135, 35, 145]
                        let rad = angles[i] * .pi / 180.0
                        let dist: CGFloat = popped ? 52 : 18
                        Image(systemName: "sparkle")
                            .font(.piks(i % 2 == 0 ? 14 : 11, weight: .bold))
                            .foregroundStyle(i % 2 == 0 ? tint : Color(hex: 0xF59E0B))
                            .offset(x: cos(rad) * dist, y: sin(rad) * dist)
                            .opacity(popped ? 1 : 0)
                    }
                }
                .frame(height: 112)

                VStack(spacing: 6) {
                    Text("Thank You for Subscribing!")
                        .font(.piks(20, weight: .bold))
                        .foregroundStyle(c.ink)
                        .multilineTextAlignment(.center)
                    Text("Your encrypted cloud storage is active right away.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)
                        .multilineTextAlignment(.center)
                }

                // Subscription Availed summary card
                VStack(spacing: 10) {
                    HStack {
                        Text("Plan")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)
                        Spacer()
                        Text(info.planName)
                            .font(.piks(14, weight: .bold))
                            .foregroundStyle(c.ink)
                    }
                    Rectangle().fill(c.border).frame(height: 1)
                    HStack {
                        Text("Storage Unlocked")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)
                        Spacer()
                        Text("\(info.storageLabel) Encrypted")
                            .font(.piks(14, weight: .bold))
                            .foregroundStyle(tint)
                    }
                    if !info.priceLabel.isEmpty {
                        Rectangle().fill(c.border).frame(height: 1)
                        HStack {
                            Text("Billing")
                                .font(.piks(13))
                                .foregroundStyle(c.muted)
                            Spacer()
                            Text(info.priceLabel)
                                .font(.piks(13.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                        }
                    }
                    Rectangle().fill(c.border).frame(height: 1)
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill")
                            .font(.piks(13, weight: .semibold))
                            .foregroundStyle(c.success)
                        Text("Zero-Knowledge AES-256-GCM Vault Included")
                            .font(.piks(12, weight: .medium))
                            .foregroundStyle(c.success)
                        Spacer()
                    }
                }
                .padding(14)
                .background(c.surfaceSubtle)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.35), lineWidth: 1))

                PiksPrimaryButton(title: "Start Using My Storage", icon: "checkmark.circle.fill") {
                    PiksHaptics.tap()
                    onDismiss()
                }
            }
            .padding(22)
            .background(c.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(c.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
            .padding(.horizontal, 24)
        }
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) {
                popped = true
            }
            withAnimation(.easeOut(duration: 0.9)) {
                ringExpanded = true
            }
        }
    }
}
