import Foundation

private struct StoredCookie: Codable {
    let name: String
    let value: String
    let expiresAtMs: Int64
    let domain: String
    let path: String
    let secure: Bool
    let httpOnly: Bool
    let hostOnly: Bool
}

/// Persistent Keychain-backed cookie jar storing the Piks HttpOnly session cookie (piks_session).
/// Matches Android's SessionCookieJar so main app, Share Extension, and AVPlayer share sessions.
public final class SessionCookieStore: @unchecked Sendable {
    private static let storageKey = "piks_session_cookies_v1"

    private let keychain: KeychainHelper
    private let lock = NSLock()
    private var cache: [String: StoredCookie] = [:]

    public init(keychain: KeychainHelper) {
        self.keychain = keychain
        loadFromStore()
    }

    public func saveFromResponse(_ response: HTTPURLResponse, url: URL) {
        var headerFields: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                headerFields[ks] = vs
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        guard !cookies.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var changed = false
        for cookie in cookies {
            let domain = cookie.domain.lowercased()
            let key = "\(domain)|\(cookie.path)|\(cookie.name)"
            let expMs: Int64
            if let expDate = cookie.expiresDate {
                expMs = Int64(expDate.timeIntervalSince1970 * 1000)
            } else {
                // Session cookie without explicit Expires: keep 30 days like persistent login
                expMs = nowMs + (30 * 24 * 3600 * 1000)
            }
            if expMs <= nowMs || cookie.value.isEmpty {
                if cache.removeValue(forKey: key) != nil { changed = true }
            } else {
                let hostOnly = !domain.hasPrefix(".")
                let cleanDomain = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
                cache[key] = StoredCookie(
                    name: cookie.name,
                    value: cookie.value,
                    expiresAtMs: expMs,
                    domain: cleanDomain,
                    path: cookie.path,
                    secure: cookie.isSecure,
                    httpOnly: cookie.isHTTPOnly,
                    hostOnly: hostOnly
                )
                changed = true
            }
        }
        if changed {
            persistLocked()
        }
    }

    public func cookieHeader(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.isEmpty ? "/" : url.path
        let isHttps = (url.scheme?.lowercased() == "https")

        lock.lock()
        defer { lock.unlock() }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var expiredKeys: [String] = []
        var matching: [StoredCookie] = []

        for (key, sc) in cache {
            if sc.expiresAtMs <= nowMs {
                expiredKeys.append(key)
                continue
            }
            if sc.secure && !isHttps { continue }
            let domainMatches: Bool
            if sc.hostOnly {
                domainMatches = (host == sc.domain)
            } else {
                domainMatches = (host == sc.domain || host.hasSuffix(".\(sc.domain)"))
            }
            guard domainMatches else { continue }
            if path == sc.path || path.hasPrefix(sc.path.hasSuffix("/") ? sc.path : "\(sc.path)/") || sc.path == "/" {
                matching.append(sc)
            }
        }

        if !expiredKeys.isEmpty {
            for k in expiredKeys { cache.removeValue(forKey: k) }
            persistLocked()
        }

        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    public func hasSessionCookie() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return cache.values.contains { $0.name == "piks_session" && $0.expiresAtMs > nowMs }
    }

    public func clear() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
        keychain.remove(key: Self.storageKey)
    }

    private func loadFromStore() {
        guard let raw = keychain.getData(forKey: Self.storageKey) else { return }
        guard let list = try? JSONDecoder().decode([StoredCookie].self, from: raw) else {
            keychain.remove(key: Self.storageKey)
            return
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        lock.lock()
        for sc in list where sc.expiresAtMs > nowMs {
            cache["\(sc.domain)|\(sc.path)|\(sc.name)"] = sc
        }
        lock.unlock()
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(Array(cache.values)) {
            keychain.putData(data, forKey: Self.storageKey)
        }
    }
}
