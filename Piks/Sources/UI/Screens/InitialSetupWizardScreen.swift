import SwiftUI
import PiksCore

/// Guided 4-step Initial Setup Wizard matching Android's InitialSetupWizardScreen 1:1:
/// Step 1: Encryption Vault
/// Step 2: Auto Backup
/// Step 3: Storage Quality (Storage Saver vs Original)
/// Step 4: App Lock & Face ID / Touch ID
public struct InitialSetupWizardScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var step: Int = 0
    @State private var encryptByDefault = false
    @State private var autoBackupEnabled = false
    @State private var wifiOnly = true
    @State private var includeVideos = true
    @State private var encryptAutoBackup = false
    @State private var encryptAutoBackupTouched = false
    @State private var uploadQuality: UploadQuality = .storageSaver
    @State private var storageSaverTarget: StorageSaverTarget = .imagesOnly
    @State private var appLockEnabled = false
    @State private var appLockPin = ""
    @State private var confirmAppLockPin = ""
    @State private var biometricEnabled = false
    @State private var linkVaultUnlock = true
    @State private var biometricVaultUnlock = false
    @State private var stepError: String? = nil

    private var hasExistingPin: Bool {
        vm.container.appLockManager.hasPin()
    }

    private var hasActiveAppLock: Bool {
        vm.settings.appLockSettings.enabled && hasExistingPin
    }

    private var vaultRelevant: Bool {
        encryptByDefault || vm.vault.status != .notSetup
    }

    private let stepTitles = ["Encryption Vault", "Auto Backup", "Upload Quality", "App Lock"]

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
                        Task { await vm.skipInitialSetup() }
                    }
                    .font(.piks(13, weight: .semibold))
                    .foregroundStyle(c.muted)
                }

                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule()
                            .fill(i <= step ? c.accent : c.surfaceSubtle)
                            .frame(height: 5)
                    }
                }
                Text("Step \(step + 1) of 4 · \(stepTitles[step])")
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
                if step < 3 {
                    PiksPrimaryButton(title: "Continue", icon: "chevron.right") {
                        PiksHaptics.tap()
                        if step == 0 && encryptByDefault && vm.vault.status == .notSetup {
                            stepError = "Set up your Encryption Vault first, or turn off default encryption to continue."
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
                        Task {
                            await vm.completeInitialSetup(InitialSetupConfig(
                                encryptByDefault: encryptByDefault,
                                autoBackupEnabled: autoBackupEnabled,
                                wifiOnly: wifiOnly,
                                includeVideos: includeVideos,
                                encryptAutoBackup: encryptAutoBackup,
                                uploadQuality: uploadQuality,
                                storageSaverTarget: storageSaverTarget,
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
            encryptByDefault = vm.user?.encryptByDefault ?? false
            encryptAutoBackup = encryptByDefault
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
        .onChange(of: vm.vault.status) { _, st in
            if st == .unlocked {
                stepError = nil
            }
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

            Toggle("Encrypt new uploads by default", isOn: $encryptByDefault)
                .font(.piks(14, weight: .medium))
                .tint(c.accent)

            if vm.vault.status == .notSetup {
                PiksPrimaryButton(title: "Set Up Vault Now", icon: "key.fill") {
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
            Text("Keep your iPhone photo library backed up privately to your Piks server.")
                .font(.piks(13))
                .foregroundStyle(c.muted)

            Toggle("Enable Auto Backup", isOn: $autoBackupEnabled)
                .font(.piks(14, weight: .semibold))
                .tint(c.accent)

            if autoBackupEnabled {
                Divider().background(c.border)
                Toggle("Wi-Fi only", isOn: $wifiOnly).font(.piks(13.5)).tint(c.accent)
                Toggle("Include videos", isOn: $includeVideos).font(.piks(13.5)).tint(c.accent)
                if vaultRelevant {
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
