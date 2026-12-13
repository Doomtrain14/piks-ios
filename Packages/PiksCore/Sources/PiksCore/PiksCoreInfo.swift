import Foundation
import argon2

public enum PiksCoreInfo {
    public static let appGroupIdentifier = "group.com.piks.ios"
    public static let urlScheme = "piks"

    /// Resolves the shared App Group container across both official and re-signed/sideloaded builds
    /// (where bundle IDs and App Groups may gain a team suffix like `group.com.piks.ios.<TEAMID>`).
    public static func resolveSharedContainerURL() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let plistGroup = Bundle.main.object(forInfoDictionaryKey: "PiksAppGroupIdentifier") as? String,
           !plistGroup.isEmpty {
            candidates.append(plistGroup)
        }
        candidates.append(appGroupIdentifier)
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            let baseId = bundleId
                .replacingOccurrences(of: ".ShareExtension", with: "")
                .replacingOccurrences(of: ".PiksShareExtension", with: "")
            let derived = "group.\(baseId)"
            if !candidates.contains(derived) {
                candidates.append(derived)
            }
        }
        for groupId in candidates {
            if let url = fm.containerURL(forSecurityApplicationGroupIdentifier: groupId) {
                return url
            }
        }
        return nil
    }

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
