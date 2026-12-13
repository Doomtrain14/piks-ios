import Foundation
import argon2

public struct SharedPasteboardFile: Codable, Sendable {
    public let filename: String
    public let mediaType: String
    public let data: Data

    public init(filename: String, mediaType: String, data: Data) {
        self.filename = filename
        self.mediaType = mediaType
        self.data = data
    }
}

public struct SharedPasteboardEnvelope: Codable, Sendable {
    public let createdAtEpochSec: Int64
    public let files: [SharedPasteboardFile]

    public init(createdAtEpochSec: Int64 = Int64(Date().timeIntervalSince1970), files: [SharedPasteboardFile]) {
        self.createdAtEpochSec = createdAtEpochSec
        self.files = files
    }
}

public enum PiksCoreInfo {
    public static let appGroupIdentifier = "group.com.piks.ios"
    public static let urlScheme = "piks"
    public static let sharedPasteboardBundleType = "com.piks.shared.bundle"
    public static let sharedPasteboardPrefsType = "com.piks.shared.prefs"
    public static let sharedPasteboardMetaType = "com.piks.shared.meta"
    public static let sharedPasteboardBlobType = "com.piks.shared.blob"

    /// Discovers the active App Group identifier signed into this binary (checking
    /// `embedded.mobileprovision`, `Info.plist`, default `group.com.piks.ios`, and
    /// derived `group.<baseBundleId>` for re-signed builds). Returns `nil` when the
    /// signing profile has no App Group entitlement.
    public static func resolveAppGroupIdentifier() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []

        // 1. Exact App Groups from embedded.mobileprovision (handles AltStore/SideStore/Xcode custom IDs)
        for groupId in provisionedAppGroupIdentifiers() {
            if !candidates.contains(groupId) {
                candidates.append(groupId)
            }
        }

        // 2. Explicit Info.plist override, canonical ID, and bundle-derived ID
        if let plistGroup = Bundle.main.object(forInfoDictionaryKey: "PiksAppGroupIdentifier") as? String,
           !plistGroup.isEmpty, !candidates.contains(plistGroup) {
            candidates.append(plistGroup)
        }
        if !candidates.contains(appGroupIdentifier) {
            candidates.append(appGroupIdentifier)
        }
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
            if fm.containerURL(forSecurityApplicationGroupIdentifier: groupId) != nil {
                return groupId
            }
        }
        return nil
    }

    /// Resolves the shared App Group container URL when an App Group entitlement is active.
    public static func resolveSharedContainerURL() -> URL? {
        guard let groupId = resolveAppGroupIdentifier() else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId)
    }

    private static func provisionedAppGroupIdentifiers() -> [String] {
        var provisionURLs: [URL] = []
        let mainProv = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        provisionURLs.append(mainProv)
        // Inside an .appex inside PlugIns/, also inspect parent .app's mobileprovision
        let parentApp = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        provisionURLs.append(parentApp.appendingPathComponent("embedded.mobileprovision"))

        var result: [String] = []
        for url in provisionURLs {
            guard let raw = try? Data(contentsOf: url),
                  let text = String(data: raw, encoding: .isoLatin1),
                  let start = text.range(of: "<plist"),
                  let end = text.range(of: "</plist>", range: start.lowerBound..<text.endIndex) else {
                continue
            }
            let plistString = String(text[start.lowerBound..<end.upperBound])
            guard let plistData = plistString.data(using: .utf8),
                  let obj = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  let entitlements = obj["Entitlements"] as? [String: Any],
                  let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
                continue
            }
            for g in groups where !g.isEmpty && !result.contains(g) {
                result.append(g)
            }
        }
        return result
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
