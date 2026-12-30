import Foundation

public struct ApiException: Error, LocalizedError, Equatable, Sendable {
    public let status: Int
    public let message: String
    public let code: String?
    public let expectedOffset: Int64?

    public var errorDescription: String? { message }

    public init(status: Int, message: String, code: String? = nil, expectedOffset: Int64? = nil) {
        self.status = status
        self.message = message
        self.code = code
        self.expectedOffset = expectedOffset
    }
}

/// Full HTTP client for the Piks Fastify backend API.
/// Mirrors Piks Android's PiksApiClient with Keychain session cookies and cookie-free direct R2/S3 requests.
public final class PiksApiClient: @unchecked Sendable {
    public let session: URLSession
    public let directSession: URLSession
    private let sseSession: URLSession
    public let cookieStore: SessionCookieStore
    private let baseUrlProvider: @Sendable () -> String

    private struct CachedDirectUrl {
        let url: String?
        let expiresAtMs: Int64
    }

    private let directUrlLock = NSLock()
    private var directUrlCache: [String: CachedDirectUrl] = [:]

    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(
        cookieStore: SessionCookieStore,
        session: URLSession? = nil,
        directSession: URLSession? = nil,
        baseUrlProvider: @escaping @Sendable () -> String
    ) {
        self.cookieStore = cookieStore
        self.baseUrlProvider = baseUrlProvider

        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
            cfg.timeoutIntervalForRequest = 60
            cfg.timeoutIntervalForResource = 300
            cfg.httpMaximumConnectionsPerHost = 12
            self.session = URLSession(configuration: cfg)
        }

        let sseCfg = URLSessionConfiguration.default
        sseCfg.httpShouldSetCookies = false
        sseCfg.httpCookieAcceptPolicy = .never
        // The server sends a heartbeat every 25 s, so 75 s of silence means the socket is dead → reconnect.
        sseCfg.timeoutIntervalForRequest = 75
        sseCfg.timeoutIntervalForResource = 7 * 24 * 3600
        sseCfg.waitsForConnectivity = false
        sseCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.sseSession = URLSession(configuration: sseCfg)

