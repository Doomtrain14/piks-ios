import Foundation
import CommonCrypto

/// Pure PIN hashing & constant-time verification helper (PBKDF2-HMAC-SHA256, 100,000 iterations).
public enum PinHasher {
    private static let iterations: UInt32 = 100_000
    private static let keyLengthBytes: Int = 32
    public static let minPinLength: Int = 4
    public static let maxPinLength: Int = 6

    /// Filters any raw text input down to at most `maxPinLength` ASCII digits (`0`–`9`).
    public static func sanitizePinInput(_ raw: String) -> String {
        String(raw.filter { $0.isASCII && $0.isNumber }.prefix(maxPinLength))
    }

    /// Returns true iff `pin` consists strictly of 4 to 6 ASCII digits (`0`–`9`).
    public static func isValidPin(_ pin: String) -> Bool {
        (minPinLength...maxPinLength).contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func hashPin(_ pin: String, salt: Data = PiksCryptoEngine.randomBytes(16)) -> String {
        let derived = derive(pin: pin, salt: salt)
        return "\(PiksCryptoEngine.toBase64(salt)):\(PiksCryptoEngine.toBase64(derived))"
    }

    public static func verifyPin(_ pin: String, storedRecord: String) -> Bool {
        let parts = storedRecord.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        guard let salt = try? PiksCryptoEngine.fromBase64(String(parts[0])),
              let expected = try? PiksCryptoEngine.fromBase64(String(parts[1])) else {
            return false
        }
        let actual = derive(pin: pin, salt: salt)
        return constantTimeEqual(expected, actual)
    }

    private static func derive(pin: String, salt: Data) -> Data {
        let pinBytes = Array(pin.utf8)
        let saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: keyLengthBytes)

        _ = pinBytes.withUnsafeBufferPointer { pinPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pinPtr.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: Int8.self) },
                    pinBytes.count,
                    saltPtr.baseAddress,
                    saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    iterations,
                    &derived,
                    keyLengthBytes
                )
            }
        }
        return Data(derived)
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) {
            diff |= (x ^ y)
        }
        return diff == 0
    }
}
