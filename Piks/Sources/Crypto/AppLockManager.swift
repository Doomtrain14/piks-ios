import Foundation
import LocalAuthentication
import AVFoundation
import PiksCore

/// Manages Piks App Lock PIN (Keychain PBKDF2-HMAC-SHA256), Face ID / Touch ID authentication,
/// synthesized E5->B5 unlock chime, and background inactivity lock timing.
public final class AppLockManager: @unchecked Sendable {
    private static let keyPinHash = "piks_app_lock_pin_hash_v1"
    private static let keyPinLength = "piks_app_lock_pin_len_v1"
    private static let unlockChimeWav: Data = buildUnlockChimeWav()

    private let keychain: KeychainHelper
    private let lock = NSLock()
    private var chimePlayer: AVAudioPlayer? = nil
    /// Uses `ContinuousClock` (`mach_continuous_time`), which advances even while the iPhone is asleep.
    private var backgroundedAt: ContinuousClock.Instant? = nil
    private var suppressUntil: ContinuousClock.Instant? = nil
    private var biometricPromptActive: Bool = false
    private var lastUnlockedAt: ContinuousClock.Instant? = nil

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
        guard PinHasher.isValidPin(pin) else {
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
        // Guard against Face ID system modal causing scenePhase transitions to stamp backgroundedAt
        lock.lock()
        biometricPromptActive = true
        backgroundedAt = nil
        lock.unlock()
        defer {
            lock.lock()
            biometricPromptActive = false
            backgroundedAt = nil
            lock.unlock()
        }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        } catch {
            return false
        }
    }

    /// Plays a gentle two-note ascending E5 -> B5 chime (~165ms) matching Android's playUnlockChime.
    /// Uses `.ambient` audio session so it respects the iPhone silent switch and mixes with background audio.
    public func playUnlockChime() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.ambient, options: [.mixWithOthers])
                let player = try AVAudioPlayer(data: Self.unlockChimeWav)
                player.prepareToPlay()
                self.lock.lock()
                self.chimePlayer = player
                self.lock.unlock()
                player.play()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) { [weak self, weak player] in
                    guard let self, let player else { return }
                    self.lock.lock()
                    if self.chimePlayer === player {
                        self.chimePlayer = nil
                    }
                    self.lock.unlock()
                }
            } catch {
                // Non-fatal: ignore audio session errors
            }
        }
    }

    private static func buildUnlockChimeWav() -> Data {
        let sampleRate = 24_000
        let totalSamples = Int(Double(sampleRate) * 0.165)
        let split = Int(Double(sampleRate) * 0.072)
        let dataSize = totalSamples * 2

        var data = Data(capacity: 44 + dataSize)
        func appendUInt32LE(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16LE(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendInt16LE(_ v: Int16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendUInt32LE(UInt32(36 + dataSize))
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendUInt32LE(16)
        appendUInt16LE(1) // PCM
        appendUInt16LE(1) // mono
        appendUInt32LE(UInt32(sampleRate))
        appendUInt32LE(UInt32(sampleRate * 2))
        appendUInt16LE(2)
        appendUInt16LE(16)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendUInt32LE(UInt32(dataSize))

        for i in 0..<totalSamples {
            let isSecond = i >= split
            let localIdx = isSecond ? (i - split) : i
            let localLen = max(1, isSecond ? (totalSamples - split) : split)
            let progress = Double(localIdx) / Double(localLen)
            let env = max(0.0, sin(Double.pi * progress))
            let freq = isSecond ? 987.77 : 659.25 // E5 -> B5 gentle fifth
            let sample = sin(2.0 * Double.pi * freq * Double(i) / Double(sampleRate)) * env * 0.22
            let scaled = max(Double(Int16.min), min(Double(Int16.max), sample * Double(Int16.max)))
            appendInt16LE(Int16(scaled))
        }
        return data
    }

    /// Temporarily suppresses background locking while an external system sheet/OAuth/picker runs.
    /// Automatically expires after `windowSeconds` if the flow didn't trigger `.background`.
    public func suppressNextLockOnce(windowSeconds: Int = 90) {
        lock.lock()
        suppressUntil = ContinuousClock.now.advanced(by: .seconds(max(5, windowSeconds)))
        lock.unlock()
    }

    /// Clears any stale background timestamp and starts a 2.5s post-unlock grace window so
    /// Face ID sheet dismissal or lifecycle bounce can never immediately re-lock the app.
    public func markUnlockedNow() {
        lock.lock()
        backgroundedAt = nil
        biometricPromptActive = false
        lastUnlockedAt = ContinuousClock.now
        lock.unlock()
    }

    public func onAppBackgrounded() {
        lock.lock()
        defer { lock.unlock() }
        let now = ContinuousClock.now
        if biometricPromptActive {
            backgroundedAt = nil
            return
        }
        if let until = suppressUntil, now < until {
            backgroundedAt = nil
            return
        }
        backgroundedAt = now
    }

    public func shouldLockOnForeground(timeoutSeconds: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = ContinuousClock.now
        if biometricPromptActive {
            backgroundedAt = nil
            return false
        }
        if let until = suppressUntil {
            suppressUntil = nil
            if now < until {
                backgroundedAt = nil
                return false
            }
        }
        if let unlockedAt = lastUnlockedAt, unlockedAt.duration(to: now) < .milliseconds(2500) {
            backgroundedAt = nil
            return false
        }
        guard let bgAt = backgroundedAt else { return false }
        backgroundedAt = nil
        let elapsed = bgAt.duration(to: now)
        return elapsed >= .seconds(max(0, timeoutSeconds))
    }
}