        if let directSession {
            self.directSession = directSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            cfg.httpCookieAcceptPolicy = .never
            cfg.timeoutIntervalForRequest = 60
            cfg.timeoutIntervalForResource = 300
            cfg.httpMaximumConnectionsPerHost = 12
            self.directSession = URLSession(configuration: cfg)
        }
    }

    public func baseUrl() -> String {
        SettingsStore.normalizeServerUrl(baseUrlProvider())
    }

    public func mediaBlobUrl(mediaId: String, download: Bool = false) -> String {
        let base = "\(baseUrl())/api/media/\(encodeSegment(mediaId))/blob"
        return download ? "\(base)?download=1" : base
    }

    public func mediaThumbUrl(mediaId: String) -> String {
        "\(baseUrl())/api/media/\(encodeSegment(mediaId))/thumb"
    }

    public func userAvatarUrl(userId: String, version: String? = nil) -> String {
        let base = "\(baseUrl())/api/auth/avatar/\(encodeSegment(userId))"
        if let v = version, !v.isEmpty {
            return "\(base)?v=\(encodeSegment(v))"
        }
        return base
    }

    // MARK: - Health & Auth

    public func getHealth(overrideBaseUrl: String? = nil) async throws -> HealthResponse {
        try await requestJSON(method: "GET", path: "/api/health", overrideBaseUrl: overrideBaseUrl, timeoutInterval: 10)
    }

    public func getSetupStatus(overrideBaseUrl: String? = nil) async throws -> SetupStatusResponse {
        try await requestJSON(method: "GET", path: "/api/auth/setup-status", overrideBaseUrl: overrideBaseUrl, timeoutInterval: 10)
    }

    public func getLoginParams(username: String, overrideBaseUrl: String? = nil) async throws -> LoginParamsResponse {
        try await requestJSON(
            method: "GET",
            path: "/api/auth/login-params",
            queryItems: [URLQueryItem(name: "username", value: username)],
            overrideBaseUrl: overrideBaseUrl
        )
    }

    public func register(
        username: String,
        displayName: String?,
        password: String,
        authKeyVersion: Int? = nil,
        authKdfSaltB64: String? = nil,
        vaultSetup: VaultSetupPayload? = nil
    ) async throws -> UserProfile {
        struct RegisterBody: Encodable {
            let username: String
            let displayName: String?
            let password: String
            let authKeyVersion: Int?
            let authKdfSaltB64: String?
            let vaultSetup: VaultSetupPayload?
        }
        let cleanName = displayName?.trimmingCharacters(in: .whitespaces)
        let raw = try encoder.encode(RegisterBody(
            username: username,
            displayName: (cleanName?.isEmpty == false) ? cleanName : nil,
            password: password,
            authKeyVersion: authKeyVersion,
            authKdfSaltB64: authKdfSaltB64,
            vaultSetup: vaultSetup
        ))
        let resp: UserResponse = try await requestRawJSON(method: "POST", path: "/api/auth/register", rawBody: raw)
        return resp.user
    }

    public func login(username: String, password: String) async throws -> UserProfile {
        let body: [String: Any] = ["username": username, "password": password]
        let resp: UserResponse = try await requestJSONDict(method: "POST", path: "/api/auth/login", body: body)
        return resp.user
    }

    public func migrateSplitKey(
        currentPassword: String,
        newPassword: String,
        authKdfSaltB64: String,
        vaultSetup: VaultSetupPayload? = nil,
        vaultRotate: VaultRotatePassphrasePayload? = nil
    ) async throws -> UserProfile {
        struct MigrateBody: Encodable {
            let currentPassword: String
            let newPassword: String
            let authKdfSaltB64: String
            let vaultSetup: VaultSetupPayload?
            let vaultRotate: VaultRotatePassphrasePayload?
        }
        let raw = try encoder.encode(MigrateBody(
            currentPassword: currentPassword,
            newPassword: newPassword,
            authKdfSaltB64: authKdfSaltB64,
            vaultSetup: vaultSetup,
            vaultRotate: vaultRotate
        ))
        let resp: UserResponse = try await requestRawJSON(method: "POST", path: "/api/auth/migrate-split-key", rawBody: raw)
        return resp.user
    }

    public func logout() async throws {
        let _: OkResponse = try await requestJSONDict(method: "POST", path: "/api/auth/logout", body: [:])
    }

    public func oauthApple(idToken: String, nonce: String?, displayName: String?) async throws -> OAuthAuthResponse {
        var body: [String: Any] = ["idToken": idToken]
        if let nonce, !nonce.isEmpty { body["nonce"] = nonce }
        if let displayName, !displayName.isEmpty { body["displayName"] = displayName }
        return try await requestJSONDict(method: "POST", path: "/api/auth/oauth/apple", body: body)
    }

    public func oauthGoogle(idToken: String, displayName: String?) async throws -> OAuthAuthResponse {
        var body: [String: Any] = ["idToken": idToken]
        if let displayName, !displayName.isEmpty { body["displayName"] = displayName }
        return try await requestJSONDict(method: "POST", path: "/api/auth/oauth/google", body: body)
    }

    public func verifyApplePurchase(signedTransaction: String) async throws -> AppleVerifyPurchaseResponse {
        return try await requestJSONDict(
            method: "POST",
            path: "/api/billing/apple/verify",
            body: ["signedTransaction": signedTransaction]
        )
    }

    public func me() async throws -> UserProfile {
        let resp: UserResponse = try await requestJSON(method: "GET", path: "/api/auth/me")
        return resp.user
    }

    public func updateProfile(
        displayName: String? = nil,
        encryptByDefault: Bool? = nil,
        autoLockMinutes: Int? = nil,
        themePreference: String? = nil,
        accentColor: String? = nil,
        gridDensity: String? = nil,
        albumGridColumns: Int? = nil,
        gridAspect: String? = nil,
        gridSpacing: String? = nil,
        roundedGridCorners: Bool? = nil,
        mapTheme: String? = nil,
        setupWizardCompleted: Bool? = nil
    ) async throws -> UserProfile {
        var body: [String: Any] = [:]
        if let v = displayName { body["displayName"] = v }
        if let v = encryptByDefault { body["encryptByDefault"] = v }
        if let v = autoLockMinutes { body["autoLockMinutes"] = v }
        if let v = themePreference { body["themePreference"] = v }
        if let v = accentColor { body["accentColor"] = v }
        if let v = gridDensity { body["gridDensity"] = v }
        if let v = albumGridColumns { body["albumGridColumns"] = v }
        if let v = gridAspect { body["gridAspect"] = v }
        if let v = gridSpacing { body["gridSpacing"] = v }
        if let v = roundedGridCorners { body["roundedGridCorners"] = v }
        if let v = mapTheme { body["mapTheme"] = v }
        if let v = setupWizardCompleted { body["setupWizardCompleted"] = v }
        let resp: UserResponse = try await requestJSONDict(method: "PATCH", path: "/api/auth/profile", body: body)
        return resp.user
    }

    public func uploadAvatar(bytes: Data) async throws -> UserProfile {
        let resp: UserResponse = try await requestBinary(method: "PUT", path: "/api/auth/avatar", data: bytes)
        return resp.user
    }

    public func deleteAvatar() async throws -> UserProfile {
        let resp: UserResponse = try await requestJSON(method: "DELETE", path: "/api/auth/avatar")
        return resp.user
    }

    @discardableResult
    public func changePassword(
        currentPassword: String,
        newPassword: String,
        authKeyVersion: Int? = nil,
        authKdfSaltB64: String? = nil,
        vaultRotate: VaultRotatePassphrasePayload? = nil
    ) async throws -> UserProfile? {
        struct ChangePwBody: Encodable {
            let currentPassword: String
            let newPassword: String
            let authKeyVersion: Int?
            let authKdfSaltB64: String?
            let vaultRotate: VaultRotatePassphrasePayload?
        }
        let raw = try encoder.encode(ChangePwBody(
            currentPassword: currentPassword,
            newPassword: newPassword,
            authKeyVersion: authKeyVersion,
            authKdfSaltB64: authKdfSaltB64,
            vaultRotate: vaultRotate
        ))
        let resp: ChangePasswordResponse = try await requestRawJSON(
            method: "POST",
            path: "/api/auth/change-password",
            rawBody: raw
        )
        return resp.user
    }

    // MARK: - Vault

    public func getVaultKeyBundle() async throws -> VaultKeyBundle? {
        let resp: VaultBundleResponse = try await requestJSON(method: "GET", path: "/api/vault/key-bundle")
        return resp.bundle
    }

    public func setupVault(payload: VaultSetupPayload) async throws -> VaultKeyBundle {
        let raw = try encoder.encode(payload)
        let resp: VaultBundleResponse = try await requestRawJSON(method: "POST", path: "/api/vault/setup", rawBody: raw)
        guard let bundle = resp.bundle else {
            throw ApiException(status: 500, message: "Missing vault bundle in response")
        }
        return bundle
    }

    public func rotateVaultPassphrase(payload: VaultRotatePassphrasePayload) async throws -> VaultKeyBundle {
        let raw = try encoder.encode(payload)
        let resp: VaultBundleResponse = try await requestRawJSON(method: "PUT", path: "/api/vault/passphrase", rawBody: raw)
        guard let bundle = resp.bundle else {
            throw ApiException(status: 500, message: "Missing vault bundle in response")
        }
        return bundle
    }

    public func putVaultShareKeypair(
        sharePublicKeyB64: String,
        wrappedSharePrivateKeyB64: String,
        sharePrivateKeyIvB64: String
    ) async throws -> VaultKeyBundle {
        let resp: VaultBundleResponse = try await requestJSONDict(
            method: "PUT",
            path: "/api/vault/share-keypair",
            body: [
                "sharePublicKeyB64": sharePublicKeyB64,
                "wrappedSharePrivateKeyB64": wrappedSharePrivateKeyB64,
                "sharePrivateKeyIvB64": sharePrivateKeyIvB64,
            ]
        )
        guard let bundle = resp.bundle else {
            throw ApiException(status: 500, message: "Server returned empty vault bundle")
        }
        return bundle
    }

    // MARK: - Uploads

    public func checkDuplicate(contentHash: String) async throws -> DuplicateMatch? {
        let resp: CheckDuplicateResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/uploads/check-duplicate",
            body: ["contentHash": contentHash]
        )
        return resp.duplicate
    }

    public func initUpload(payload: InitUploadPayload) async throws -> InitUploadResponse {
        let raw = try encoder.encode(payload)
        return try await requestRawJSON(method: "POST", path: "/api/uploads/init", rawBody: raw)
    }

    public func uploadChunk(uploadId: String, offset: Int64, data: Data) async throws -> UploadChunkResponse {
        try await requestBinary(
            method: "PUT",
            path: "/api/uploads/\(encodeSegment(uploadId))/chunk?offset=\(offset)",
            data: data
        )
    }

    /// Builds an authenticated URL + Cookie header for out-of-process iOS background URLSession chunk transfers.
    public func buildChunkUploadRequest(uploadId: String, offset: Int64) throws -> (url: URL, cookieHeader: String?) {
        let url = try buildURL(
            path: "/api/uploads/\(encodeSegment(uploadId))/chunk",
            queryItems: [URLQueryItem(name: "offset", value: String(offset))]
        )
        return (url, cookieStore.cookieHeader(for: url))
    }

    public func uploadEncryptedThumb(uploadId: String, bytes: Data) async throws -> OkResponse {
        try await requestBinary(
            method: "PUT",
            path: "/api/uploads/\(encodeSegment(uploadId))/thumb",
            data: bytes
        )
    }

    public func completeUpload(uploadId: String) async throws -> MediaItem {
        let resp: CompleteUploadResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/uploads/\(encodeSegment(uploadId))/complete",
            body: [:]
        )
        return resp.item
    }

    public func abortUpload(uploadId: String) async throws {
        let _: OkResponse = try await requestJSON(
            method: "DELETE",
            path: "/api/uploads/\(encodeSegment(uploadId))"
        )
    }

    // MARK: - Media

    public func getDuplicates() async throws -> DuplicatesResponse {
        try await requestJSON(method: "GET", path: "/api/media/duplicates")
    }

    public func listMedia(
        cursor: String? = nil,
        limit: Int = 120,
        type: String? = nil,
        encrypted: String? = nil,
        favorite: Bool = false,
        trash: Bool = false,
        albumId: String? = nil,
        query: String? = nil,
        from: String? = nil,
        to: String? = nil,
        sort: String? = nil
    ) async throws -> MediaListResponse {
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let v = cursor, !v.isEmpty { items.append(URLQueryItem(name: "cursor", value: v)) }
        if let v = type, !v.isEmpty { items.append(URLQueryItem(name: "type", value: v)) }
        if let v = encrypted, !v.isEmpty { items.append(URLQueryItem(name: "encrypted", value: v)) }
        if favorite { items.append(URLQueryItem(name: "favorite", value: "true")) }
        if trash { items.append(URLQueryItem(name: "trash", value: "true")) }
        if let v = albumId, !v.isEmpty { items.append(URLQueryItem(name: "albumId", value: v)) }
        if let v = query, !v.isEmpty { items.append(URLQueryItem(name: "q", value: v)) }
        if let v = from, !v.isEmpty { items.append(URLQueryItem(name: "from", value: v)) }
        if let v = to, !v.isEmpty { items.append(URLQueryItem(name: "to", value: v)) }
        if let v = sort, !v.isEmpty { items.append(URLQueryItem(name: "sort", value: v)) }
        return try await requestJSON(method: "GET", path: "/api/media", queryItems: items)
    }

    public func checkMediaExists(ids: [String]) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let resp: CheckMediaExistsResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/media/check-exists",
            body: ["ids": ids]
        )
        return Set(resp.existingIds)
    }

    public func putSearchIndexBatch(entries: [EncryptedSearchIndexEntry]) async throws -> SearchIndexBatchResponse {
        struct BatchPayload: Encodable {
            let entries: [EncryptedSearchIndexEntry]
        }
        let raw = try encoder.encode(BatchPayload(entries: entries))
        return try await requestRawJSON(method: "PUT", path: "/api/media/search-index/batch", rawBody: raw)
    }

    public func getSearchIndex(since: String? = nil, limit: Int = 1000) async throws -> SearchIndexSyncResponse {
        var q: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let since, !since.isEmpty {
            q.append(URLQueryItem(name: "since", value: since))
        }
        return try await requestJSON(method: "GET", path: "/api/media/search-index", queryItems: q)
    }

    public func deleteSearchIndex() async throws {
        let _: OkResponse = try await requestJSON(method: "DELETE", path: "/api/media/search-index")
    }

    // MARK: - Zero-Knowledge Encrypted People Sync

    public func getPeopleSync() async throws -> PeopleSyncResponse {
        try await requestJSON(method: "GET", path: "/api/media/people-sync")
    }

    public func putPeopleSync(encryptedBlobB64: String, ivB64: String) async throws -> PeopleSyncPutResponse {
        try await requestJSONDict(
            method: "PUT",
            path: "/api/media/people-sync",
            body: ["encryptedBlobB64": encryptedBlobB64, "ivB64": ivB64]
        )
    }

    public func deletePeopleSync() async throws {
        let _: OkResponse = try await requestJSON(method: "DELETE", path: "/api/media/people-sync")
    }

    public func getTimelineBuckets() async throws -> [TimelineBucket] {
        let resp: TimelineBucketsResponse = try await requestJSON(method: "GET", path: "/api/media/timeline-buckets")
        return resp.buckets
    }

    public func getMemories(month: Int, day: Int, year: Int) async throws -> MemoriesResponse {
        try await requestJSON(
            method: "GET",
            path: "/api/media/memories",
            queryItems: [
                URLQueryItem(name: "month", value: String(month)),
                URLQueryItem(name: "day", value: String(day)),
                URLQueryItem(name: "year", value: String(year)),
            ]
        )
    }

    public func getPlacesMedia() async throws -> [MediaItem] {
        let resp: PlacesResponse = try await requestJSON(method: "GET", path: "/api/media/places")
        return resp.items
    }

    public func getPlaceName(lat: Double, lng: Double, detail: String = "poi") async throws -> PlaceNameResponse {
        try await requestJSON(
            method: "GET",
            path: "/api/media/place-name",
            queryItems: [
                URLQueryItem(name: "lat", value: String(format: "%.5f", lat)),
                URLQueryItem(name: "lng", value: String(format: "%.5f", lng)),
                URLQueryItem(name: "detail", value: detail),
            ]
        )
    }

    public func getMedia(id: String) async throws -> MediaItem {
        let resp: MediaItemResponse = try await requestJSON(method: "GET", path: "/api/media/\(encodeSegment(id))")
        return resp.item
    }

    public func updateMedia(
        id: String,
        isFavorite: Bool? = nil,
        tags: [String]? = nil,
        encryptedMetadataB64: String? = nil,
        metadataIvB64: String? = nil
    ) async throws -> MediaItem {
        var body: [String: Any] = [:]
        if let v = isFavorite { body["isFavorite"] = v }
        if let v = tags { body["tags"] = v }
        if let v = encryptedMetadataB64 { body["encryptedMetadataB64"] = v }
        if let v = metadataIvB64 { body["metadataIvB64"] = v }
        let resp: MediaItemResponse = try await requestJSONDict(
            method: "PATCH",
            path: "/api/media/\(encodeSegment(id))",
            body: body
        )
        return resp.item
    }

    public func updateEncryptedThumb(mediaId: String, bytes: Data) async throws -> OkResponse {
        try await requestBinary(
            method: "PUT",
            path: "/api/media/\(encodeSegment(mediaId))/thumb",
            data: bytes
        )
    }

    public func deleteMedia(
        id: String,
        permanent: Bool = false,
        password: String? = nil,
        vaultUnlocked: Bool = false
    ) async throws -> DeleteMediaResponse {
        let path = "/api/media/\(encodeSegment(id))" + (permanent ? "?permanent=true" : "")
        if password != nil || vaultUnlocked {
            var body: [String: Any] = [:]
            if let p = password { body["password"] = p }
            if vaultUnlocked { body["vaultUnlocked"] = true }
            return try await requestJSONDict(method: "DELETE", path: path, body: body)
        }
        return try await requestJSON(method: "DELETE", path: path)
    }

    public func bulkMediaAction(
        ids: [String],
        action: String,
        password: String? = nil,
        vaultUnlocked: Bool = false
    ) async throws -> BulkActionResponse {
        var body: [String: Any] = ["ids": ids, "action": action]
        if let p = password { body["password"] = p }
        if vaultUnlocked { body["vaultUnlocked"] = true }
        return try await requestJSONDict(method: "POST", path: "/api/media/bulk", body: body)
    }

    public func emptyTrash(password: String? = nil, vaultUnlocked: Bool = false) async throws -> EmptyTrashResponse {
        var body: [String: Any] = [:]
        if let p = password { body["password"] = p }
        if vaultUnlocked { body["vaultUnlocked"] = true }
        return try await requestJSONDict(method: "POST", path: "/api/media/trash/empty", body: body)
    }

    public func startEmptyTrash(password: String? = nil, vaultUnlocked: Bool = false) async throws -> EmptyTrashJobStatus {
        var body: [String: Any] = [:]
        if let p = password { body["password"] = p }
        if vaultUnlocked { body["vaultUnlocked"] = true }
        let resp: StartEmptyTrashResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/media/trash/empty/start",
            body: body
        )
        return resp.job
    }

    public func getEmptyTrashStatus() async throws -> EmptyTrashJobStatus? {
        let resp: EmptyTrashStatusResponse = try await requestJSON(method: "GET", path: "/api/media/trash/empty/status")
        return resp.job
    }

    // MARK: - Raw Binary Fetches, Direct R2/S3 Presigned URLs & Byte Ranges

    public func fetchBytes(url: String) async throws -> Data {
        guard let u = URL(string: url) else {
            throw ApiException(status: 0, message: "Invalid media URL")
        }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        attachCookies(to: &req)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ApiException(status: 0, message: "Invalid HTTP response")
        }
        cookieStore.saveFromResponse(http, url: u)
        guard (200...299).contains(http.statusCode) else {
            throw ApiException(status: http.statusCode, message: "HTTP \(http.statusCode) fetching media")
        }
        return data
    }

    public func getDirectMediaUrl(mediaId: String) async -> String? {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let cached = directUrlLock.withLock({ directUrlCache[mediaId] }),
           nowMs < cached.expiresAtMs - 60_000 {
            return cached.url
        }

        do {
            let parsed: DirectMediaUrlResponse = try await requestJSON(
                method: "GET",
                path: "/api/media/\(encodeSegment(mediaId))/direct-url"
            )
            return directUrlLock.withLock {
                if let direct = parsed.url, !direct.isEmpty {
                    let expMs = parseIso8601Ms(parsed.expiresAt) ?? (nowMs + 12 * 60_000)
                    if directUrlCache.count > 128 { directUrlCache.removeAll() }
                    directUrlCache[mediaId] = CachedDirectUrl(url: direct, expiresAtMs: expMs)
                    return direct
                } else {
                    directUrlCache[mediaId] = CachedDirectUrl(url: nil, expiresAtMs: nowMs + 90_000)
                    return nil
                }
            }
        } catch {
            directUrlLock.withLock {
                directUrlCache[mediaId] = CachedDirectUrl(url: nil, expiresAtMs: nowMs + 90_000)
            }
            return nil
        }
    }

    public func invalidateDirectMediaUrl(mediaId: String) {
        directUrlLock.lock()
        directUrlCache.removeValue(forKey: mediaId)
        directUrlLock.unlock()
    }

    public func fetchByteRangeWithDirectFallback(
        mediaId: String,
        fallbackUrl: String,
        start: Int64,
        end: Int64
    ) async throws -> Data {
        if let direct = await getDirectMediaUrl(mediaId: mediaId) {
            do {
                return try await fetchByteRange(
                    using: directSession,
                    attachAuthCookies: false,
                    url: direct,
                    start: start,
                    end: end
                )
            } catch let err as ApiException {
                if err.status == 401 || err.status == 403 || err.status == 404 {
                    invalidateDirectMediaUrl(mediaId: mediaId)
                }
            } catch {
                invalidateDirectMediaUrl(mediaId: mediaId)
            }
        }
        return try await fetchByteRange(
            using: session,
            attachAuthCookies: true,
            url: fallbackUrl,
            start: start,
            end: end
        )
    }

    public func fetchByteRange(url: String, start: Int64, end: Int64) async throws -> Data {
        try await fetchByteRange(using: session, attachAuthCookies: true, url: url, start: start, end: end)
    }

    private func fetchByteRange(
        using client: URLSession,
        attachAuthCookies: Bool,
        url: String,
        start: Int64,
        end: Int64
    ) async throws -> Data {
        guard let u = URL(string: url) else {
            throw ApiException(status: 0, message: "Invalid byte range URL")
        }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if attachAuthCookies { attachCookies(to: &req) }

        let (data, response) = try await client.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ApiException(status: 0, message: "Invalid HTTP response")
        }
        if attachAuthCookies { cookieStore.saveFromResponse(http, url: u) }
        guard http.statusCode == 206 || http.statusCode == 200 else {
            throw ApiException(status: http.statusCode, message: "HTTP \(http.statusCode) fetching byte range \(start)-\(end)")
        }
        let expectedLen = end - start + 1
        if http.statusCode == 200 && Int64(data.count) > expectedLen {
            let safeStart = max(0, min(Int(start), data.count))
            let safeEnd = max(safeStart, min(Int(end + 1), data.count))
            return Data(data[safeStart..<safeEnd])
        }
        return data
    }

    public func fetchBytesWithProgressDirect(
        mediaId: String,
        fallbackUrl: String,
        expectedTotalBytes: Int64 = -1,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws -> Data {
        if let direct = await getDirectMediaUrl(mediaId: mediaId) {
            do {
                return try await executeBytesWithProgress(
                    client: directSession,
                    attachAuthCookies: false,
                    url: direct,
                    expectedTotalBytes: expectedTotalBytes,
                    onProgress: onProgress
                )
            } catch {
                invalidateDirectMediaUrl(mediaId: mediaId)
            }
        }
        return try await executeBytesWithProgress(
            client: session,
            attachAuthCookies: true,
            url: fallbackUrl,
            expectedTotalBytes: expectedTotalBytes,
            onProgress: onProgress
        )
    }

    public func fetchBytesWithProgress(
        url: String,
        expectedTotalBytes: Int64 = -1,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws -> Data {
        try await executeBytesWithProgress(
            client: session,
            attachAuthCookies: true,
            url: url,
            expectedTotalBytes: expectedTotalBytes,
            onProgress: onProgress
        )
    }

    /// Streams media directly to `destinationURL` on disk without buffering the file in RAM.
    /// Uses direct presigned URL when available (without leaking session cookies) and falls back
    /// to the authenticated Piks server URL on failure.
    public func downloadFileWithProgressDirect(
        mediaId: String,
        fallbackUrl: String,
        destinationURL: URL,
        expectedTotalBytes: Int64 = -1,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws {
        if let direct = await getDirectMediaUrl(mediaId: mediaId) {
            do {
                try await executeDownloadToFile(
                    client: directSession,
                    attachAuthCookies: false,
                    url: direct,
                    destinationURL: destinationURL,
                    expectedTotalBytes: expectedTotalBytes,
                    onProgress: onProgress
                )
                return
            } catch {
                invalidateDirectMediaUrl(mediaId: mediaId)
                try? FileManager.default.removeItem(at: destinationURL)
            }
        }
        try await executeDownloadToFile(
            client: session,
            attachAuthCookies: true,
            url: fallbackUrl,
            destinationURL: destinationURL,
            expectedTotalBytes: expectedTotalBytes,
            onProgress: onProgress
        )
    }

    public func downloadFileWithProgress(
        url: String,
        destinationURL: URL,
        expectedTotalBytes: Int64 = -1,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws {
        try await executeDownloadToFile(
            client: session,
            attachAuthCookies: true,
            url: url,
            destinationURL: destinationURL,
            expectedTotalBytes: expectedTotalBytes,
            onProgress: onProgress
        )
    }

    private func executeDownloadToFile(
        client: URLSession,
        attachAuthCookies: Bool,
        url: String,
        destinationURL: URL,
        expectedTotalBytes: Int64,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws {
        guard let u = URL(string: url) else {
            throw ApiException(status: 0, message: "Invalid download URL")
        }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        if attachAuthCookies { attachCookies(to: &req) }

        let delegate = StreamingDownloadProgressDelegate(
            expectedTotalBytes: expectedTotalBytes,
            onProgress: onProgress
        )
        let (tempURL, response) = try await client.download(for: req, delegate: delegate)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: tempURL)
            throw ApiException(status: 0, message: "Invalid HTTP response")
        }
        if attachAuthCookies { cookieStore.saveFromResponse(http, url: u) }
        guard (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw ApiException(status: http.statusCode, message: "HTTP \(http.statusCode) downloading media")
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        do {
            try fm.moveItem(at: tempURL, to: destinationURL)
        } catch {
            try? fm.removeItem(at: tempURL)
            try? fm.removeItem(at: destinationURL)
            throw error
        }

        let finalSize = (try? fm.attributesOfItem(atPath: destinationURL.path)[.size] as? Int64)
            ?? (http.expectedContentLength > 0 ? http.expectedContentLength : max(0, expectedTotalBytes))
        let total = http.expectedContentLength > 0 ? http.expectedContentLength : (finalSize > 0 ? finalSize : expectedTotalBytes)
        onProgress(finalSize, total > 0 ? total : finalSize)
    }

    private func executeBytesWithProgress(
        client: URLSession,
        attachAuthCookies: Bool,
        url: String,
        expectedTotalBytes: Int64,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) async throws -> Data {
        guard let u = URL(string: url) else {
            throw ApiException(status: 0, message: "Invalid download URL")
        }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        if attachAuthCookies { attachCookies(to: &req) }

        let (asyncBytes, response) = try await client.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ApiException(status: 0, message: "Invalid HTTP response")
        }
        if attachAuthCookies { cookieStore.saveFromResponse(http, url: u) }
        guard (200...299).contains(http.statusCode) else {
            throw ApiException(status: http.statusCode, message: "HTTP \(http.statusCode) fetching media")
        }
        let contentLen = http.expectedContentLength > 0 ? http.expectedContentLength : expectedTotalBytes
        var out = Data()
        if contentLen > 0 && contentLen <= 16 * 1024 * 1024 {
            out.reserveCapacity(Int(contentLen))
        }
        var totalRead: Int64 = 0
        var lastReported: Int64 = 0
        var chunk = [UInt8]()
        chunk.reserveCapacity(32 * 1024)

        for try await byte in asyncBytes {
            chunk.append(byte)
            if chunk.count >= 32 * 1024 {
                out.append(contentsOf: chunk)
                totalRead += Int64(chunk.count)
                chunk.removeAll(keepingCapacity: true)
                if totalRead - lastReported >= 32 * 1024 {
                    lastReported = totalRead
                    onProgress(totalRead, contentLen)
                }
            }
        }
        if !chunk.isEmpty {
            out.append(contentsOf: chunk)
            totalRead += Int64(chunk.count)
        }
        onProgress(totalRead, contentLen > 0 ? contentLen : totalRead)
        return out
    }

    // MARK: - Albums & Sharing

    public func listAlbums() async throws -> [AlbumSummary] {
        let resp: AlbumsResponse = try await requestJSON(method: "GET", path: "/api/albums")
        return resp.albums
    }

    public func listAlbumsWithShared() async throws -> AlbumsResponse {
        try await requestJSON(method: "GET", path: "/api/albums")
    }

    public func leaveSharedAlbum(albumId: String) async throws {
        let _: OkResponse = try await requestJSON(
            method: "DELETE",
            path: "/api/albums/\(encodeSegment(albumId))/leave"
        )
    }

    public func searchShareableUsers(query: String = "") async throws -> [ShareableUser] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let qItems = trimmed.isEmpty ? [] : [URLQueryItem(name: "q", value: trimmed)]
        let resp: ShareableUsersResponse = try await requestJSON(
            method: "GET",
            path: "/api/users/shareable",
            queryItems: qItems
        )
        return resp.users
    }

    public func getAlbumShares(albumId: String) async throws -> AlbumShareDetails {
        let resp: AlbumShareDetailsResponse = try await requestJSON(
            method: "GET",
            path: "/api/albums/\(encodeSegment(albumId))/shares"
        )
        return resp.shares
    }

    public func putAlbumShareKey(
        albumId: String,
        ownerWrappedAskB64: String? = nil,
        ownerAskIvB64: String? = nil,
        rotate: Bool = false,
        itemKeys: [(mediaId: String, wrappedFekB64: String, fekIvB64: String)] = [],
        recipientKeys: [(userId: String, wrappedAsk: PiksCryptoEngine.RecipientWrappedAsk)] = []
    ) async throws -> AlbumShareDetails {
        var body: [String: Any] = [:]
        if let v = ownerWrappedAskB64 { body["ownerWrappedAskB64"] = v }
        if let v = ownerAskIvB64 { body["ownerAskIvB64"] = v }
        if rotate { body["rotate"] = true }
        if !itemKeys.isEmpty {
            body["itemKeys"] = itemKeys.map { [
                "mediaId": $0.mediaId,
                "wrappedFekB64": $0.wrappedFekB64,
                "fekIvB64": $0.fekIvB64,
            ] }
        }
        if !recipientKeys.isEmpty {
            body["recipientKeys"] = recipientKeys.map { [
                "userId": $0.userId,
                "wrappedAskB64": $0.wrappedAsk.wrappedAskB64,
                "askIvB64": $0.wrappedAsk.askIvB64,
                "ephemeralPubB64": $0.wrappedAsk.ephemeralPubB64,
            ] }
        }
        let resp: AlbumShareDetailsResponse = try await requestJSONDict(
            method: "PUT",
            path: "/api/albums/\(encodeSegment(albumId))/share-key",
            body: body
        )
        return resp.shares
    }

    public func upsertAlbumUserShare(
        albumId: String,
        userId: String,
        canUpload: Bool,
        allowDownload: Bool,
        includeEncrypted: Bool,
        wrappedAsk: PiksCryptoEngine.RecipientWrappedAsk? = nil
    ) async throws -> AlbumShareDetails {
        var body: [String: Any] = [
            "userId": userId,
            "canUpload": canUpload,
            "allowDownload": allowDownload,
            "includeEncrypted": includeEncrypted,
        ]
        if let w = wrappedAsk {
            body["wrappedAskB64"] = w.wrappedAskB64
            body["askIvB64"] = w.askIvB64
            body["ephemeralPubB64"] = w.ephemeralPubB64
        }
        let resp: AlbumShareDetailsResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/shares/users",
            body: body
        )
        return resp.shares
    }

    public func updateAlbumUserShare(
        albumId: String,
        targetUserId: String,
        canUpload: Bool? = nil,
        allowDownload: Bool? = nil,
        includeEncrypted: Bool? = nil,
        wrappedAsk: PiksCryptoEngine.RecipientWrappedAsk? = nil
    ) async throws -> AlbumShareDetails {
        var body: [String: Any] = [:]
        if let v = canUpload { body["canUpload"] = v }
        if let v = allowDownload { body["allowDownload"] = v }
        if let v = includeEncrypted { body["includeEncrypted"] = v }
        if let w = wrappedAsk {
            body["wrappedAskB64"] = w.wrappedAskB64
            body["askIvB64"] = w.askIvB64
            body["ephemeralPubB64"] = w.ephemeralPubB64
        }
        let resp: AlbumShareDetailsResponse = try await requestJSONDict(
            method: "PATCH",
            path: "/api/albums/\(encodeSegment(albumId))/shares/users/\(encodeSegment(targetUserId))",
            body: body
        )
        return resp.shares
    }

    public func removeAlbumUserShare(albumId: String, targetUserId: String) async throws -> AlbumShareDetails {
        let resp: AlbumShareDetailsResponse = try await requestJSON(
            method: "DELETE",
            path: "/api/albums/\(encodeSegment(albumId))/shares/users/\(encodeSegment(targetUserId))"
        )
        return resp.shares
    }

    public func createAlbumPublicLink(
        albumId: String,
        label: String? = nil,
        password: String? = nil,
        expiresAt: String? = nil,
        allowDownload: Bool = true,
        includeEncrypted: Bool = false
    ) async throws -> CreatePublicLinkResponse {
        var body: [String: Any] = [
            "allowDownload": allowDownload,
            "includeEncrypted": includeEncrypted,
        ]
        if let v = label?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { body["label"] = v }
        if let v = password, !v.isEmpty { body["password"] = v }
        if let v = expiresAt, !v.isEmpty { body["expiresAt"] = v }
        return try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/shares/public",
            body: body
        )
    }

    public func deleteAlbumPublicLink(albumId: String, linkId: String) async throws -> AlbumShareDetails {
        let resp: AlbumShareDetailsResponse = try await requestJSON(
            method: "DELETE",
            path: "/api/albums/\(encodeSegment(albumId))/shares/public/\(encodeSegment(linkId))"
        )
        return resp.shares
    }

    public func getAlbum(id: String) async throws -> AlbumSummary {
        let resp: AlbumResponse = try await requestJSON(method: "GET", path: "/api/albums/\(encodeSegment(id))")
        return resp.album
    }

    public func createAlbum(
        name: String,
        description: String = "",
        mediaIds: [String] = []
    ) async throws -> AlbumSummary {
        var body: [String: Any] = ["name": name]
        if !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["description"] = description
        }
        if !mediaIds.isEmpty { body["mediaIds"] = mediaIds }
        let resp: AlbumResponse = try await requestJSONDict(method: "POST", path: "/api/albums", body: body)
        return resp.album
    }

    public func updateAlbum(
        id: String,
        name: String? = nil,
        description: String? = nil,
        coverMediaId: String? = nil,
        clearCover: Bool = false
    ) async throws -> AlbumSummary {
        var body: [String: Any] = [:]
        if let v = name { body["name"] = v }
        if let v = description { body["description"] = v }
        if clearCover {
            body["coverMediaId"] = NSNull()
        } else if let v = coverMediaId {
            body["coverMediaId"] = v
        }
        let resp: AlbumResponse = try await requestJSONDict(
            method: "PATCH",
            path: "/api/albums/\(encodeSegment(id))",
            body: body
        )
        return resp.album
    }

    public func deleteAlbum(id: String) async throws {
        let _: OkResponse = try await requestJSON(method: "DELETE", path: "/api/albums/\(encodeSegment(id))")
    }

    public func addAlbumItems(
        albumId: String,
        mediaIds: [String],
        sharedKeys: [(mediaId: String, wrappedFekB64: String, fekIvB64: String)] = []
    ) async throws -> AddAlbumItemsResponse {
        var body: [String: Any] = ["mediaIds": mediaIds]
        if !sharedKeys.isEmpty {
            body["sharedKeys"] = sharedKeys.map { [
                "mediaId": $0.mediaId,
                "wrappedFekB64": $0.wrappedFekB64,
                "fekIvB64": $0.fekIvB64,
            ] }
        }
        return try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/items",
            body: body
        )
    }

    public func removeAlbumItems(albumId: String, mediaIds: [String]) async throws -> AlbumSummary {
        let resp: AlbumResponse = try await requestJSONDict(
            method: "DELETE",
            path: "/api/albums/\(encodeSegment(albumId))/items",
            body: ["mediaIds": mediaIds]
        )
        return resp.album
    }

    // MARK: - Shared Album Comments, Replies, Reactions & Notifications

    /// Tells the other album members this user is (or stopped) typing (server v0.1.12+).
    public func sendTyping(albumId: String, typing: Bool) async throws {
        let _: OkResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/typing",
            body: ["typing": typing]
        )
    }

    public func listAlbumComments(albumId: String, since: String? = nil, limit: Int = 120) async throws -> AlbumCommentsResponse {
        var qi = [URLQueryItem(name: "limit", value: String(limit))]
        if let since, !since.isEmpty {
            qi.append(URLQueryItem(name: "since", value: since))
        }
        return try await requestJSON(
            method: "GET",
            path: "/api/albums/\(encodeSegment(albumId))/comments",
            queryItems: qi
        )
    }

    public func postAlbumComment(
        albumId: String,
        body: String,
        parentId: String? = nil,
        mediaId: String? = nil
    ) async throws -> AlbumComment {
        var payload: [String: Any] = ["body": body]
        if let parentId, !parentId.isEmpty { payload["parentId"] = parentId }
        if let mediaId, !mediaId.isEmpty { payload["mediaId"] = mediaId }
        let resp: AlbumCommentResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/comments",
            body: payload
        )
        return resp.comment
    }

    public func deleteAlbumComment(albumId: String, commentId: String) async throws {
        let _: OkResponse = try await requestJSON(
            method: "DELETE",
            path: "/api/albums/\(encodeSegment(albumId))/comments/\(encodeSegment(commentId))"
        )
    }

    public func toggleCommentReaction(albumId: String, commentId: String, emoji: String) async throws -> AlbumComment {
        let resp: AlbumCommentResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/albums/\(encodeSegment(albumId))/comments/\(encodeSegment(commentId))/reactions",
            body: ["emoji": emoji]
        )
        return resp.comment
    }

    public func listNotifications(unreadOnly: Bool = true, limit: Int = 30) async throws -> NotificationsResponse {
        var qi = [URLQueryItem(name: "limit", value: String(limit))]
        if unreadOnly { qi.append(URLQueryItem(name: "unreadOnly", value: "true")) }
        return try await requestJSON(method: "GET", path: "/api/notifications", queryItems: qi)
    }

    public func markNotificationsRead(ids: [String]? = nil, albumId: String? = nil) async throws {
        var payload: [String: Any] = [:]
        if let ids, !ids.isEmpty { payload["ids"] = ids }
        if let albumId, !albumId.isEmpty { payload["albumId"] = albumId }
        let _: OkResponse = try await requestJSONDict(method: "POST", path: "/api/notifications/read", body: payload)
    }

    /// Asks the server to push a test notification to this account's live devices (server v0.1.11+).
    public func sendTestNotification() async throws -> TestNotificationResponse {
        try await requestJSONDict(method: "POST", path: "/api/notifications/test", body: [:])
    }

    /// Streams real-time Server-Sent Events from `GET /api/events/stream` until cancelled or disconnected.
    /// Reads raw bytes directly (bypassing AsyncBytes.lines buffering) and disables gzip proxy buffering.
    public func streamRealtimeEvents(
        onEvent: @escaping @Sendable (RealtimeServerEvent) async -> Void
    ) async throws {
        let base = try baseUrl()
        guard let url = URL(string: "\(base)/api/events/stream") else {
            throw ApiException(status: 0, message: "Invalid SSE URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        attachCookies(to: &req)

        let (bytes, response) = try await sseSession.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ApiException(status: 0, message: "Invalid SSE response")
        }
        cookieStore.saveFromResponse(http, url: url)
        guard (200...299).contains(http.statusCode) else {
            throw ApiException(status: http.statusCode, message: "SSE HTTP \(http.statusCode)")
        }

        var lineBytes = [UInt8]()
        lineBytes.reserveCapacity(512)
        for try await byte in bytes {
            if Task.isCancelled { break }
            if byte == 0x0A { // '\n'
                if !lineBytes.isEmpty {
                    if lineBytes.last == 0x0D { lineBytes.removeLast() } // strip '\r'
                    if let line = String(bytes: lineBytes, encoding: .utf8), line.hasPrefix("data:") {
                        let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if let data = jsonStr.data(using: .utf8),
                           let evt = try? decoder.decode(RealtimeServerEvent.self, from: data) {
                            await onEvent(evt)
                        }
                    }
                    lineBytes.removeAll(keepingCapacity: true)
                }
            } else {
                lineBytes.append(byte)
            }
        }
    }

    // MARK: - Admin

    public func adminGetOverview() async throws -> AdminOverview {
        let resp: AdminOverviewResponse = try await requestJSON(method: "GET", path: "/api/admin/overview")
        return resp.overview
    }

    public func adminListUsers() async throws -> [AdminUserSummary] {
        let resp: AdminUsersResponse = try await requestJSON(method: "GET", path: "/api/admin/users")
        return resp.users
    }

    public func adminCreateUser(
        username: String,
        displayName: String?,
        password: String,
        role: String,
        quotaBytes: Int64,
        hideFromShareSearch: Bool = false
    ) async throws -> AdminUserSummary {
        var body: [String: Any] = [
            "username": username,
            "password": password,
            "role": role,
            "quotaBytes": quotaBytes,
        ]
        if let dn = displayName, !dn.trimmingCharacters(in: .whitespaces).isEmpty { body["displayName"] = dn }
        if hideFromShareSearch { body["hideFromShareSearch"] = true }
        let resp: AdminUserResponse = try await requestJSONDict(method: "POST", path: "/api/admin/users", body: body)
        return resp.user
    }

    public func adminUpdateUser(
        id: String,
        displayName: String? = nil,
        role: String? = nil,
        quotaBytes: Int64? = nil,
        isDisabled: Bool? = nil,
        hideFromShareSearch: Bool? = nil,
        setupWizardCompleted: Bool? = nil,
        newPassword: String? = nil
    ) async throws {
        var body: [String: Any] = [:]
        if let v = displayName { body["displayName"] = v }
        if let v = role { body["role"] = v }
        if let v = quotaBytes { body["quotaBytes"] = v }
        if let v = isDisabled { body["isDisabled"] = v }
        if let v = hideFromShareSearch { body["hideFromShareSearch"] = v }
        if let v = setupWizardCompleted { body["setupWizardCompleted"] = v }
        if let v = newPassword, !v.isEmpty { body["newPassword"] = v }
        let _: OkResponse = try await requestJSONDict(
            method: "PATCH",
            path: "/api/admin/users/\(encodeSegment(id))",
            body: body
        )
    }

    public func adminRevokeUserSessions(id: String) async throws -> Int {
        let resp: AdminRevokeSessionsResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/admin/users/\(encodeSegment(id))/revoke-sessions",
            body: [:]
        )
        return resp.revoked
    }

    public func adminDeleteUser(id: String) async throws {
        let _: OkResponse = try await requestJSON(method: "DELETE", path: "/api/admin/users/\(encodeSegment(id))")
    }

    public func adminGetStorage() async throws -> StorageHealthInfo {
        let resp: AdminStorageResponse = try await requestJSON(method: "GET", path: "/api/admin/storage")
        return resp.storage
    }

    public func adminRetrySync() async throws -> Int {
        let resp: AdminRetrySyncResponse = try await requestJSONDict(
            method: "POST",
            path: "/api/admin/storage/retry-sync",
            body: [:]
        )
        return resp.queued
    }

    public func adminGetSettings() async throws -> SystemSettings {
        let resp: AdminSettingsResponse = try await requestJSON(method: "GET", path: "/api/admin/settings")
        return resp.settings
    }

    public func adminUpdateSettings(
        allowRegistration: Bool? = nil,
        defaultUserQuotaBytes: Int64? = nil,
        trashRetentionDays: Int? = nil,
        requireEncryption: Bool? = nil
    ) async throws -> SystemSettings {
        var body: [String: Any] = [:]
        if let v = allowRegistration { body["allowRegistration"] = v }
        if let v = defaultUserQuotaBytes { body["defaultUserQuotaBytes"] = v }
        if let v = trashRetentionDays { body["trashRetentionDays"] = v }
        if let v = requireEncryption { body["requireEncryption"] = v }
        let resp: AdminSettingsResponse = try await requestJSONDict(
            method: "PATCH",
            path: "/api/admin/settings",
            body: body
        )
        return resp.settings
    }

    // MARK: - Internals

    private func buildURL(path: String, queryItems: [URLQueryItem] = [], overrideBaseUrl: String? = nil) throws -> URL {
        let root = SettingsStore.normalizeServerUrl(overrideBaseUrl ?? baseUrl())
        guard !root.isEmpty else {
            throw ApiException(status: 0, message: "Server URL is not configured")
        }
        guard var comps = URLComponents(string: "\(root)\(path)") else {
            throw ApiException(status: 0, message: "Invalid server URL")
        }
        if !queryItems.isEmpty {
            var existing = comps.queryItems ?? []
            existing.append(contentsOf: queryItems)
            comps.queryItems = existing
        }
        guard let url = comps.url else {
            throw ApiException(status: 0, message: "Invalid request URL")
        }
        return url
    }

    private func requestJSON<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        overrideBaseUrl: String? = nil,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> T {
        let url = try buildURL(path: path, queryItems: queryItems, overrideBaseUrl: overrideBaseUrl)
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let timeoutInterval {
            req.timeoutInterval = timeoutInterval
        }
        attachCookies(to: &req)
        return try await executeAndParse(req)
    }

    private func requestJSONDict<T: Decodable>(
        method: String,
        path: String,
        body: [String: Any],
        overrideBaseUrl: String? = nil
    ) async throws -> T {
        let raw = try JSONSerialization.data(withJSONObject: body, options: [])
        return try await requestRawJSON(method: method, path: path, rawBody: raw, overrideBaseUrl: overrideBaseUrl)
    }

    private func requestRawJSON<T: Decodable>(
        method: String,
        path: String,
        rawBody: Data,
        overrideBaseUrl: String? = nil
    ) async throws -> T {
        let url = try buildURL(path: path, overrideBaseUrl: overrideBaseUrl)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = rawBody
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        attachCookies(to: &req)
        return try await executeAndParse(req)
    }

    private func requestBinary<T: Decodable>(
        method: String,
        path: String,
        data: Data
    ) async throws -> T {
        let url = try buildURL(path: path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = data
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        attachCookies(to: &req)
        return try await executeAndParse(req)
    }

    private func attachCookies(to request: inout URLRequest) {
        if let url = request.url, let cookieHeader = cookieStore.cookieHeader(for: url) {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
    }

    private func executeAndParse<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ApiException(status: 0, message: "Invalid HTTP response")
        }
        if let url = request.url {
            cookieStore.saveFromResponse(http, url: url)
        }
        guard (200...299).contains(http.statusCode) else {
            var msg = "Request failed (\(http.statusCode))"
            var code: String? = nil
            var expectedOffset: Int64? = nil
            if let errBody = try? decoder.decode(ApiErrorBody.self, from: data) {
                if let e = errBody.error, !e.isEmpty { msg = e }
                code = errBody.code
                expectedOffset = errBody.expectedOffset
            }
            throw ApiException(status: http.statusCode, message: msg, code: code, expectedOffset: expectedOffset)
        }
        return try decoder.decode(T.self, from: data)
    }

    private func encodeSegment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?&=#+%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func parseIso8601Ms(_ raw: String?) -> Int64? {
        guard let raw, !raw.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: raw) { return Int64(d.timeIntervalSince1970 * 1000) }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: raw) { return Int64(d.timeIntervalSince1970 * 1000) }
        return nil
    }
}

private final class StreamingDownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let expectedTotalBytes: Int64
    private let onProgress: @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void

    init(
        expectedTotalBytes: Int64,
        onProgress: @escaping @Sendable (_ bytesRead: Int64, _ totalBytes: Int64) -> Void
    ) {
        self.expectedTotalBytes = expectedTotalBytes
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedTotalBytes
        onProgress(totalBytesWritten, total)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // Handled by URLSession.download(for:delegate:) async return value.
    }
}
