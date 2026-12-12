import Foundation
import Security

/// Keychain-backed secret store mirroring AndroidKeyStoreHelper.
/// Supports optional shared access group with graceful fallback for unsigned/sideloaded builds.
public final class KeychainHelper: @unchecked Sendable {
    private let service: String
    private let accessGroup: String?
    private let lock = NSLock()
    private var memoryFallback: [String: Data] = [:]
    private let allowMemoryFallback: Bool

    public init(
        service: String = "com.piks.ios.secure",
        accessGroup: String? = nil,
        allowMemoryFallback: Bool = false
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.allowMemoryFallback = allowMemoryFallback
    }

    public func putData(_ value: Data, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }

        let status = upsert(value: value, key: key, useAccessGroup: accessGroup != nil)
        if status == errSecMissingEntitlement, accessGroup != nil {
            let fallbackStatus = upsert(value: value, key: key, useAccessGroup: false)
            if fallbackStatus != errSecSuccess && allowMemoryFallback {
                memoryFallback[key] = value
            }
        } else if status != errSecSuccess && allowMemoryFallback {
            memoryFallback[key] = value
        }
    }

    public func getData(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        if accessGroup != nil {
            let (status, data) = read(key: key, useAccessGroup: true)
            if status == errSecSuccess { return data }
            if status != errSecMissingEntitlement && status != errSecItemNotFound {
                return allowMemoryFallback ? memoryFallback[key] : nil
            }
        }
        let (status, data) = read(key: key, useAccessGroup: false)
        if status == errSecSuccess { return data }
        return allowMemoryFallback ? memoryFallback[key] : nil
    }

    public func putString(_ value: String, forKey key: String) {
        putData(Data(value.utf8), forKey: key)
    }

    public func getString(forKey key: String) -> String? {
        guard let data = getData(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func contains(key: String) -> Bool {
        getData(forKey: key) != nil
    }

    public func remove(key: String) {
        lock.lock()
        defer { lock.unlock() }

        if accessGroup != nil {
            SecItemDelete(baseQuery(key: key, useAccessGroup: true) as CFDictionary)
        }
        SecItemDelete(baseQuery(key: key, useAccessGroup: false) as CFDictionary)
        memoryFallback.removeValue(forKey: key)
    }

    private func baseQuery(key: String, useAccessGroup: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if useAccessGroup, let accessGroup {
            q[kSecAttrAccessGroup as String] = accessGroup
        }
        return q
    }

    private func upsert(value: Data, key: String, useAccessGroup: Bool) -> OSStatus {
        let query = baseQuery(key: key, useAccessGroup: useAccessGroup)
        let updateAttrs: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = value
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil)
        }
        return updateStatus
    }

    private func read(key: String, useAccessGroup: Bool) -> (OSStatus, Data?) {
        var query = baseQuery(key: key, useAccessGroup: useAccessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return (status, item as? Data)
    }
}
