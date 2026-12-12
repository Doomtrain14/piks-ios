import Foundation
import LocalAuthentication
import AudioToolbox
import PiksCore

/// Manages Piks App Lock PIN (Keychain PBKDF2-HMAC-SHA256), Face ID / Touch ID authentication,
/// subtle unlock chime, and background inactivity lock timing.
public final class AppLockManager: @unchecked Sendable {
    private static let keyPinHash = "piks_app_lock_pin_hash_v1"
    private static let keyPinLength = "piks_app_lock_pin_len_v1"

    private let keychain: KeychainHelper
    private let lock = NSLock()
    private var backgroundedAtMonotonic: TimeInterval = 0
    private var suppressNextBackgroundLock = false

    public init(keychain: KeychainHelper) {
        self.keychain = keychain
    }

    public func hasPin() -> Bool {
        keychain.contains(key: Self.keyPinHash)
    }

    public func getPinLength() -> Int {
        guard let raw = keychain.getString(forKey: Self.keyPinLength),
              let len = Int(raw), (4...6).contains(len) else {
            return 0
        }
        return len
    }

    public func setPin(_ pin: String) throws {
        guard (4...6).contains(pin.count), pin.allSatisfy(\.isNumber) else {
            throw NSError(domain: "AppLockManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "PIN must be 4 to 6 digits"])
        }
        keychain.putString(PinHasher.hashPin(pin), forKey: Self.keyPinHash)
        keychain.putString(String(pin.count), forKey: Self.keyPinLength)
    }

    public func verifyPin(_ pin: String) -> Bool {
        guard let record = keychain.getString(forKey: Self.keyPinHash) else { return false }
        let ok = PinHasher.verifyPin(pin, storedRecord: record)
        if ok && getPinLength() == 0 && (4...6).contains(pin.count) {
            keychain.putString(String(pin.count), forKey: Self.keyPinLength)
        }
        return ok
    }

    public func clearPin() {
        keychain.remove(key: Self.keyPinHash)
        keychain.remove(key: Self.keyPinLength)
    }

    public func canUseBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    public func biometryDisplayName() -> String {
        let ctx = LAContext()
        var err: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Biometrics"
        }
    }

    public func authenticateBiometrics(reason: String = "Unlock Piks") async -> Bool {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Use PIN"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            return false
        }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        } catch {
            return false
        }
    }

    public func playUnlockChime() {
        AudioServicesPlaySystemSound(1057) // Subtle crisp system tink
    }

    public func suppressNextLockOnce() {
        lock.lock()
        suppressNextBackgroundLock = true
        lock.unlock()
    }

    public func onAppBackgrounded() {
        lock.lock()
        defer { lock.unlock() }
        if suppressNextBackgroundLock {
            backgroundedAtMonotonic = 0
            return
        }
        backgroundedAtMonotonic = ProcessInfo.processInfo.systemUptime
    }

    public func shouldLockOnForeground(timeoutSeconds: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if suppressNextBackgroundLock {
            suppressNextBackgroundLock = false
            backgroundedAtMonotonic = 0
            return false
        }
        let bgAt = backgroundedAtMonotonic
        backgroundedAtMonotonic = 0
        guard bgAt > 0 else { return false }
        let elapsed = ProcessInfo.processInfo.systemUptime - bgAt
        return elapsed >= Double(timeoutSeconds)
    }
}
