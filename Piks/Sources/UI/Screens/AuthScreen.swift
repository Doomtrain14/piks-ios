import AuthenticationServices
import CryptoKit
import SwiftUI
import PiksCore

/// Single-card Auth Screen with Sanka-inspired Piks Cloud vs Self-Host selector:
/// - Piks Cloud (configurable endpoint, never shown in UI) with Apple ID Sign-In (1 GB free storage) + username auth
/// - Self-Host mode with custom server URL + Check Server status row
public struct AuthScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var hostingMode: String = "cloud"
    @State private var customUrlInput: String = ""
    @State private var mode: String = "login"
    @State private var username: String = ""
    @State private var displayName: String = ""
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var localError: String? = nil
    @State private var appleNonce: String = ""

    private var activeServerUrl: String {
        hostingMode == "cloud"
            ? PiksCoreInfo.defaultCloudURL
            : customUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedCustomUrl: String {
        SettingsStore.normalizeServerUrl(customUrlInput)
    }

    private var activeNormalizedUrl: String {
        hostingMode == "cloud"
            ? SettingsStore.normalizeServerUrl(PiksCoreInfo.defaultCloudURL)
            : normalizedCustomUrl
    }

    private var isCurrentServerChecked: Bool {
        vm.serverConnected && !vm.lastCheckedServerUrl.isEmpty && vm.lastCheckedServerUrl == activeNormalizedUrl
    }

    private var activeSetupStatus: SetupStatusResponse? {
        if hostingMode == "cloud" || isCurrentServerChecked ||
            (!PiksCoreInfo.isCloudServerURL(vm.serverUrl) && vm.serverUrl == normalizedCustomUrl) {
            return vm.setupStatus
        }
        return nil
    }

    private var needsSetup: Bool {
        activeSetupStatus?.needsSetup == true
    }

    private var allowRegistration: Bool {
        activeSetupStatus?.allowRegistration == true
    }

    private var isInviteOnly: Bool {
        activeSetupStatus != nil && !needsSetup && !allowRegistration
    }

    private var showAppleSignIn: Bool {
        !needsSetup && allowRegistration && (
            activeSetupStatus?.oauthProviders.contains("apple") == true || hostingMode == "cloud"
        )
    }

    private var showGoogleSignIn: Bool {
        !needsSetup && allowRegistration && (
            activeSetupStatus?.oauthProviders.contains("google") == true ||
                !(activeSetupStatus?.googleIosClientId ?? "").isEmpty ||
                !GoogleOAuthSession.bundledIOSClientID.isEmpty ||
                hostingMode == "cloud"
        )
    }

    private var effectiveMode: String {
        if needsSetup { return "register" }
        if !allowRegistration { return "login" }
        return mode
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
                                // Piks Cloud vs Self-Host selector (cloud URL is never shown anywhere)
                                VStack(alignment: .leading, spacing: 8) {
                                    PiksSegmentedBar(
                                        options: [("cloud", "Piks Cloud"), ("self_host", "Self-Host")],
                                        selected: hostingMode
                                    ) { next in
                                        PiksHaptics.tap()
                                        hostingMode = next
                                        localError = nil
                                        vm.authError = nil
                                        vm.serverError = nil
                                        if next == "cloud" {
                                            Task { await vm.connectServer(PiksCoreInfo.defaultCloudURL) }
                                        }
                                    }

                                    if hostingMode == "cloud" {
                                        HStack(spacing: 10) {
                                            Image(systemName: vm.serverConnected ? "checkmark.circle.fill" : "icloud.fill")
                                                .font(.piks(16, weight: .semibold))
                                                .foregroundStyle(vm.serverConnected ? c.success : c.accent)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(
                                                    vm.serverConnecting
                                                        ? "Connecting to Piks Cloud…"
                                                        : (vm.serverConnected ? "Piks Cloud Ready" : "Piks Cloud")
                                                )
                                                .font(.piks(12.5, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                Text(vm.setupStatus?.freeQuotaSubtitle() ?? "Includes free encrypted storage")
                                                    .font(.piks(11.5))
                                                    .foregroundStyle(c.muted)
                                            }
                                            Spacer()
                                            if !vm.serverConnected && !vm.serverConnecting {
                                                Button("Retry") {
                                                    PiksHaptics.tap()
                                                    Task { await vm.connectServer(PiksCoreInfo.defaultCloudURL) }
                                                }
                                                .font(.piks(12, weight: .semibold))
                                                .foregroundStyle(c.accent)
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(c.surfaceSubtle)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                                    } else {
                                        Text("Self-Hosted Server URL")
                                            .font(.piks(12, weight: .medium))
                                            .foregroundStyle(c.muted)
                                        PiksTextField(
                                            "https://photos.example.com or http://10.x.x.x:8080",
                                            text: $customUrlInput,
                                            keyboard: .URL
                                        )
                                        .disabled(vm.authSubmitting || vm.serverConnecting)
                                        .onSubmit {
                                            Task { await vm.connectServer(customUrlInput) }
                                        }

                                        HStack {
                                            if vm.serverConnecting {
                                                HStack(spacing: 8) {
                                                    ProgressView()
                                                        .controlSize(.small)
                                                        .tint(c.accent)
                                                    Text("Checking server…")
                                                        .font(.piks(12, weight: .medium))
                                                        .foregroundStyle(c.accent)
                                                }
                                            } else if isCurrentServerChecked {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.piks(14, weight: .semibold))
                                                        .foregroundStyle(c.success)
                                                    let latency = vm.serverCheckLatencyMs.map { " · \($0) ms" } ?? ""
                                                    Text("Server reachable\(latency)")
                                                        .font(.piks(12, weight: .semibold))
                                                        .foregroundStyle(c.success)
                                                }
                                            } else {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "server.rack")
                                                        .font(.piks(13))
                                                        .foregroundStyle(c.subtle)
                                                    Text("Tap Check Server to verify")
                                                        .font(.piks(12, weight: .medium))
                                                        .foregroundStyle(c.subtle)
                                                }
                                            }

                                            Spacer()

                                            Button {
                                                PiksHaptics.tap()
                                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                                localError = nil
                                                vm.authError = nil
                                                Task {
                                                    await vm.connectServer(customUrlInput)
                                                    if vm.serverConnected {
                                                        PiksHaptics.success()
                                                    } else {
                                                        PiksHaptics.error()
                                                    }
                                                }
                                            } label: {
                                                HStack(spacing: 6) {
                                                    if vm.serverConnecting {
                                                        ProgressView().controlSize(.mini).tint(c.ink)
                                                    }
                                                    Text(vm.serverConnecting ? "Checking…" : "Check Server")
                                                        .font(.piks(12.5, weight: .semibold))
                                                        .foregroundStyle(c.ink)
                                                }
                                                .padding(.horizontal, 12)
                                                .frame(height: 36)
                                                .background(c.surfaceSubtle)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.borderStrong, lineWidth: 1))
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(customUrlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.serverConnecting)
                                            .opacity(customUrlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.serverConnecting ? 0.55 : 1)
                                        }

                                        if !vm.serverConnecting && isCurrentServerChecked {
                                            HStack(spacing: 8) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.piks(15, weight: .semibold))
                                                    .foregroundStyle(c.success)
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text("Connected to Piks Server")
                                                        .font(.piks(12.5, weight: .bold))
                                                        .foregroundStyle(c.success)
                                                    Text(
                                                        needsSetup
                                                            ? "Ready for first-run administrator setup"
                                                            : (allowRegistration
                                                                ? "Sign in or create an account below"
                                                                : "Invite-only server · Sign in with an existing account")
                                                    )
                                                    .font(.piks(11.5))
                                                    .foregroundStyle(c.ink.opacity(0.85))
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 9)
                                            .background(c.successSoft)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.success.opacity(0.35), lineWidth: 1))
                                        }
                                    }

                                    if let err = vm.serverError, !err.isEmpty {
                                        errorBanner(err)
                                    }
                                }

                                // OAuth Sign-In (Apple & Google) — ONLY enabled when public self-registration is on
                                if (showAppleSignIn || showGoogleSignIn) && !needsSetup {
                                    VStack(spacing: 8) {
                                        if showAppleSignIn {
                                            SignInWithAppleButton(.continue) { request in
                                                vm.container.appLockManager.suppressNextLockOnce()
                                                let nonce = Self.randomURLSafeNonce()
                                                appleNonce = nonce
                                                request.requestedScopes = [.fullName, .email]
                                                request.nonce = Self.sha256Hex(nonce)
                                            } onCompletion: { result in
                                                switch result {
                                                case .success(let auth):
                                                    guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                                                          let tokenData = credential.identityToken,
                                                          let idToken = String(data: tokenData, encoding: .utf8) else {
                                                        localError = "Apple Sign-In did not return an identity token."
                                                        return
                                                    }
                                                    let formattedName = PersonNameComponentsFormatter()
                                                        .string(from: credential.fullName ?? PersonNameComponents())
                                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                                    let nonce = appleNonce
                                                    appleNonce = ""
                                                    Task {
                                                        await vm.signInWithApple(
                                                            serverUrl: activeServerUrl,
                                                            idToken: idToken,
                                                            nonce: nonce.isEmpty ? nil : nonce,
                                                            displayName: formattedName.isEmpty ? nil : formattedName
                                                        )
                                                    }
                                                case .failure(let error):
                                                    if let authErr = error as? ASAuthorizationError {
                                                        if authErr.code == .canceled {
                                                            return
                                                        }
                                                        if authErr.code == .unknown || authErr.code == .failed {
                                                            localError = "Sign in with Apple isn't active on this build yet. Enable Sign in with Apple on the App ID & regenerate the provisioning profile, or sign in with username below."
                                                            return
                                                        }
                                                    }
                                                    localError = error.localizedDescription
                                                }
                                            }
                                            .signInWithAppleButtonStyle(c.isDark ? .white : .black)
                                            .frame(height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .disabled(vm.authSubmitting)
                                        }

                                        if showGoogleSignIn {
                                            Button {
                                                PiksHaptics.tap()
                                                localError = nil
                                                vm.authError = nil
                                                Task {
                                                    await vm.signInWithGoogle(serverUrl: activeServerUrl)
                                                }
                                            } label: {
                                                HStack(spacing: 10) {
                                                    ZStack {
                                                        Circle()
                                                            .fill(Color(hex: 0x4285F4))
                                                            .frame(width: 20, height: 20)
                                                        Text("G")
                                                            .font(.piks(12, weight: .heavy))
                                                            .foregroundStyle(.white)
                                                    }
                                                    Text("Continue with Google")
                                                        .font(.piks(15, weight: .semibold))
                                                        .foregroundStyle(c.isDark ? Color(hex: 0x0F172A) : c.ink)
                                                }
                                                .frame(maxWidth: .infinity)
                                                .frame(height: 44)
                                                .background(c.isDark ? Color.white : c.surface)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(c.isDark ? Color.white.opacity(0.18) : c.borderStrong, lineWidth: 1)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(vm.authSubmitting)
                                        }

                                        HStack(spacing: 10) {
                                            Rectangle().fill(c.border).frame(height: 1)
                                            Text("or with username")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.subtle)
                                            Rectangle().fill(c.border).frame(height: 1)
                                        }
                                    }
                                }

                                // Segmented Sign in / Create account bar (ONLY when allowRegistration is on)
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

                                // Invite-only notice when public self-registration is disabled
                                if isInviteOnly {
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "lock.fill")
                                            .font(.piks(13.5, weight: .semibold))
                                            .foregroundStyle(c.subtle)
                                            .padding(.top, 1)
                                        Text("This server is set to invite-only. Sign in with an existing account or contact your administrator.")
                                            .font(.piks(12.5))
                                            .foregroundStyle(c.muted)
                                    }
                                    .padding(11)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(c.surfaceSubtle)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                                }

                                // First-run Admin privilege callout
                                if needsSetup {
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "shield")
                                            .font(.piks(16, weight: .semibold))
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
                                    disabled: activeServerUrl.isEmpty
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
                            trustChip(
                                icon: hostingMode == "cloud" ? "icloud" : "externaldrive",
                                label: hostingMode == "cloud" ? "Piks Cloud" : "Self-Hosted"
                            )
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
                    .font(.piks(16, weight: .medium))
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
            if PiksCoreInfo.isCloudServerURL(vm.serverUrl) {
                hostingMode = "cloud"
                customUrlInput = ""
                Task { await vm.connectServer(PiksCoreInfo.defaultCloudURL) }
            } else {
                hostingMode = "self_host"
                customUrlInput = vm.serverUrl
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
        if effectiveMode == "register" {
            return hostingMode == "cloud" ? "Create Piks Cloud account" : "Create account"
        }
        return hostingMode == "cloud" ? "Sign in to Piks Cloud" : "Sign in to piks"
    }

    private func submitAuth() {
        guard !vm.authSubmitting else { return }
        localError = nil
        let cleanUrl = activeServerUrl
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

    private static func randomURLSafeNonce(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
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
                .font(.piks(12))
                .foregroundStyle(c.subtle)
            Text(label)
                .font(.piks(11.5, weight: .medium))
                .foregroundStyle(c.subtle)
        }
    }
}
