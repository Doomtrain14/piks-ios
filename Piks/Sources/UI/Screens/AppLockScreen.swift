import SwiftUI
import PiksCore

public struct AppLockScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var enteredPin: String = ""
    @State private var errorMessage: String? = nil
    @State private var shakeOffset: CGFloat = 0

    private var expectedLen: Int {
        let saved = vm.container.appLockManager.getPinLength()
        return (4...6).contains(saved) ? saved : 0
    }

    private var canBio: Bool {
        vm.settings.appLockSettings.biometricEnabled && vm.container.appLockManager.canUseBiometrics()
    }

    public var body: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(spacing: 10) {
                PiksShutterLogo(size: 46)
                Text("Unlock Piks")
                    .font(.piks(22, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("Enter your App Lock PIN")
                    .font(.piks(13.5))
                    .foregroundStyle(c.muted)
            }

            // PIN dots
            HStack(spacing: 14) {
                let dotCount = expectedLen > 0 ? expectedLen : max(4, enteredPin.count)
                ForEach(0..<dotCount, id: \.self) { idx in
                    Circle()
                        .fill(idx < enteredPin.count ? c.accent : c.surfaceSubtle)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(idx < enteredPin.count ? c.accent : c.borderStrong, lineWidth: 1.5))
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
                            Task { await triggerBiometrics() }
                        } label: {
                            Image(systemName: vm.container.appLockManager.biometryDisplayName() == "Face ID" ? "faceid" : "touchid")
                                .font(.system(size: 24, weight: .medium))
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
                        if !enteredPin.isEmpty {
                            enteredPin.removeLast()
                            errorMessage = nil
                        }
                    } label: {
                        Image(systemName: "delete.left")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(c.ink)
                            .frame(width: 72, height: 72)
                    }
                    .buttonStyle(.plain)
                }
            }

            if expectedLen == 0 && enteredPin.count >= 4 {
                PiksPrimaryButton(title: "Unlock", icon: "lock.open") {
                    verifyCurrentPin()
                }
                .frame(maxWidth: 220)
            }

            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(c.canvas.ignoresSafeArea())
        .task {
            if canBio {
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
            guard enteredPin.count < 6 else { return }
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

    private func verifyCurrentPin() {
        if vm.container.appLockManager.verifyPin(enteredPin) {
            enteredPin = ""
            errorMessage = nil
            vm.unlockAppLockSuccess()
        } else {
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
        let ok = await vm.container.appLockManager.authenticateBiometrics(reason: "Unlock Piks")
        if ok {
            vm.unlockAppLockSuccess()
        }
    }
}
