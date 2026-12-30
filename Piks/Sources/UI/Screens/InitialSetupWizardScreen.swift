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
    @State private var movingForward: Bool = true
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
    @State private var smartSearchEnabled = false
    @State private var smartSearchWifiOnly = true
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

    private let stepTitles = ["Encryption Vault", "Auto Backup", "Upload Quality", "Local Cache", "App Lock", "Smart Search"]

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
                            .frame(height: i == step ? 6 : 5)
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.78), value: step)
                Text("Step \(step + 1) of \(stepTitles.count) · \(stepTitles[step])")
                    .font(.piks(12.5, weight: .semibold))
                    .foregroundStyle(c.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.numericText())
                    .animation(.easeInOut(duration: 0.2), value: step)
            }
            .padding(16)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Group {
                        switch step {
                        case 0: vaultStep
                        case 1: backupStep
                        case 2: qualityStep
                        case 3: cacheStep
                        case 4: appLockStep
                        default: smartSearchStep
                        }
                    }
                    .id(step)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)
                        )
                    )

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
                        movingForward = false
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { step -= 1 }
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
                        if step == 4 && !hasExistingPin && appLockEnabled {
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
                        movingForward = true
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { step += 1 }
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
                                biometricVaultUnlock: biometricVaultUnlock,
                                smartSearchEnabled: smartSearchEnabled,
                                smartSearchWifiOnly: smartSearchWifiOnly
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
            smartSearchEnabled = vm.settings.smartSearchEnabled
            smartSearchWifiOnly = vm.settings.smartSearchWifiOnly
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

    private func wizardIllustration(
        primary: String,
        secondary: String,
        accent: String,
        tint: Color
    ) -> some View {
        AnimatedWizardIllustration(
            primary: primary,
            secondary: secondary,
            accent: accent,
            tint: tint
        )
    }

    private var vaultStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "lock.shield.fill", secondary: "photo", accent: "lock.fill", tint: c.success)

            PiksCard {
                Text("Private by Default")
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Your photos are scrambled on your iPhone before they ever leave — only you can view them.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                if vm.user?.requireEncryption ?? true {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatic Privacy Lock")
                                .font(.piks(.subheadline, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Text("Always on. Not even Piks or your storage provider can peek at your memories.")
                                .font(.piks(.caption))
                                .foregroundStyle(c.muted)
                        }
                        Spacer()
                        Text("Always On")
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.success)
                    }
                } else {
                    Toggle("Keep uploads private", isOn: $encryptByDefault)
                        .font(.piks(.subheadline, weight: .medium))
                        .tint(c.accent)
                }

                if vm.vault.status == .notSetup {
                    if encryptByDefault {
                        Text("Create your private passphrase below before tapping Continue.")
                            .font(.piks(.caption, weight: .medium))
                            .foregroundStyle(c.warning)
                    }
                    PiksPrimaryButton(title: "Create Private Passphrase", icon: "key.fill") {
                        PiksHaptics.tap()
                        vm.showVaultSetup = true
                    }
                } else if vm.vault.status == .locked {
                    PiksSecondaryButton(title: "Unlock Private Library", icon: "lock.open") {
                        PiksHaptics.tap()
                        vm.showVaultUnlock = true
                    }
                } else {
                    Label("You're all set — your private key is ready", systemImage: "checkmark.circle.fill")
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.success)
                }
            }
        }
    }

    private var backupStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "icloud.and.arrow.up.fill", secondary: "iphone", accent: "checkmark.icloud.fill", tint: c.accent)

            PiksCard {
                Text("Automatic Backup")
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Save new memories safely to Piks without lifting a finger. Pick which iPhone albums you'd like to watch.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                Toggle("Back up automatically", isOn: $autoBackupEnabled)
                    .font(.piks(.subheadline, weight: .semibold))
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
                                .font(.piks(14, weight: .semibold))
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
                                            .font(.piks(18))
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
    }

    private var cacheStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "bolt.fill", secondary: "iphone", accent: "photo.stack", tint: c.accent)

            PiksCard {
                Text("Fast Browsing")
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Piks keeps small temporary copies on your iPhone so scrolling feels instant, even on slow internet.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Photos & Videos Space (Recommended: 2 GB)")
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.ink)
                    Text("Keeps photos and videos you recently opened ready to view again without re-downloading.")
                        .font(.piks(.caption))
                        .foregroundStyle(c.muted)
                    PiksSegmentedBar(
                        options: [(0, "Off"), (512, "512M"), (1024, "1G"), (2048, "2G"), (5120, "5G")],
                        selected: maxCacheSizeMb
                    ) { maxCacheSizeMb = $0 }
                }

                Divider().background(c.border)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview Thumbnails (Recommended: 500 MB)")
                        .font(.piks(.footnote, weight: .semibold))
                        .foregroundStyle(c.ink)
                    Text("Keeps tiny gallery previews stored safely on your iPhone so your timeline loads immediately.")
                        .font(.piks(.caption))
                        .foregroundStyle(c.muted)
                    PiksSegmentedBar(
                        options: [(0, "Off"), (100, "100M"), (250, "250M"), (500, "500M"), (1024, "1G")],
                        selected: maxThumbCacheSizeMb
                    ) { maxThumbCacheSizeMb = $0 }
                }
            }
        }
    }

    private var qualityStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "sparkles", secondary: "photo", accent: "externaldrive.fill", tint: c.accent)

            PiksCard {
                Text("Photo Quality & Space")
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Keep exact camera files or gently slim them down so much more fits in your cloud storage.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                PiksSegmentedBar(
                    options: [(UploadQuality.storageSaver, "Storage Saver"), (UploadQuality.original, "Original")],
                    selected: uploadQuality
                ) { uploadQuality = $0 }

                Text(
                    uploadQuality == .storageSaver
                        ? "Great everyday quality (crisp up to 16 MP photos & 1080p video) while using far less storage space."
                        : "Saves the exact, untouched file straight from your camera with zero size reduction."
                )
                .font(.piks(.caption))
                .foregroundStyle(c.muted)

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
    }

    private var appLockStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "faceid", secondary: "iphone", accent: "lock.shield.fill", tint: c.accent)

            PiksCard {
                Text("Quick Unlock")
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Add a simple PIN or \(vm.container.appLockManager.biometryDisplayName()) lock so nobody picking up your iPhone can open your private gallery.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                if hasActiveAppLock {
                    Text("Quick Unlock is already set up with your saved PIN. You can change or turn it off anytime in Settings.")
                        .font(.piks(.caption))
                        .foregroundStyle(c.muted)
                    if vm.container.appLockManager.canUseBiometrics() {
                        Toggle("Unlock with \(vm.container.appLockManager.biometryDisplayName())", isOn: $biometricEnabled)
                            .font(.piks(.subheadline)).tint(c.accent)
                    }
                } else {
                    Toggle("Lock Piks with PIN or \(vm.container.appLockManager.biometryDisplayName())", isOn: Binding(
                        get: { appLockEnabled },
                        set: { v in
                            appLockEnabled = v
                            stepError = nil
                        }
                    ))
                    .font(.piks(.subheadline, weight: .semibold))
                    .tint(c.accent)

                    if appLockEnabled {
                        if hasExistingPin {
                            Label("Existing App Lock PIN will be reused", systemImage: "checkmark.circle.fill")
                                .font(.piks(.caption, weight: .medium))
                                .foregroundStyle(c.success)
                        } else {
                            PiksPinField("Choose 4–6 digit PIN", text: $appLockPin)
                                .onChange(of: appLockPin) { _, _ in stepError = nil }
                            PiksPinField("Confirm PIN", text: $confirmAppLockPin)
                                .onChange(of: confirmAppLockPin) { _, _ in stepError = nil }
                            if !confirmAppLockPin.isEmpty && appLockPin != confirmAppLockPin {
                                Text("PINs do not match")
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.danger)
                            }
                        }
                        if vm.container.appLockManager.canUseBiometrics() {
                            Toggle("Unlock with \(vm.container.appLockManager.biometryDisplayName())", isOn: $biometricEnabled)
                                .font(.piks(.subheadline)).tint(c.accent)
                        }
                    }
                }
            }
        }
    }

    private var smartSearchStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            wizardIllustration(primary: "sparkles", secondary: "magnifyingglass", accent: "lock.shield.fill", tint: c.accent)

            PiksCard {
                HStack(spacing: 8) {
                    Text("Smart Private Search")
                        .font(.piks(.title3, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("OPTIONAL")
                        .font(.piks(.caption2, weight: .bold))
                        .foregroundStyle(c.accentInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(c.accentSoft)
                        .clipShape(Capsule())
                }
                Text("Find photos and videos by what's in them — like \"sunset\", \"receipt\", \"cat\", or words & QR codes inside screenshots. Everything runs 100% on your iPhone with no cloud AI, no tracking, and zero keyword blocks.")
                    .font(.piks(.subheadline))
                    .foregroundStyle(c.muted)

                Toggle("Enable On-Device Smart Search", isOn: $smartSearchEnabled)
                    .font(.piks(.subheadline, weight: .semibold))
                    .tint(c.accent)

                if smartSearchEnabled {
                    Toggle("Download AI model on Wi-Fi only (~110 MB)", isOn: $smartSearchWifiOnly)
                        .font(.piks(.subheadline))
                        .tint(c.accent)

                    VStack(alignment: .leading, spacing: 6) {
                        Label("Runs locally on Apple Neural Engine (MobileCLIP-S0 + offline text OCR)", systemImage: "cpu")
                            .font(.piks(.caption))
                            .foregroundStyle(c.muted)
                        Label("Encrypted search index syncs privately across your devices", systemImage: "lock.fill")
                            .font(.piks(.caption))
                            .foregroundStyle(c.muted)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    Text("You can turn Smart Private Search on or remove its model anytime in Settings → Security & Privacy.")
                        .font(.piks(.caption))
                        .foregroundStyle(c.muted)
                }
            }
        }
    }
}

private struct AnimatedWizardIllustration: View {
    @Environment(\.piksColors) private var c
    let primary: String
    let secondary: String
    let accent: String
    let tint: Color

    @State private var appeared = false
    @State private var floatUp = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(c.isDark ? 0.22 : 0.13), c.surfaceRaised],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint.opacity(0.24), lineWidth: 1))

            Circle()
                .stroke(tint.opacity(pulse ? 0.08 : 0.22), lineWidth: 1.5)
                .frame(width: pulse ? 148 : 116, height: pulse ? 148 : 116)

            Circle()
                .fill(tint.opacity(pulse ? 0.12 : 0.06))
                .frame(width: 114, height: 114)

            HStack(spacing: 18) {
                Image(systemName: secondary)
                    .font(.piks(.title3))
                    .foregroundStyle(c.muted)
                    .frame(width: 40, height: 40)
                    .background(c.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(c.border, lineWidth: 1))
                    .offset(y: floatUp ? 3 : -3)
                    .scaleEffect(appeared ? 1.0 : 0.78)

                Image(systemName: primary)
                    .font(.piks(28, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.28), lineWidth: 2))
                    .shadow(color: tint.opacity(0.32), radius: 10, y: 4)
                    .offset(y: floatUp ? -4 : 4)
                    .scaleEffect(appeared ? 1.0 : 0.72)

                Image(systemName: accent)
                    .font(.piks(.title3))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(c.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(c.border, lineWidth: 1))
                    .offset(y: floatUp ? 3 : -3)
                    .scaleEffect(appeared ? 1.0 : 0.78)
            }
        }
        .frame(height: 114)
        .clipped()
        .onAppear {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 2.3).repeatForever(autoreverses: true)) {
                floatUp = true
            }
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
