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

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let rec = recoveryKey {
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
            .navigationTitle("Set Up Vault")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(submitting || recoveryKey != nil)
            .toolbar {
                if recoveryKey == nil {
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

// MARK: - Vault Unlock Sheet

public struct VaultUnlockSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var useRecoveryKey = false
    @State private var passphrase = ""
    @State private var recoveryKey = ""
    @State private var enableBiometricsAfter = false
    @State private var submitting = false
    @State private var errorMessage: String? = nil

    private var canBioUnlock: Bool {
        vm.vault.biometricVaultEnabled && vm.container.appLockManager.canUseBiometrics()
    }

    private var canEnrollBio: Bool {
        !vm.vault.biometricVaultEnabled && vm.container.appLockManager.canUseBiometrics()
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PiksCard {
                        if canBioUnlock {
                            PiksSecondaryButton(
                                title: "Unlock with \(vm.container.appLockManager.biometryDisplayName())",
                                icon: vm.container.appLockManager.biometryDisplayName() == "Face ID" ? "faceid" : "touchid"
                            ) {
                                Task { await unlockWithBiometrics() }
                            }
                        }

                        Picker("Mode", selection: $useRecoveryKey) {
                            Text("Passphrase").tag(false)
                            Text("Recovery Key").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .disabled(submitting)

                        Text("Your Master Key stays in memory only and auto-locks automatically.")
                            .font(.piks(12.5))
                            .foregroundStyle(c.muted)

                        if useRecoveryKey {
                            PiksTextField("XXXX-XXXX-XXXX-...", text: $recoveryKey, leadingIcon: "key")
                                .onSubmit {
                                    if !recoveryKey.trimmingCharacters(in: .whitespaces).isEmpty && !submitting {
                                        Task { await performUnlock() }
                                    }
                                }
                        } else {
                            PiksPasswordField("Vault passphrase", text: $passphrase) {
                                if !passphrase.isEmpty && !submitting {
                                    Task { await performUnlock() }
                                }
                            }
                            if canEnrollBio {
                                Toggle(
                                    "Enable \(vm.container.appLockManager.biometryDisplayName()) unlock next time",
                                    isOn: $enableBiometricsAfter
                                )
                                .font(.piks(13))
                                .tint(c.accent)
                                .disabled(submitting)
                            }
                        }

                        if let err = errorMessage {
                            Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                        }

                        PiksPrimaryButton(
                            title: submitting ? "Deriving Key…" : "Unlock Vault",
                            icon: "lock.open.fill",
                            loading: submitting,
                            disabled: useRecoveryKey ? recoveryKey.trimmingCharacters(in: .whitespaces).isEmpty : passphrase.isEmpty
                        ) {
                            Task { await performUnlock() }
                        }
                    }
                }
                .padding(16)
            }
            .background(c.canvas)
            .navigationTitle("Unlock Vault")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(submitting)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(submitting)
                }
            }
        }
    }

    private func performUnlock() async {
        guard !submitting else { return }
        submitting = true
        errorMessage = nil
        do {
            if useRecoveryKey {
                try await vm.vault.unlockWithRecoveryKey(recoveryKey)
            } else {
                try await vm.vault.unlockWithPassphrase(passphrase)
            }
            let enrollBio = !useRecoveryKey && enableBiometricsAfter
            submitting = false
            // Close sheet first so SwiftUI dismisses cleanly without animation contention
            vm.showVaultUnlock = false
            dismiss()
            vm.onVaultUnlocked(enableBiometrics: enrollBio)
            vm.showToast("Vault unlocked")
        } catch {
            submitting = false
            errorMessage = error.localizedDescription
        }
    }

    private func unlockWithBiometrics() async {
        guard !submitting else { return }
        let authed = await vm.container.appLockManager.authenticateBiometrics(reason: "Unlock Piks Vault")
        guard authed else { return }
        let ok = await vm.vault.unlockFromBiometricVault()
        if ok {
            vm.container.appLockManager.playUnlockChime()
            vm.showVaultUnlock = false
            dismiss()
            vm.onVaultUnlocked()
            vm.showToast("Vault unlocked")
        } else {
            errorMessage = "Biometric Vault key unavailable. Enter passphrase."
        }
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
