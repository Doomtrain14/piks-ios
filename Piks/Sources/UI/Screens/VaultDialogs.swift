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

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let rec = recoveryKey {
                        PiksCard {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(c.success)
                                Text("Vault Initialized!")
                                    .font(.piks(16, weight: .bold))
                                    .foregroundStyle(c.ink)
                            }
                            Text("Save this Recovery Key somewhere safe (e.g. a password manager). Piks never sees your passphrase — without it or this Recovery Key, encrypted media cannot be recovered.")
                                .font(.piks(13))
                                .foregroundStyle(c.muted)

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

                            PiksPrimaryButton(title: "I've Saved My Recovery Key", icon: "checkmark.circle") {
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
                            PiksPasswordField("Confirm passphrase", text: $confirmPassphrase)

                            if let err = errorMessage {
                                Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                            }

                            PiksPrimaryButton(
                                title: submitting ? "Deriving Keys..." : "Create Vault",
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
            .toolbar {
                if recoveryKey == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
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
    @State private var submitting = false
    @State private var errorMessage: String? = nil

    private var canBioUnlock: Bool {
        vm.vault.biometricVaultEnabled && vm.container.appLockManager.canUseBiometrics()
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PiksCard {
                        Text(useRecoveryKey ? "Unlock with Recovery Key" : "Unlock Encryption Vault")
                            .font(.piks(16, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text("Your Master Key stays in memory only and auto-locks automatically.")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)

                        if useRecoveryKey {
                            PiksTextField("XXXX-XXXX-XXXX-...", text: $recoveryKey, leadingIcon: "key")
                        } else {
                            PiksPasswordField("Vault passphrase", text: $passphrase)
                        }

                        if let err = errorMessage {
                            Text(err).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.danger)
                        }

                        PiksPrimaryButton(
                            title: submitting ? "Unlocking..." : "Unlock Vault",
                            icon: "lock.open.fill",
                            loading: submitting,
                            disabled: useRecoveryKey ? recoveryKey.trimmingCharacters(in: .whitespaces).isEmpty : passphrase.isEmpty
                        ) {
                            Task { await performUnlock() }
                        }

                        if canBioUnlock {
                            PiksSecondaryButton(
                                title: "Unlock with \(vm.container.appLockManager.biometryDisplayName())",
                                icon: vm.container.appLockManager.biometryDisplayName() == "Face ID" ? "faceid" : "touchid"
                            ) {
                                Task { await unlockWithBiometrics() }
                            }
                        }

                        Button {
                            useRecoveryKey.toggle()
                            errorMessage = nil
                        } label: {
                            Text(useRecoveryKey ? "Use Vault passphrase instead" : "Forgot passphrase? Use Recovery Key")
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(c.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(c.canvas)
            .navigationTitle("Unlock Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func performUnlock() async {
        submitting = true
        errorMessage = nil
        defer { submitting = false }
        do {
            if useRecoveryKey {
                try await vm.vault.unlockWithRecoveryKey(recoveryKey)
            } else {
                try await vm.vault.unlockWithPassphrase(passphrase)
            }
            vm.onVaultUnlocked()
            vm.showToast("Vault unlocked")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func unlockWithBiometrics() async {
        let authed = await vm.container.appLockManager.authenticateBiometrics(reason: "Unlock Piks Vault")
        guard authed else { return }
        let ok = await vm.vault.unlockFromBiometricVault()
        if ok {
            vm.onVaultUnlocked()
            vm.showToast("Vault unlocked")
            dismiss()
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
