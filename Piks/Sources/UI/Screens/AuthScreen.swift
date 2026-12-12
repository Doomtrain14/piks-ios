import SwiftUI
import PiksCore

/// Single-card Auth Screen matching Android AuthScreen.kt 1:1:
/// - Radial accent gradient backdrop + top-right Light/Dark theme toggle
/// - Unified card: Server URL + Check Server status row, segmented Sign in / Create account bar,
///   First-run Admin privilege banner, Confirm Password + 8-char client-side validation
/// - Bottom trust chips (Zero-Knowledge, Self-Hosted, Auto-Backup)
public struct AuthScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var urlInput: String = ""
    @State private var mode: String = "login"
    @State private var username: String = ""
    @State private var displayName: String = ""
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var localError: String? = nil

    private var needsSetup: Bool {
        vm.setupStatus?.needsSetup == true
    }

    private var allowRegistration: Bool {
        vm.setupStatus?.allowRegistration == true
    }

    private var effectiveMode: String {
        needsSetup ? "register" : mode
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            // Radial accent gradient backdrop over canvas
            ZStack {
                c.canvas
                RadialGradient(
                    colors: [
                        c.accent.opacity(c.isDark ? 0.18 : 0.11),
                        Color.clear,
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: 460
                )
            }
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 48)

                    VStack(spacing: 0) {
                        AnimatedPiksLogo(size: 66, continuousPulse: vm.authSubmitting)
                        Spacer().frame(height: 14)
                        Text("piks")
                            .font(.piks(36, weight: .bold))
                            .foregroundStyle(c.ink)
                        Spacer().frame(height: 6)
                        Text(
                            needsSetup
                                ? "Create your administrator account to initialize your private vault."
                                : "Sign in to access your private photo and video gallery."
                        )
                        .font(.piks(14))
                        .foregroundStyle(c.muted)
                        .multilineTextAlignment(.center)

                        Spacer().frame(height: 24)

                        PiksCard {
                            VStack(alignment: .leading, spacing: 14) {
                                // Server URL + Check Server row
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Piks Server URL")
                                        .font(.piks(12, weight: .medium))
                                        .foregroundStyle(c.muted)
                                    PiksTextField(
                                        "https://photos.example.com or http://10.x.x.x:8080",
                                        text: $urlInput,
                                        keyboard: .URL
                                    )
                                    .disabled(vm.authSubmitting || vm.serverConnecting)
                                    .onSubmit {
                                        Task { await vm.connectServer(urlInput) }
                                    }

                                    HStack {
                                        if vm.serverConnected {
                                            HStack(spacing: 6) {
                                                Image(systemName: "checkmark.circle")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundStyle(c.success)
                                                Text("Server reachable")
                                                    .font(.piks(12, weight: .medium))
                                                    .foregroundStyle(c.success)
                                            }
                                        } else {
                                            HStack(spacing: 6) {
                                                Image(systemName: "server.rack")
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(c.subtle)
                                                Text("Self-hosted endpoint")
                                                    .font(.piks(12, weight: .medium))
                                                    .foregroundStyle(c.subtle)
                                            }
                                        }

                                        Spacer()

                                        Button {
                                            PiksHaptics.tap()
                                            Task { await vm.connectServer(urlInput) }
                                        } label: {
                                            Text(vm.serverConnecting ? "Checking…" : "Check Server")
                                                .font(.piks(12.5, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                .padding(.horizontal, 12)
                                                .frame(height: 36)
                                                .background(c.surfaceSubtle)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.borderStrong, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.serverConnecting)
                                        .opacity(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.serverConnecting ? 0.55 : 1)
                                    }

                                    if let err = vm.serverError, !err.isEmpty {
                                        errorBanner(err)
                                    }
                                }

                                // Segmented Sign in / Create account bar
                                if !needsSetup && allowRegistration {
                                    PiksSegmentedBar(
                                        options: [("login", "Sign in"), ("register", "Create account")],
                                        selected: effectiveMode
                                    ) { next in
                                        mode = next
                                        localError = nil
                                        vm.authError = nil
                                    }
                                }

                                // First-run Admin privilege callout
                                if needsSetup {
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "shield")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(c.accent)
                                        Text("First-run setup: this account receives Administrator privileges.")
                                            .font(.piks(12.5))
                                            .foregroundStyle(c.accentInk)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(c.accentSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(c.accent.opacity(0.25), lineWidth: 1)
                                    )
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Username")
                                        .font(.piks(12, weight: .medium))
                                        .foregroundStyle(c.muted)
                                    PiksTextField("e.g. alex", text: $username)
                                        .disabled(vm.authSubmitting)
                                }

                                if effectiveMode == "register" {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Display name (optional)")
                                            .font(.piks(12, weight: .medium))
                                            .foregroundStyle(c.muted)
                                        PiksTextField("Alex Rivera", text: $displayName, autocapitalization: .words)
                                            .disabled(vm.authSubmitting)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Password")
                                        .font(.piks(12, weight: .medium))
                                        .foregroundStyle(c.muted)
                                    PiksPasswordField("At least 8 characters", text: $password) {
                                        if effectiveMode == "login" { submitAuth() }
                                    }
                                    .disabled(vm.authSubmitting)
                                }

                                if effectiveMode == "register" {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Confirm password")
                                            .font(.piks(12, weight: .medium))
                                            .foregroundStyle(c.muted)
                                        PiksPasswordField("Repeat password", text: $confirmPassword) {
                                            submitAuth()
                                        }
                                        .disabled(vm.authSubmitting)
                                    }
                                }

                                if let displayErr = localError ?? vm.authError, !displayErr.isEmpty {
                                    errorBanner(displayErr)
                                }

                                PiksPrimaryButton(
                                    title: submitButtonTitle,
                                    loading: vm.authSubmitting,
                                    disabled: urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        || password.isEmpty
                                ) {
                                    PiksHaptics.tap()
                                    submitAuth()
                                }
                            }
                        }

                        Spacer().frame(height: 20)

                        // Bottom trust strip matching Android & Web AuthPage
                        HStack(spacing: 16) {
                            trustChip(icon: "shield", label: "Zero-Knowledge")
                            trustChip(icon: "externaldrive", label: "Self-Hosted")
                            trustChip(icon: "icloud.and.arrow.up", label: "Auto-Backup")
                        }
                    }
                    .frame(maxWidth: 420)

                    Spacer(minLength: 28)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
            }

            // Top-right theme toggle matching Android & Web AuthPage
            Button {
                PiksHaptics.tap()
                vm.toggleLightDarkTheme()
            } label: {
                Image(systemName: c.isDark ? "sun.max" : "moon")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(c.muted)
                    .frame(width: 38, height: 38)
                    .background(c.surface.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel("Toggle theme")
        }
        .onAppear {
            if urlInput.isEmpty {
                urlInput = vm.serverUrl.isEmpty ? "https://" : vm.serverUrl
            }
            if needsSetup { mode = "register" }
        }
        .onChange(of: needsSetup) { _, needs in
            if needs { mode = "register" }
        }
    }

    private var submitButtonTitle: String {
        if vm.authSubmitting { return "Please wait…" }
        if needsSetup { return "Create administrator account" }
        if effectiveMode == "register" { return "Create account" }
        return "Sign in to piks"
    }

    private func submitAuth() {
        guard !vm.authSubmitting else { return }
        localError = nil
        let cleanUrl = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUrl.isEmpty, !cleanUser.isEmpty, !password.isEmpty else { return }

        if effectiveMode == "register" {
            if password.count < 8 {
                localError = "Password must be at least 8 characters long"
                PiksHaptics.error()
                return
            }
            if password != confirmPassword {
                localError = "Passwords do not match"
                PiksHaptics.error()
                return
            }
            Task {
                await vm.register(
                    serverUrl: cleanUrl,
                    username: cleanUser,
                    displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: password
                )
            }
        } else {
            Task {
                await vm.login(serverUrl: cleanUrl, username: cleanUser, password: password)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.piks(12.5, weight: .medium))
            .foregroundStyle(c.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(c.dangerSoft)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(c.danger.opacity(0.25), lineWidth: 1)
            )
    }

    private func trustChip(icon: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(c.subtle)
            Text(label)
                .font(.piks(11, weight: .medium))
                .foregroundStyle(c.subtle)
        }
    }
}
