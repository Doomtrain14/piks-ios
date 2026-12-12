import Foundation
import argon2

public enum PiksCoreInfo {
    public static let appGroupIdentifier = "group.com.piks.ios"
    public static let urlScheme = "piks"

    /// Verifies Argon2id linking and returns raw 32-byte derived key.
    public static func argon2idSmoke(passphrase: String, salt: Data) throws -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        let pwdBytes = Array(passphrase.utf8)
        let saltBytes = Array(salt)
        let rc = pwdBytes.withUnsafeBufferPointer { pwdPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                argon2id_hash_raw(
                    2,
                    4096,
                    1,
                    pwdPtr.baseAddress,
                    pwdBytes.count,
                    saltPtr.baseAddress,
                    saltBytes.count,
                    &out,
                    out.count
                )
            }
        }
        guard rc == ARGON2_OK.rawValue else {
            throw NSError(domain: "PiksCore.Argon2", code: Int(rc))
        }
        return Data(out)
    }
}
