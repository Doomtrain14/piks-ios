import SwiftUI
import UIKit
import PiksCore

// MARK: - Vault Setup Sheet

public struct VaultSetupSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var passphrase = ""
    @State private var confirmPassphrase = ""
    @State private var submitting = false
    @State private var errorMessage: String? = nil
    @State private var recoveryKey: String? = nil
    @State private var copied = false
    @State private var savedConfirmed = false

    private var effectiveRecoveryKey: String? {
        recoveryKey ?? vm.pendingRecoveryKey
    }

    private var isMandatory: Bool {
        effectiveRecoveryKey != nil || vm.isMandatoryVaultSetupActive
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let rec = effectiveRecoveryKey {
                        PiksCard {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(c.success)
                                Text("Save Your Recovery Key")
                                    .font(.piks(16, weight: .bold))
                                    .foregroundStyle(c.ink)
                            }
                            Text("Store this one-time Recovery Key in a password manager or offline safe. If you forget your passphrase, this is the ONLY way to recover your encrypted photos.")
                                .font(.piks(13))
                                .foregroundStyle(c.warning)

                            Text(rec)
                                .font(.system(.callout, design: .monospaced).weight(.semibold))
                                .foregroundStyle(c.ink)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .textSelection(.enabled)

                            PiksSecondaryButton(title: copied ? "Copied to Clipboard" : "Copy Recovery Key", icon: copied ? "checkmark" : "doc.on.doc") {
                                UIPasteboard.general.string = rec
                                copied = true
                            }

                            Toggle("I have safely stored my Recovery Key.", isOn: $savedConfirmed)
                                .font(.piks(13, weight: .medium))
                                .tint(c.accent)

                            PiksPrimaryButton(title: "Done", icon: "checkmark.circle", disabled: !savedConfirmed) {
                                vm.dismissPendingRecoveryKey()
                                vm.showVaultSetup = false
                                vm.onVaultUnlocked()
                                dismiss()
                            }
                        }
                    } else {
                        PiksCard {
                            Text("Zero-Knowledge Encryption Vault")
                                .font(.piks(16, weight: .bold))
                                .foregroundStyle(c.ink)
                            Text("Choose a strong Vault passphrase (at least 8 characters). Your master key is encrypted locally with Argon2id + AES-256-GCM before leaving your iPhone.")
                                .font(.piks(13))
                                .foregroundStyle(c.muted)

                            PiksPasswordField("Vault passphrase", text: $passphrase)
                            PiksPasswordField("Confirm passphrase", text: $confirmPassphrase) {
                                if passphrase.count >= 8 && passphrase == confirmPassphrase && !submitting {
                                    Task { await createVault() }
                                }
                            }

                            if let err = errorMessage {
                                Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                            }

                            PiksPrimaryButton(
                                title: submitting ? "Creating Vault…" : "Create Vault",
                                icon: "lock.shield",
                                loading: submitting,
                                disabled: passphrase.count < 8 || passphrase != confirmPassphrase
                            ) {
                                Task { await createVault() }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(c.canvas)
            .navigationTitle(effectiveRecoveryKey != nil ? "Recovery Key" : "Set Up Vault")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(submitting || isMandatory)
            .toolbar {
                if !isMandatory {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.disabled(submitting)
                    }
                }
            }
        }
    }

    private func createVault() async {
        submitting = true
        errorMessage = nil
        defer { submitting = false }
        do {
            recoveryKey = try await vm.vault.setupVault(passphrase: passphrase)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Vault Unlock Modal Overlay (Android AlertDialog parity, bypasses UIKit .sheet conflicts)

public struct VaultUnlockSheet: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var useRecoveryKey = false
    @State private var passphrase = ""
    @State private var recoveryKey = ""
    @State private var enableBiometricsAfter = false
    @State private var deviceHasBiometrics = false
    @State private var biometryName = "Face ID"

    private var hasLinkedAppLockBiometricVault: Bool {
        let lockCfg = vm.settings.appLockSettings
        return lockCfg.enabled && lockCfg.linkVaultUnlock && lockCfg.biometricEnabled && vm.vault.hasAppLockVaultLink()
    }

    private var canBioUnlock: Bool {
        deviceHasBiometrics && (vm.vault.biometricVaultEnabled || hasLinkedAppLockBiometricVault)
    }

    private var canEnrollBio: Bool {
        !vm.vault.biometricVaultEnabled && deviceHasBiometrics
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture {
                    if !vm.vaultUnlockSubmitting {
                        vm.cancelVaultUnlock()
                    }
                }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(c.warning)
                    Text("Unlock Encryption Vault")
                        .font(.piks(17, weight: .bold))
                        .foregroundStyle(c.ink)
                    Spacer()
                    Button {
                        vm.cancelVaultUnlock()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(c.muted)
                            .frame(width: 28, height: 28)
                            .background(c.surfaceSubtle)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                if canBioUnlock {
                    PiksSecondaryButton(
                        title: "Unlock with \(biometryName)",
                        icon: biometryName == "Face ID" ? "faceid" : "touchid"
                    ) {
                        vm.submitVaultBiometricUnlock()
                    }
                }

                Picker("Mode", selection: $useRecoveryKey) {
                    Text("Passphrase").tag(false)
                    Text("Recovery Key").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(vm.vaultUnlockSubmitting)

                Text("Your Master Key stays in memory only and auto-locks automatically.")
                    .font(.piks(12.5))
                    .foregroundStyle(c.muted)

                if useRecoveryKey {
                    PiksTextField("XXXX-XXXX-XXXX-...", text: $recoveryKey, leadingIcon: "key")
                        .onSubmit {
                            if !recoveryKey.trimmingCharacters(in: .whitespaces).isEmpty {
                                submit()
                            }
                        }
                } else {
                    PiksPasswordField("Vault passphrase", text: $passphrase) {
                        if !passphrase.isEmpty {
                            submit()
                        }
                    }
                    if canEnrollBio {
                        Toggle(
                            "Enable \(biometryName) unlock next time",
                            isOn: $enableBiometricsAfter
                        )
                        .font(.piks(13))
                        .tint(c.accent)
                        .disabled(vm.vaultUnlockSubmitting)
                    }
                }

                if let err = vm.vaultUnlockError {
                    Text(err)
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.danger)
                }

                HStack(spacing: 10) {
                    PiksSecondaryButton(title: "Cancel") {
                        vm.cancelVaultUnlock()
                    }
                    .frame(maxWidth: 110)

                    PiksPrimaryButton(
                        title: vm.vaultUnlockSubmitting ? (vm.vaultUnlockStage ?? "Deriving Key…") : "Unlock",
                        icon: "lock.open.fill",
                        loading: vm.vaultUnlockSubmitting,
                        disabled: useRecoveryKey ? recoveryKey.trimmingCharacters(in: .whitespaces).isEmpty : passphrase.isEmpty
                    ) {
                        submit()
                    }
                }
            }
            .padding(18)
            .background(c.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.borderStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
            .padding(.horizontal, 20)
            .frame(maxWidth: 420)
        }
        .onAppear {
            deviceHasBiometrics = vm.container.appLockManager.canUseBiometrics()
            biometryName = vm.container.appLockManager.biometryDisplayName()
        }
    }

    private func submit() {
        vm.submitVaultUnlock(
            useRecoveryKey: useRecoveryKey,
            passphrase: passphrase,
            recoveryKey: recoveryKey,
            enableBiometricsAfter: enableBiometricsAfter
        )
    }
}

// MARK: - Rotate Vault Passphrase Sheet

public struct VaultRotatePassphraseSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var newPassphrase = ""
    @State private var confirmPassphrase = ""
    @State private var submitting = false
    @State private var errorMessage: String? = nil

    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                PiksCard {
                    Text("Re-wrap your Master Key with a new passphrase. Your encrypted photos and videos do not need to be re-encrypted.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    PiksPasswordField("New Vault passphrase (8+ chars)", text: $newPassphrase)
                    PiksPasswordField("Confirm new passphrase", text: $confirmPassphrase)

                    if let err = errorMessage {
                        Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                    }

                    PiksPrimaryButton(
                        title: submitting ? "Updating..." : "Update Passphrase",
                        icon: "key.horizontal",
                        loading: submitting,
                        disabled: newPassphrase.count < 8 || newPassphrase != confirmPassphrase
                    ) {
                        Task {
                            submitting = true
                            errorMessage = nil
                            do {
                                try await vm.vault.rotatePassphrase(newPassphrase: newPassphrase)
                                vm.showToast("Vault passphrase updated")
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                            submitting = false
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle("Change Vault Passphrase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Password Confirmation Sheet (Permanent Delete / Empty Trash)

public struct PasswordConfirmSheet: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let request: PasswordPromptRequest

    @State private var password = ""

    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                PiksCard {
                    Text(request.title)
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text(request.description)
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    PiksPasswordField("Account password", text: $password)

                    if let err = vm.passwordPromptError {
                        Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                    }

                    PiksPrimaryButton(
                        title: request.confirmLabel,
                        icon: "trash.fill",
                        loading: vm.passwordPromptSubmitting,
                        danger: true,
                        disabled: password.isEmpty
                    ) {
                        Task {
                            vm.passwordPromptSubmitting = true
                            vm.passwordPromptError = nil
                            do {
                                try await request.onVerify(password)
                                vm.passwordPrompt = nil
                            } catch {
                                vm.passwordPromptError = error.localizedDescription
                            }
                            vm.passwordPromptSubmitting = false
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(c.canvas)
            .navigationTitle("Confirm Action")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { vm.passwordPrompt = nil }
                }
            }
        }
    }
}
