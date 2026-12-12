import SwiftUI
import PhotosUI
import PiksCore

/// Full Settings screen matching Android's SettingsScreen 1:1 + In-App Diagnostics sheet.
public struct SettingsScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var displayNameInput = ""
    @State private var customHexInput = ""
    @State private var avatarPickerItem: PhotosPickerItem? = nil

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

    // Media cache slider draft (trimmed off-main only on release)
    @State private var cacheSizeDraftMb: Double = 512

    // In-app diagnostics & sign out
    @State private var showDiagnostics = false
    @State private var showSignOutConfirm = false

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings")
                    .font(.piks(20, weight: .bold))
                    .foregroundStyle(c.ink)

                profileCard
                vaultCard
                backupShortcutCard
                appearanceAndGridCard
                appLockCard
                cacheCard
                systemAndDiagnosticsCard
            }
            .padding(14)
        }
        .background(c.canvas)
        .onAppear {
            displayNameInput = vm.user?.displayName ?? ""
            customHexInput = vm.settings.accentColorHex
            cacheSizeDraftMb = Double(vm.settings.maxCacheSizeMb)
            vm.refreshCacheStats()
        }
        .onChange(of: vm.settings.maxCacheSizeMb) { _, next in
            cacheSizeDraftMb = Double(next)
        }
        .sheet(isPresented: $showChangePassword) { changePasswordSheet }
        .sheet(item: $pinSheetMode) { mode in pinActionSheet(mode: mode) }
        .sheet(isPresented: $showDiagnostics) { diagnosticsSheet }
        .alert("Sign Out?", isPresented: $showSignOutConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                Task { await vm.logout() }
            }
        } message: {
            Text("Signing out locks your Vault and clears cached encrypted thumbnails from this iPhone.")
        }
    }

    private var backupShortcutCard: some View {
        PiksCard {
            Button {
                vm.navigate(to: .backup)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "icloud.and.arrow.up.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(c.accent)
                        .frame(width: 34, height: 34)
                        .background(c.accentSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto Backup & Free Up Space")
                            .font(.piks(14.5, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text(vm.settings.backupSettings.autoBackupEnabled
                             ? "Enabled · \(vm.backedUpCount) backed up · \(vm.settings.backupSettings.uploadQuality == .storageSaver ? "Storage Saver" : "Original")"
                             : "Off · Configure automatic Photo Library backup")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(c.subtle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Profile & Avatar

    private var profileCard: some View {
        PiksCard {
            Text("Profile")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            if let u = vm.user {
                HStack(spacing: 12) {
                    PiksAvatarView(
                        userId: u.id,
                        displayName: u.displayName,
                        hasAvatar: u.hasAvatar,
                        avatarVersion: u.avatarUpdatedAt,
                        prefetcher: vm.container.prefetcher,
                        size: 56
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                                Text(vm.uploadingAvatar ? "Uploading..." : "Change Avatar")
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(c.accent)
                                    .clipShape(Capsule())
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
                            if u.hasAvatar {
                                Button("Remove") {
                                    Task { await vm.deleteAvatar() }
                                }
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(c.danger)
                            }
                        }
                        Text("@\(u.username) · \(u.role.capitalized)")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                }
            }

            HStack(spacing: 8) {
                PiksTextField("Display name", text: $displayNameInput, autocapitalization: .words)
                Button("Save") {
                    Task { await vm.updateDisplayName(displayNameInput) }
                }
                .font(.piks(13, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(c.accent)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .buttonStyle(.plain)
            }

            PiksSecondaryButton(title: "Change Account Password", icon: "key") {
                currentPw = ""; newPw = ""; pwError = nil
                showChangePassword = true
            }
        }
    }

    // MARK: - Encryption Vault

    private var vaultCard: some View {
        PiksCard {
            HStack {
                HStack(spacing: 8) {
                    if vm.vault.status == .locked {
                        PiksIconVaultLocked(size: 18)
                    } else {
                        PiksIconVaultShield(active: vm.vault.isUnlocked(), size: 18)
                    }
                    Text("Encryption Vault")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)
                }
                Spacer()
                Text(vaultBadgeText)
                    .font(.piks(11.5, weight: .bold))
                    .foregroundStyle(vm.vault.isUnlocked() ? c.success : c.warning)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((vm.vault.isUnlocked() ? c.success : c.warning).opacity(0.14))
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                if vm.vault.status == .notSetup {
                    PiksPrimaryButton(title: "Set Up Vault", icon: "key.fill") { vm.showVaultSetup = true }
                } else if vm.vault.status == .locked {
                    PiksPrimaryButton(title: "Unlock Vault", icon: "lock.open.fill") { vm.showVaultUnlock = true }
                } else {
                    PiksSecondaryButton(title: "Lock Vault", icon: "lock.fill") { vm.lockVault() }
                    PiksSecondaryButton(title: "Rotate Passphrase", icon: "key.horizontal") { vm.showRotatePassphrase = true }
                }
            }

            if vm.vault.status != .notSetup {
                Toggle("Encrypt uploads by default", isOn: Binding(
                    get: { vm.user?.encryptByDefault ?? false },
                    set: { v in Task { await vm.updateEncryptByDefault(v) } }
                ))
                .font(.piks(13.5))
                .tint(c.accent)

                HStack {
                    Text("Auto-lock timeout").font(.piks(13.5)).foregroundStyle(c.ink)
                    Spacer()
                    Picker("Auto-lock", selection: Binding(
                        get: { vm.user?.autoLockMinutes ?? 30 },
                        set: { mins in Task { await vm.updateAutoLockMinutes(mins) } }
                    )) {
                        Text("5 min").tag(5)
                        Text("15 min").tag(15)
                        Text("30 min").tag(30)
                        Text("60 min").tag(60)
                        Text("Never").tag(0)
                    }
                    .tint(c.accent)
                }

                if vm.container.appLockManager.canUseBiometrics() {
                    Toggle("1-tap \(vm.container.appLockManager.biometryDisplayName()) Vault unlock", isOn: Binding(
                        get: { vm.vault.biometricVaultEnabled },
                        set: { on in vm.requestEnableBiometricVaultUnlock(on) }
                    ))
                    .font(.piks(13.5))
                    .tint(c.accent)
                }
            }
        }
    }

    // MARK: - Appearance & Grid

    private var appearanceAndGridCard: some View {
        PiksCard {
            Text("Appearance & Grid")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            Picker("Theme", selection: Binding(
                get: { vm.settings.themeMode },
                set: { mode in
                    vm.settings.setThemeMode(mode)
                    Task { await vm.syncProfilePreferences() }
                }
            )) {
                Text("System").tag(ThemeMode.system)
                Text("Daylight").tag(ThemeMode.light)
                Text("One Dark").tag(ThemeMode.dark)
            }
            .pickerStyle(.segmented)

            // 8 Accent presets
            Text("Accent Color").font(.piks(12.5, weight: .semibold)).foregroundStyle(c.muted)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                ForEach(PIKS_ACCENT_PRESETS) { preset in
                    let active = vm.settings.accentColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                    Button {
                        vm.settings.setAccentColorHex(preset.hex)
                        customHexInput = preset.hex
                        Task { await vm.syncProfilePreferences() }
                    } label: {
                        Circle()
                            .fill(Color(accentHex: preset.hex))
                            .frame(width: 30, height: 30)
                            .overlay(
                                Circle().stroke(active ? c.ink : Color.clear, lineWidth: 2.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                PiksTextField("#448AFF", text: $customHexInput, leadingIcon: "paintpalette")
                Button("Apply") {
                    if let norm = SettingsStore.normalizeAccentHex(customHexInput) {
                        vm.settings.setAccentColorHex(norm)
                        customHexInput = norm
                        Task { await vm.syncProfilePreferences() }
                    } else {
                        vm.showToast("Enter a valid 6-digit hex color")
                    }
                }
                .font(.piks(12.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(c.accent)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .buttonStyle(.plain)

                if vm.settings.accentColorHex.caseInsensitiveCompare(SettingsStore.defaultAccentColorHex) != .orderedSame {
                    Button {
                        vm.resetAccentColor()
                        customHexInput = SettingsStore.defaultAccentColorHex
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .frame(width: 42, height: 42)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().background(c.border)

            // Grid Density
            HStack {
                Text("Columns").font(.piks(13.5)).foregroundStyle(c.ink)
                Spacer()
                Picker("Columns", selection: Binding(
                    get: { vm.settings.gridDensity },
                    set: { d in
                        vm.settings.setGridDensity(d)
                        Task { await vm.syncProfilePreferences() }
                    }
                )) {
                    Text("2").tag(GridDensity.large)
                    Text("3").tag(GridDensity.comfortable)
                    Text("4").tag(GridDensity.compact)
                    Text("5").tag(GridDensity.condensed)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            // Grid Aspect
            HStack {
                Text("Tile Aspect").font(.piks(13.5)).foregroundStyle(c.ink)
                Spacer()
                Picker("Aspect", selection: Binding(
                    get: { vm.settings.gridAspect },
                    set: { a in
                        vm.settings.setGridAspect(a)
                        Task { await vm.syncProfilePreferences() }
                    }
                )) {
                    Text("Square").tag(GridAspect.square)
                    Text("Portrait").tag(GridAspect.portrait)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            // Grid Spacing
            HStack {
                Text("Spacing").font(.piks(13.5)).foregroundStyle(c.ink)
                Spacer()
                Picker("Spacing", selection: Binding(
                    get: { vm.settings.gridSpacing },
                    set: { s in
                        vm.settings.setGridSpacing(s)
                        Task { await vm.syncProfilePreferences() }
                    }
                )) {
                    Text("None").tag(GridSpacing.none)
                    Text("Tight").tag(GridSpacing.tight)
                    Text("Normal").tag(GridSpacing.normal)
                    Text("Wide").tag(GridSpacing.wide)
                }
                .tint(c.accent)
            }

            Toggle("Rounded tile corners", isOn: Binding(
                get: { vm.settings.roundedGridCorners },
                set: { r in
                    vm.settings.setRoundedGridCorners(r)
                    Task { await vm.syncProfilePreferences() }
                }
            ))
            .font(.piks(13.5))
            .tint(c.accent)

            HStack {
                Text("Places Map Theme").font(.piks(13.5)).foregroundStyle(c.ink)
                Spacer()
                Picker("Map Theme", selection: Binding(
                    get: { vm.settings.mapTheme },
                    set: { m in
                        vm.settings.setMapTheme(m)
                        Task { await vm.syncProfilePreferences() }
                    }
                )) {
                    Text("System").tag(ThemeMode.system)
                    Text("Light").tag(ThemeMode.light)
                    Text("Dark").tag(ThemeMode.dark)
                }
                .tint(c.accent)
            }
        }
    }

    // MARK: - App Lock

    private var appLockCard: some View {
        let lockCfg = vm.settings.appLockSettings
        return PiksCard {
            Text("App Lock")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            Toggle("Require PIN to open Piks", isOn: Binding(
                get: { lockCfg.enabled },
                set: { enable in
                    currentPin = ""; newPin = ""; confirmPin = ""; pinError = nil
                    if enable {
                        pinSheetMode = .setup
                    } else if vm.container.appLockManager.hasPin() {
                        pinSheetMode = .disableVerify
                    } else {
                        vm.settings.updateAppLockSettings {
                            $0.enabled = false
                            $0.linkVaultUnlock = false
                        }
                        vm.vault.disableAppLockVaultLink()
                    }
                }
            ))
            .font(.piks(13.5))
            .tint(c.accent)

            if lockCfg.enabled {
                HStack(spacing: 8) {
                    PiksSecondaryButton(title: "Change PIN", icon: "number.square") {
                        currentPin = ""; newPin = ""; confirmPin = ""; pinError = nil
                        pinSheetMode = vm.container.appLockManager.hasPin() ? .change : .setup
                    }
                    PiksSecondaryButton(title: "Lock Now", icon: "lock.fill") {
                        vm.lockAppNow()
                    }
                }

                if vm.container.appLockManager.canUseBiometrics() {
                    Toggle("Unlock with \(vm.container.appLockManager.biometryDisplayName())", isOn: Binding(
                        get: { lockCfg.biometricEnabled },
                        set: { v in vm.settings.updateAppLockSettings { $0.biometricEnabled = v } }
                    ))
                    .font(.piks(13.5))
                    .tint(c.accent)
                }

                if vm.vault.status != .notSetup {
                    Toggle("Also unlock Vault on App Lock unlock", isOn: Binding(
                        get: { lockCfg.linkVaultUnlock },
                        set: { v in vm.requestLinkVaultToAppLock(v) }
                    ))
                    .font(.piks(13.5))
                    .tint(c.accent)
                }

                HStack {
                    Text("Lock after leaving app").font(.piks(13.5)).foregroundStyle(c.ink)
                    Spacer()
                    Picker("Timeout", selection: Binding(
                        get: { lockCfg.timeoutSeconds },
                        set: { sec in vm.settings.updateAppLockSettings { $0.timeoutSeconds = sec } }
                    )) {
                        Text("Immediately").tag(0)
                        Text("30 sec").tag(30)
                        Text("1 min").tag(60)
                        Text("5 min").tag(300)
                    }
                    .tint(c.accent)
                }
            }
        }
    }

    // MARK: - Media Cache

    private var cacheCard: some View {
        PiksCard {
            HStack {
                HStack(spacing: 7) {
                    PiksIconDriveStorage(size: 16)
                    Text("Media Cache")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)
                }
                Spacer()
                Text("\(FormatUtils.formatBytes(vm.cacheStats.usedBytes)) · \(vm.cacheStats.fileCount) files")
                    .font(.piks(12))
                    .foregroundStyle(c.muted)
            }

            HStack {
                Text("Max cache size: \(Int(cacheSizeDraftMb)) MB")
                    .font(.piks(13))
                    .foregroundStyle(c.muted)
                Spacer()
            }
            Slider(
                value: $cacheSizeDraftMb,
                in: 0...4096,
                step: 128,
                onEditingChanged: { editing in
                    if !editing {
                        vm.setMaxCacheSizeMb(Int(cacheSizeDraftMb))
                    }
                }
            )
            .tint(c.accent)

            PiksSecondaryButton(title: "Clear Local Media Cache", icon: "trash") {
                vm.clearMediaCache()
            }
        }
    }

    // MARK: - Setup Wizard & Diagnostics

    private var systemAndDiagnosticsCard: some View {
        PiksCard {
            Text("System & Diagnostics")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            Text("Server: \(vm.serverUrl)")
                .font(.piks(12))
                .foregroundStyle(c.muted)

            PiksSecondaryButton(title: "Run Setup Wizard Again", icon: "wand.and.stars") {
                vm.showInitialSetupWizard = true
            }
            PiksSecondaryButton(title: "In-App Diagnostics", icon: "stethoscope") {
                showDiagnostics = true
            }
            PiksSecondaryButton(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right", danger: true) {
                showSignOutConfirm = true
            }
        }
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
                            vm.vault.disableAppLockVaultLink()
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
                    diagRow("Server", vm.serverUrl)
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
