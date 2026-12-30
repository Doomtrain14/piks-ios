import SwiftUI
import PiksCore

public struct AppLockScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var enteredPin: String = ""
    @State private var errorMessage: String? = nil
    @State private var shakeOffset: CGFloat = 0
    @State private var unlockedAnim: Bool = false
    @State private var bioRunning: Bool = false

    private var expectedLen: Int {
        let saved = vm.container.appLockManager.getPinLength()
        return (4...6).contains(saved) ? saved : 0
    }

    private var canBio: Bool {
        vm.settings.appLockSettings.biometricEnabled && vm.container.appLockManager.canUseBiometrics()
    }

    public var body: some View {
        ZStack {
            c.canvas
                .ignoresSafeArea()
                .opacity(unlockedAnim ? 0 : 1)
                .animation(.easeInOut(duration: 0.30).delay(0.27), value: unlockedAnim)

            VStack(spacing: 24) {
                Spacer()

                VStack(spacing: 10) {
                    PiksLogoTransformOut(transformingOut: unlockedAnim, size: 64)
                    VStack(spacing: 4) {
                        Text("Unlock Piks")
                            .font(.piks(22, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text("Enter your App Lock PIN")
                            .font(.piks(13.5))
                            .foregroundStyle(c.muted)
                    }
                    .opacity(unlockedAnim ? 0 : 1)
                    .scaleEffect(unlockedAnim ? 0.94 : 1.0)
                    .animation(.easeInOut(duration: 0.16), value: unlockedAnim)
                }

                VStack(spacing: 20) {
                    // PIN dots
                    HStack(spacing: 14) {
                        let dotCount = expectedLen > 0 ? expectedLen : max(4, enteredPin.count)
                        ForEach(0..<dotCount, id: \.self) { idx in
                            Circle()
                                .fill(idx < enteredPin.count ? c.accent : c.surfaceSubtle)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().stroke(idx < enteredPin.count ? c.accent : c.borderStrong, lineWidth: 1.5))
                                .scaleEffect(idx < enteredPin.count ? 1.12 : 1.0)
                                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: enteredPin.count)
                        }
                    }
                    .offset(x: shakeOffset)
                    .padding(.vertical, 8)

                    if let err = errorMessage {
                        Text(err)
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.danger)
                    } else {
                        Text(" ").font(.piks(12.5))
                    }

                    // Numeric keypad
                    VStack(spacing: 14) {
                        keypadRow(["1", "2", "3"])
                        keypadRow(["4", "5", "6"])
                        keypadRow(["7", "8", "9"])
                        HStack(spacing: 20) {
                            if canBio {
                                Button {
                                    PiksHaptics.tap()
                                    Task { await triggerBiometrics() }
                                } label: {
                                    Image(systemName: vm.container.appLockManager.biometryDisplayName() == "Face ID" ? "faceid" : "touchid")
                                        .font(.piks(24, weight: .medium))
                                        .foregroundStyle(c.accent)
                                        .frame(width: 72, height: 72)
                                        .background(c.accentSoft)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            } else {
                                Spacer().frame(width: 72, height: 72)
                            }

                            digitButton("0")

                            Button {
                                guard !unlockedAnim else { return }
                                PiksHaptics.tap()
                                if !enteredPin.isEmpty {
                                    enteredPin.removeLast()
                                    errorMessage = nil
                                }
                            } label: {
                                Image(systemName: "delete.left")
                                    .font(.piks(22, weight: .medium))
                                    .foregroundStyle(c.ink)
                                    .frame(width: 72, height: 72)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if expectedLen == 0 && enteredPin.count >= 4 {
                        PiksPrimaryButton(title: "Unlock", icon: "lock.open") {
                            PiksHaptics.tap()
                            verifyCurrentPin()
                        }
                        .frame(maxWidth: 220)
                    }
                }
                .opacity(unlockedAnim ? 0 : 1)
                .scaleEffect(unlockedAnim ? 0.94 : 1.0)
                .animation(.easeInOut(duration: 0.16), value: unlockedAnim)
                .allowsHitTesting(!unlockedAnim)

                Spacer()
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if canBio {
                // Wait briefly if scene is still finishing foreground transition so Face ID never system-cancels
                if UIApplication.shared.applicationState != .active {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                await triggerBiometrics()
            }
        }
    }

    private func keypadRow(_ digits: [String]) -> some View {
        HStack(spacing: 20) {
            ForEach(digits, id: \.self) { d in
                digitButton(d)
            }
        }
    }

    private func digitButton(_ digit: String) -> some View {
        Button {
            guard !unlockedAnim, enteredPin.count < 6 else { return }
            PiksHaptics.tap()
            enteredPin.append(digit)
            errorMessage = nil
            if expectedLen > 0 && enteredPin.count == expectedLen {
                verifyCurrentPin()
            }
        } label: {
            Text(digit)
                .font(.piks(26, weight: .semibold))
                .foregroundStyle(c.ink)
                .frame(width: 72, height: 72)
                .background(c.surface)
                .clipShape(Circle())
                .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func completeUnlock() {
        guard !unlockedAnim else { return }
        unlockedAnim = true
        errorMessage = nil
        // Clear any stale background timer immediately BEFORE the 570ms unlock animation
        // so Face ID modal dismissal can never re-lock the app.
        vm.container.appLockManager.markUnlockedNow()
        PiksHaptics.success()
        vm.container.appLockManager.playUnlockChime()
        Task {
            try? await Task.sleep(nanoseconds: 570_000_000)
            enteredPin = ""
            vm.unlockAppLockSuccess(playChime: false)
        }
    }

    private func verifyCurrentPin() {
        guard !unlockedAnim else { return }
        if vm.container.appLockManager.verifyPin(enteredPin) {
            completeUnlock()
        } else {
            PiksHaptics.error()
            errorMessage = "Incorrect PIN"
            enteredPin = ""
            withAnimation(.default) { shakeOffset = 10 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.default) { shakeOffset = -10 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.default) { shakeOffset = 0 }
            }
        }
    }

    private func triggerBiometrics() async {
        guard !unlockedAnim, !bioRunning else { return }
        bioRunning = true
        defer { bioRunning = false }
        let ok = await vm.container.appLockManager.authenticateBiometrics(reason: "Unlock Piks")
        if ok {
            completeUnlock()
        }
    }
}
