import SwiftUI
import PiksCore

public struct AuthScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var urlInput: String = ""
    @State private var username: String = ""
    @State private var displayName: String = ""
    @State private var password: String = ""
    @State private var isRegisterMode: Bool = false

    public var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 36)

                VStack(spacing: 10) {
                    PiksShutterLogo(size: 56)
                    Text("Piks")
                        .font(.piks(32, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("Private. Fast. Simple.")
                        .font(.piks(14, weight: .medium))
                        .foregroundStyle(c.muted)
                }

                if !vm.serverConnected {
                    PiksCard {
                        Text("Connect to Piks Server")
                            .font(.piks(16, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text("Enter the URL of your self-hosted Piks instance (HTTPS or local LAN/VPN HTTP).")
                            .font(.piks(13))
                            .foregroundStyle(c.muted)

                        PiksTextField(
                            "https://piks.example.com",
                            text: $urlInput,
                            keyboard: .URL,
                            leadingIcon: "server.rack"
                        )
                        .onSubmit { Task { await vm.connectServer(urlInput) } }

                        if let err = vm.serverError {
                            Text(err)
                                .font(.piks(12.5, weight: .medium))
                                .foregroundStyle(c.danger)
                        }

                        PiksPrimaryButton(
                            title: vm.serverConnecting ? "Connecting..." : "Connect",
                            icon: "link",
                            loading: vm.serverConnecting,
                            disabled: urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            Task { await vm.connectServer(urlInput) }
                        }
                    }
                } else {
                    PiksCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(authHeaderTitle)
                                    .font(.piks(17, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text(vm.serverUrl)
                                    .font(.piks(12))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Change") {
                                vm.disconnectServer()
                            }
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.accent)
                        }

                        PiksTextField("Username", text: $username, leadingIcon: "person")

                        if effectiveRegisterMode {
                            PiksTextField("Display name (optional)", text: $displayName, autocapitalization: .words, leadingIcon: "person.text.rectangle")
                        }

                        PiksPasswordField("Password", text: $password) {
                            guard !username.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !vm.authSubmitting else { return }
                            Task {
                                if effectiveRegisterMode {
                                    await vm.register(username: username, displayName: displayName, password: password)
                                } else {
                                    await vm.login(username: username, password: password)
                                }
                            }
                        }

                        if let err = vm.authError {
                            Text(err)
                                .font(.piks(12.5, weight: .medium))
                                .foregroundStyle(c.danger)
                        }

                        PiksPrimaryButton(
                            title: effectiveRegisterMode ? "Create Account" : "Sign In",
                            icon: effectiveRegisterMode ? "person.badge.plus" : "arrow.right.circle",
                            loading: vm.authSubmitting,
                            disabled: username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty
                        ) {
                            Task {
                                if effectiveRegisterMode {
                                    await vm.register(username: username, displayName: displayName, password: password)
                                } else {
                                    await vm.login(username: username, password: password)
                                }
                            }
                        }

                        if vm.setupStatus?.allowRegistration == true && vm.setupStatus?.needsSetup != true {
                            Button {
                                isRegisterMode.toggle()
                                vm.authError = nil
                            } label: {
                                Text(isRegisterMode ? "Already have an account? Sign In" : "Need an account? Register")
                                    .font(.piks(13, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer(minLength: 24)
            }
            .padding(20)
            .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(c.canvas.ignoresSafeArea())
        .onAppear {
            if urlInput.isEmpty {
                urlInput = vm.serverUrl.isEmpty ? "https://" : vm.serverUrl
            }
        }
    }

    private var effectiveRegisterMode: Bool {
        (vm.setupStatus?.needsSetup == true) || isRegisterMode
    }

    private var authHeaderTitle: String {
        if vm.setupStatus?.needsSetup == true { return "Create Admin Account" }
        return isRegisterMode ? "Create Account" : "Sign In"
    }
}
