import SwiftUI
import PiksCore

/// Guided 5-step Initial Setup Wizard matching Android's InitialSetupWizardScreen 1:1:
/// Step 1: Encryption Vault (defaults ON even on rerun)
/// Step 2: Auto Backup (requires user to select >= 1 folder when ON; never preselects any folder)
/// Step 3: Storage Quality (Storage Saver vs Original)
/// Step 4: Local Cache (defaults: 2 GB Media Cache, 500 MB Thumbnail Cache)
/// Step 5: App Lock & Face ID / Touch ID
public struct InitialSetupWizardScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var step: Int = 0
    @State private var encryptByDefault = true
    @State private var autoBackupEnabled = false
    @State private var selectedFolderIds: Set<String> = []
    @State private var wifiOnly = true
    @State private var includeVideos = true
    @State private var encryptAutoBackup = true
    @State private var encryptAutoBackupTouched = false
    @State private var uploadQuality: UploadQuality = .storageSaver
    @State private var storageSaverTarget: StorageSaverTarget = .imagesOnly
    @State private var maxCacheSizeMb: Int = SettingsStore.defaultMaxCacheMb
    @State private var maxThumbCacheSizeMb: Int = SettingsStore.defaultMaxThumbCacheMb
    @State private var appLockEnabled = false
    @State private var appLockPin = ""
    @State private var confirmAppLockPin = ""
    @State private var biometricEnabled = false
    @State private var linkVaultUnlock = true
    @State private var biometricVaultUnlock = false
    @State private var stepError: String? = nil
    @State private var showNoEncryptionConfirm = false
    @State private var showSkipNoVaultConfirm = false

    private var hasExistingPin: Bool {
        vm.container.appLockManager.hasPin()
    }

    private var hasActiveAppLock: Bool {
        vm.settings.appLockSettings.enabled && hasExistingPin
    }

    private var vaultRelevant: Bool {
        encryptByDefault || vm.vault.status != .notSetup
    }

    private var encryptionBlockedByMissingVault: Bool {
        step == 0 && encryptByDefault && vm.vault.status == .notSetup
    }

    private var backupBlockedByMissingFolder: Bool {
        step == 1 && autoBackupEnabled && selectedFolderIds.isEmpty
    }

    private let stepTitles = ["Encryption Vault", "Auto Backup", "Upload Quality", "Local Cache", "App Lock"]

    public var body: some View {
        VStack(spacing: 0) {
            // Top progress header
            VStack(spacing: 10) {
                HStack {
                    PiksShutterLogo(size: 26)
                    Text("Welcome to Piks")
                        .font(.piks(18, weight: .bold))
                        .foregroundStyle(c.ink)
                    Spacer()
                    Button("Skip") {
                        PiksHaptics.tap()
                        if vm.vault.status == .notSetup {
                            showSkipNoVaultConfirm = true
                        } else {
                            Task { await vm.skipInitialSetup() }
                        }
                    }
                    .font(.piks(13, weight: .semibold))
                    .foregroundStyle(c.muted)
                }

                HStack(spacing: 6) {
                    ForEach(0..<stepTitles.count, id: \.self) { i in
                        Capsule()
                            .fill(i <= step ? c.accent : c.surfaceSubtle)
                            .frame(height: 5)
                    }
                }
                Text("Step \(step + 1) of \(stepTitles.count) · \(stepTitles[step])")
                    .font(.piks(12.5, weight: .semibold))
                    .foregroundStyle(c.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch step {
                    case 0: vaultStep
                    case 1: backupStep
                    case 2: qualityStep
                    case 3: cacheStep
                    default: appLockStep
                    }

                    if let err = stepError, !err.isEmpty {
                        Text(err)
                            .font(.piks(12.5, weight: .medium))
                            .foregroundStyle(c.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(c.dangerSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(c.danger.opacity(0.25), lineWidth: 1)
                            )
                    }
                }
                .padding(16)
            }

            HStack(spacing: 10) {
                if step > 0 {
                    PiksSecondaryButton(title: "Back", icon: "chevron.left") {
                        PiksHaptics.tap()
                        stepError = nil
                        withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                    }
                }
                if step < stepTitles.count - 1 {
                    PiksPrimaryButton(
                        title: "Continue",
                        icon: "chevron.right",
                        disabled: encryptionBlockedByMissingVault || backupBlockedByMissingFolder
                    ) {
                        PiksHaptics.tap()
                        if step == 0 && encryptByDefault && vm.vault.status == .notSetup {
                            stepError = "Set your Vault passphrase first before pressing Continue."
                            PiksHaptics.error()
                            return
                        }
                        if step == 0 && !encryptByDefault {
                            showNoEncryptionConfirm = true
                            return
                        }
                        if step == 1 && autoBackupEnabled && selectedFolderIds.isEmpty {
                            stepError = "Select at least one folder to back up before continuing."
                            PiksHaptics.error()
                            return
                        }
                        stepError = nil
                        withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                    }
                } else {
                    PiksPrimaryButton(
                        title: "Finish Setup",
                        icon: "checkmark.circle.fill"
                    ) {
                        PiksHaptics.tap()
                        if !hasExistingPin && appLockEnabled {
                            if !PinHasher.isValidPin(appLockPin) {
                                stepError = "App Lock PIN must be 4 to 6 digits."
                                PiksHaptics.error()
                                return
                            }
                            if appLockPin != confirmAppLockPin {
                                stepError = "PINs do not match."
                                PiksHaptics.error()
                                return
                            }
                        }
                        stepError = nil
                        let chosenFolders = autoBackupEnabled
                            ? vm.deviceFolders.filter { selectedFolderIds.contains($0.bucketId) }
                            : []
                        Task {
                            await vm.completeInitialSetup(InitialSetupConfig(
                                encryptByDefault: encryptByDefault,
                                autoBackupEnabled: autoBackupEnabled,
                                selectedBackupFolders: chosenFolders,
                                wifiOnly: wifiOnly,
                                includeVideos: includeVideos,
                                encryptAutoBackup: encryptAutoBackup,
                                uploadQuality: uploadQuality,
                                storageSaverTarget: storageSaverTarget,
                                maxCacheSizeMb: maxCacheSizeMb,
                                maxThumbCacheSizeMb: maxThumbCacheSizeMb,
                                appLockEnabled: hasActiveAppLock ? true : appLockEnabled,
                                appLockPin: (!hasExistingPin && appLockEnabled) ? appLockPin : nil,
                                biometricEnabled: biometricEnabled,
                                linkVaultUnlock: linkVaultUnlock,
                                biometricVaultUnlock: biometricVaultUnlock
                            ))
                        }
                    }
                }
            }
            .padding(16)
            .background(c.surface)
            .overlay(alignment: .top) { Rectangle().fill(c.border).frame(height: 1) }
        }
        .background(c.canvas.ignoresSafeArea())
        .onAppear {
            // Encryption ALWAYS defaults to ON; backup folders NEVER preselected (including on rerun)
            encryptByDefault = true
            encryptAutoBackup = true
            selectedFolderIds = []
            maxCacheSizeMb = vm.settings.maxCacheSizeMb
            maxThumbCacheSizeMb = vm.settings.maxThumbCacheSizeMb
            biometricEnabled = vm.container.appLockManager.canUseBiometrics()
            biometricVaultUnlock = vm.container.appLockManager.canUseBiometrics()
            if hasActiveAppLock {
                appLockEnabled = true
                biometricEnabled = vm.settings.appLockSettings.biometricEnabled
                linkVaultUnlock = vm.settings.appLockSettings.linkVaultUnlock
            }
        }
        .onChange(of: encryptByDefault) { _, enabled in
            stepError = nil
            if !encryptAutoBackupTouched {
                encryptAutoBackup = enabled
            }
        }
        .onChange(of: autoBackupEnabled) { _, enabled in
            stepError = nil
            if enabled {
                Task { await vm.loadDeviceFolders() }
            }
        }
        .onChange(of: vm.vault.status) { _, st in
            if st == .unlocked {
                stepError = nil
            }
        }
        .alert("Proceed without encryption?", isPresented: $showNoEncryptionConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Proceed without encryption", role: .destructive) {
                stepError = nil
                withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
            }
        } message: {
            Text("Your new photos and videos will be uploaded without end-to-end encryption. You can enable zero-knowledge encryption anytime later in Settings.")
        }
        .alert("Skip setup without encryption?", isPresented: $showSkipNoVaultConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Skip anyway", role: .destructive) {
                Task { await vm.skipInitialSetup() }
            }
        } message: {
            Text("Encryption is still not active because you haven't set a Vault passphrase yet. Uploads will not be end-to-end encrypted until you set up your Vault in Settings.")
        }
    }

    private var vaultStep: some View {
        PiksCard {
            Label("Zero-Knowledge Encryption", systemImage: "lock.shield.fill")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(c.ink)
            Text("Encrypt photos and videos on-device with PIKS1 AES-256-GCM before uploading so even the server cannot read them.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            if vm.user?.requireEncryption ?? true {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("End-to-End Encryption")
                            .font(.piks(14, weight: .semibold))
                            .foregroundStyle(c.ink)
                        Text("Always enabled on this server.")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                    Text("Enforced")
                        .font(.piks(12, weight: .semibold))
                        .foregroundStyle(c.success)
                }
            } else {
                Toggle("Encrypt new uploads by default", isOn: $encryptByDefault)
                    .font(.piks(14, weight: .medium))
                    .tint(c.accent)
            }

            if vm.vault.status == .notSetup {
                if encryptByDefault {
                    Text("Set your Vault passphrase below before pressing Continue.")
                        .font(.piks(12.5, weight: .medium))
                        .foregroundStyle(c.warning)
                }
                PiksPrimaryButton(title: "Set Vault Passphrase", icon: "key.fill") {
                    PiksHaptics.tap()
                    vm.showVaultSetup = true
                }
            } else if vm.vault.status == .locked {
                PiksSecondaryButton(title: "Unlock Existing Vault", icon: "lock.open") {
                    PiksHaptics.tap()
                    vm.showVaultUnlock = true
                }
            } else {
                Label("Vault is unlocked and ready", systemImage: "checkmark.circle.fill")
                    .font(.piks(13.5, weight: .semibold))
                    .foregroundStyle(c.success)
            }
        }
    }

    private var backupStep: some View {
        PiksCard {
            Label("Automatic Photo Backup", systemImage: "icloud.and.arrow.up.fill")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(c.ink)
            Text("Keep your iPhone photo albums backed up privately. Choose which albums to watch.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            Toggle("Enable Auto Backup", isOn: $autoBackupEnabled)
                .font(.piks(14, weight: .semibold))
                .tint(c.accent)

            if autoBackupEnabled {
                Divider().background(c.border)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Select folders to back up (required)")
                                .font(.piks(13.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Text(
                                selectedFolderIds.isEmpty
                                    ? "Choose at least one folder before pressing Continue."
                                    : "\(selectedFolderIds.count) folder\(selectedFolderIds.count == 1 ? "" : "s") selected"
                            )
                            .font(.piks(12))
                            .foregroundStyle(selectedFolderIds.isEmpty ? c.warning : c.success)
                        }
                        Spacer()
                        Button {
                            PiksHaptics.tap()
                            Task { await vm.loadDeviceFolders() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(c.accent)
                        }
                        .disabled(vm.loadingFolders)
                    }

                    if vm.loadingFolders {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading photo library folders…")
                                .font(.piks(12.5))
                                .foregroundStyle(c.muted)
                        }
                        .padding(.vertical, 8)
                    } else if vm.deviceFolders.isEmpty {
                        Text("Allow Photo Library access and tap refresh to see your folders.")
                            .font(.piks(12.5))
                            .foregroundStyle(c.muted)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(vm.deviceFolders.enumerated()), id: \.element.bucketId) { idx, folder in
                                let isSelected = selectedFolderIds.contains(folder.bucketId)
                                Button {
                                    PiksHaptics.tap()
                                    if isSelected {
                                        selectedFolderIds.remove(folder.bucketId)
                                    } else {
                                        selectedFolderIds.insert(folder.bucketId)
                                    }
                                    stepError = nil
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 18))
                                            .foregroundStyle(isSelected ? c.accent : c.subtle)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(folder.displayName)
                                                .font(.piks(13.5, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(c.ink)
                                            Text("\(folder.itemCount) item\(folder.itemCount == 1 ? "" : "s")")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.subtle)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < vm.deviceFolders.count - 1 {
                                    Divider().background(c.border).padding(.horizontal, 12)
                                }
                            }
                        }
                        .background(c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                    }
                }

                Divider().background(c.border)
                Toggle("Wi-Fi only", isOn: $wifiOnly).font(.piks(13.5)).tint(c.accent)
                Toggle("Include videos", isOn: $includeVideos).font(.piks(13.5)).tint(c.accent)
                if vaultRelevant && !(vm.user?.requireEncryption ?? true) {
                    Toggle("Encrypt backed-up media", isOn: Binding(
                        get: { encryptAutoBackup },
                        set: { v in
                            encryptAutoBackupTouched = true
                            encryptAutoBackup = v
                        }
                    ))
                    .font(.piks(13.5))
                    .tint(c.accent)
                }
            }
        }
    }

    private var cacheStep: some View {
        PiksCard {
            Label("Local Cache", systemImage: "externaldrive.fill")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(c.ink)
            Text("Keep thumbnails and viewed media snappy on-device.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            VStack(alignment: .leading, spacing: 8) {
                Text("App Media Cache (default 2 GB)")
                    .font(.piks(13.5, weight: .semibold))
                    .foregroundStyle(c.ink)
                Text("Caches viewed photos and video chunks so replays don't re-download or re-decrypt.")
                    .font(.piks(12))
                    .foregroundStyle(c.muted)
                PiksSegmentedBar(
                    options: [(0, "Off"), (512, "512M"), (1024, "1G"), (2048, "2G"), (5120, "5G")],
                    selected: maxCacheSizeMb
                ) { maxCacheSizeMb = $0 }
            }

            Divider().background(c.border)

            VStack(alignment: .leading, spacing: 8) {
                Text("Thumbnail Cache (default 500 MB)")
                    .font(.piks(13.5, weight: .semibold))
                    .foregroundStyle(c.ink)
                Text("Dedicated cache for gallery thumbnails so streaming videos never evict them. Encrypted thumbnails stay cached safely as ciphertext across Vault locks.")
                    .font(.piks(12))
                    .foregroundStyle(c.muted)
                PiksSegmentedBar(
                    options: [(0, "Off"), (100, "100M"), (250, "250M"), (500, "500M"), (1024, "1G")],
                    selected: maxThumbCacheSizeMb
                ) { maxThumbCacheSizeMb = $0 }
            }
        }
    }

    private var qualityStep: some View {
        PiksCard {
            Label("Upload Quality", systemImage: "sparkles")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(c.ink)
            Text("Storage Saver caps photos at 16 MP (JPEG 82%) and videos at 1080p H.264 while preserving EXIF metadata.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            PiksSegmentedBar(
                options: [(UploadQuality.storageSaver, "Storage Saver"), (UploadQuality.original, "Original")],
                selected: uploadQuality
            ) { uploadQuality = $0 }

            if uploadQuality == .storageSaver {
                PiksSegmentedBar(
                    options: [
                        (StorageSaverTarget.imagesOnly, "Photos only"),
                        (StorageSaverTarget.videosOnly, "Videos only"),
                        (StorageSaverTarget.both, "Both"),
                    ],
                    selected: storageSaverTarget
                ) { storageSaverTarget = $0 }
            }
        }
    }

    private var appLockStep: some View {
        PiksCard {
            Label("App Lock & \(vm.container.appLockManager.biometryDisplayName())", systemImage: "faceid")
                .font(.piks(16, weight: .bold))
                .foregroundStyle(c.ink)
            Text("Protect Piks with a 4–6 digit PIN and optional biometrics.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            if hasActiveAppLock {
                Text("App Lock is already enabled with a saved PIN. To change or disable your PIN, go to Settings → App Lock.")
                    .font(.piks(12.5))
                    .foregroundStyle(c.muted)
                if vm.container.appLockManager.canUseBiometrics() {
                    Toggle("Unlock with \(vm.container.appLockManager.biometryDisplayName())", isOn: $biometricEnabled)
                        .font(.piks(13.5)).tint(c.accent)
                }
                if vm.vault.isUnlocked() {
                    Toggle("Also unlock Vault on App Lock unlock", isOn: $linkVaultUnlock)
                        .font(.piks(13.5)).tint(c.accent)
                }
            } else {
                Toggle("Enable App Lock", isOn: Binding(
                    get: { appLockEnabled },
                    set: { v in
                        appLockEnabled = v
                        stepError = nil
                    }
                ))
                .font(.piks(14, weight: .semibold))
                .tint(c.accent)

                if appLockEnabled {
                    if hasExistingPin {
                        Label("Existing App Lock PIN will be reused", systemImage: "checkmark.circle.fill")
                            .font(.piks(12.5, weight: .medium))
                            .foregroundStyle(c.success)
                    } else {
                        PiksPinField("Choose 4–6 digit PIN", text: $appLockPin)
                            .onChange(of: appLockPin) { _, _ in stepError = nil }
                        PiksPinField("Confirm PIN", text: $confirmAppLockPin)
                            .onChange(of: confirmAppLockPin) { _, _ in stepError = nil }
                        if !confirmAppLockPin.isEmpty && appLockPin != confirmAppLockPin {
                            Text("PINs do not match")
                                .font(.piks(12))
                                .foregroundStyle(c.danger)
                        }
                    }
                    if vm.container.appLockManager.canUseBiometrics() {
                        Toggle("Unlock with \(vm.container.appLockManager.biometryDisplayName())", isOn: $biometricEnabled)
                            .font(.piks(13.5)).tint(c.accent)
                    }
                    if vm.vault.isUnlocked() {
                        Toggle("Also unlock Vault on App Lock unlock", isOn: $linkVaultUnlock)
                            .font(.piks(13.5)).tint(c.accent)
                    }
                }
            }

            if vm.vault.isUnlocked() && vm.container.appLockManager.canUseBiometrics() {
                Divider().background(c.border)
                Toggle("1-tap \(vm.container.appLockManager.biometryDisplayName()) Vault unlock", isOn: $biometricVaultUnlock)
                    .font(.piks(13.5)).tint(c.accent)
            }
        }
    }
}
