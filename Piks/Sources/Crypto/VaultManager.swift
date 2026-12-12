import Foundation
import Observation
import PiksCore

public enum VaultStatus: Equatable, Sendable {
    case loading
    case notSetup
    case locked
    case unlocked
}

/// Manages the user's zero-knowledge Master Key in RAM, auto-lock timeout,
/// opt-in Keychain persistence for background encrypted backups / Face ID / App Lock linking,
/// X25519 album share key resolution, and RAM caches for decrypted metadata & thumbnails.
@Observable
public final class VaultManager: @unchecked Sendable {
    private static let keyBackgroundMk = "vault_bg_master_key"
    private static let keyAppLockMk = "vault_applock_master_key"
    private static let keyBiometricVaultMk = "vault_biometric_master_key"

    private let api: PiksApiClient
    private let keychain: KeychainHelper
    private let onClearVaultDiskCache: () -> Void

    public private(set) var status: VaultStatus = .loading
    public private(set) var bundle: VaultKeyBundle? = nil
    public private(set) var backgroundKeyPersisted: Bool = false
    public private(set) var biometricVaultEnabled: Bool = false
    public private(set) var metaVersion: Int64 = 0
    public private(set) var shareKeyVersion: Int64 = 0
    public private(set) var autoLockDeadlineEpochMs: Int64? = nil

    private let lock = NSLock()
    private var masterKey: Data? = nil
    private var dedupKey: Data? = nil
    private var shareKeypair: PiksCryptoEngine.ShareKeypair? = nil
    private var autoLockMinutes: Int = 30
    private var autoLockTask: Task<Void, Never>? = nil

    private var metadataCache: [String: EncryptedMediaMetadata] = [:]
    private var fileKeyCache: [String: Data] = [:]
    private var albumShareKeyCache: [String: Data] = [:]
    private let decryptedThumbCache = NSCache<NSString, NSData>()

    public init(
        api: PiksApiClient,
        keychain: KeychainHelper,
        onClearVaultDiskCache: @escaping () -> Void = {}
    ) {
        self.api = api
        self.keychain = keychain
        self.onClearVaultDiskCache = onClearVaultDiskCache
        self.backgroundKeyPersisted = keychain.contains(key: Self.keyBackgroundMk)
        self.biometricVaultEnabled = keychain.contains(key: Self.keyBiometricVaultMk)
        self.decryptedThumbCache.countLimit = 120
    }

    public func isUnlocked() -> Bool {
        lock.lock()
        let hasMk = masterKey != nil
        lock.unlock()
        return hasMk && status == .unlocked
    }

    public func getMasterKeyCopy() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return masterKey.map { Data($0) }
    }

    public func getDedupKeyCopy() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return dedupKey.map { Data($0) }
    }

    /// Used by background upload workers: returns RAM keys if unlocked, or Keychain persisted MK.
    public func getBackgroundKeys() -> (masterKey: Data, dedupKey: Data)? {
        lock.lock()
        if let mk = masterKey, let dk = dedupKey {
            let copy = (Data(mk), Data(dk))
            lock.unlock()
            return copy
        }
        lock.unlock()
        guard let persistedMk = keychain.getData(forKey: Self.keyBackgroundMk) else { return nil }
        let derivedDedup = PiksCryptoEngine.deriveDedupSubkey(masterKey: persistedMk)
        return (persistedMk, derivedDedup)
    }

    public func refreshFromServer(autoLockMins: Int) async {
        lock.lock()
        self.autoLockMinutes = autoLockMins
        lock.unlock()

        await MainActor.run { self.status = .loading }
        do {
            let fetched = try await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = fetched }
            if fetched == nil {
                clearRamKeys()
                disableBackgroundKeyPersistence()
                disableAppLockVaultLink()
                await MainActor.run { self.status = .notSetup }
            } else {
                lock.lock()
                let hasMk = masterKey != nil
                lock.unlock()
                await MainActor.run { self.status = hasMk ? .unlocked : .locked }
                if hasMk { scheduleAutoLock() }
            }
        } catch {
            lock.lock()
            let hasMk = masterKey != nil
            lock.unlock()
            await MainActor.run { self.status = hasMk ? .unlocked : .locked }
        }
    }

    public func setupVault(passphrase: String) async throws -> String {
        let created = try await Task.detached(priority: .userInitiated) {
            try PiksCryptoEngine.createVaultBundle(passphrase: passphrase)
        }.value
        let savedBundle = try await api.setupVault(payload: created.setupPayload)
        setRamKeys(created.masterKey)
        await ensureShareKeypairLoaded(mk: created.masterKey, currentBundle: savedBundle)
        await MainActor.run {
            self.bundle = savedBundle
            self.status = .unlocked
        }
        scheduleAutoLock()
        return created.recoveryKeyText
    }

    public func unlockWithPassphrase(_ passphrase: String) async throws {
        var currentBundle = await MainActor.run { self.bundle }
        if currentBundle == nil {
            currentBundle = try await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = currentBundle }
        }
        guard let currentBundle else {
            throw NSError(domain: "VaultManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Vault has not been initialized yet"])
        }
        let mk = try await Task.detached(priority: .userInitiated) {
            try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: currentBundle, passphrase: passphrase)
        }.value
        setRamKeys(mk)
        await ensureShareKeypairLoaded(mk: mk, currentBundle: currentBundle)
        await MainActor.run { self.status = .unlocked }
        scheduleAutoLock()
    }

    public func unlockWithRecoveryKey(_ recoveryKeyText: String) async throws {
        var currentBundle = await MainActor.run { self.bundle }
        if currentBundle == nil {
            currentBundle = try await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = currentBundle }
        }
        guard let currentBundle else {
            throw NSError(domain: "VaultManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Vault has not been initialized yet"])
        }
        let mk = try await Task.detached(priority: .userInitiated) {
            try PiksCryptoEngine.unwrapMasterKeyWithRecovery(bundle: currentBundle, recoveryKeyText: recoveryKeyText)
        }.value
        setRamKeys(mk)
        await ensureShareKeypairLoaded(mk: mk, currentBundle: currentBundle)
        await MainActor.run { self.status = .unlocked }
        scheduleAutoLock()
    }

    public func rotatePassphrase(newPassphrase: String) async throws {
        guard let mk = getMasterKeyCopy() else {
            throw NSError(domain: "VaultManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unlock vault before rotating passphrase"])
        }
        let payload = try await Task.detached(priority: .userInitiated) {
            try PiksCryptoEngine.rewrapMasterKeyForNewPassphrase(masterKey: mk, newPassphrase: newPassphrase)
        }.value
        let updated = try await api.rotateVaultPassphrase(payload: payload)
        await MainActor.run { self.bundle = updated }
    }

    @discardableResult
    public func enableBackgroundKeyPersistence() -> Bool {
        guard let mk = getMasterKeyCopy() else { return false }
        keychain.putData(mk, forKey: Self.keyBackgroundMk)
        Task { @MainActor in self.backgroundKeyPersisted = true }
        return true
    }

    public func disableBackgroundKeyPersistence() {
        keychain.remove(key: Self.keyBackgroundMk)
        Task { @MainActor in self.backgroundKeyPersisted = false }
    }

    public func hasAppLockVaultLink() -> Bool {
        keychain.contains(key: Self.keyAppLockMk)
    }

    @discardableResult
    public func enableAppLockVaultLink() -> Bool {
        guard let mk = getMasterKeyCopy() else { return false }
        keychain.putData(mk, forKey: Self.keyAppLockMk)
        return true
    }

    public func disableAppLockVaultLink() {
        keychain.remove(key: Self.keyAppLockMk)
    }

    public func hasBiometricVaultUnlock() -> Bool {
        keychain.contains(key: Self.keyBiometricVaultMk)
    }

    @discardableResult
    public func enableBiometricVaultUnlock() -> Bool {
        guard let mk = getMasterKeyCopy() else { return false }
        keychain.putData(mk, forKey: Self.keyBiometricVaultMk)
        Task { @MainActor in self.biometricVaultEnabled = true }
        return true
    }

    public func disableBiometricVaultUnlock() {
        keychain.remove(key: Self.keyBiometricVaultMk)
        Task { @MainActor in self.biometricVaultEnabled = false }
    }

    public func unlockFromBiometricVault() async -> Bool {
        if getMasterKeyCopy() != nil {
            await MainActor.run { self.status = .unlocked }
            scheduleAutoLock()
            return true
        }
        guard let persistedMk = keychain.getData(forKey: Self.keyBiometricVaultMk)
            ?? keychain.getData(forKey: Self.keyAppLockMk) else {
            return false
        }
        setRamKeys(persistedMk)
        var b = await MainActor.run { self.bundle }
        if b == nil {
            b = try? await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = b }
        }
        if let b {
            await ensureShareKeypairLoaded(mk: persistedMk, currentBundle: b)
        }
        await MainActor.run { self.status = .unlocked }
        scheduleAutoLock()
        return true
    }

    @discardableResult
    public func unlockFromAppLockLink() -> Bool {
        if getMasterKeyCopy() != nil {
            Task { @MainActor in self.status = .unlocked }
            scheduleAutoLock()
            return true
        }
        guard let persistedMk = keychain.getData(forKey: Self.keyAppLockMk) else { return false }
        setRamKeys(persistedMk)
        Task { @MainActor in self.status = .unlocked }
        scheduleAutoLock()
        Task {
            var b = await MainActor.run { self.bundle }
            if b == nil {
                b = try? await api.getVaultKeyBundle()
                await MainActor.run { self.bundle = b }
            }
            if let b {
                await ensureShareKeypairLoaded(mk: persistedMk, currentBundle: b)
            }
        }
        return true
    }

    public func touchActivity() {
        if getMasterKeyCopy() != nil {
            scheduleAutoLock()
        }
    }

    public func updateAutoLockMinutes(_ minutes: Int) {
        lock.lock()
        autoLockMinutes = minutes
        let hasMk = masterKey != nil
        lock.unlock()
        if hasMk { scheduleAutoLock() }
    }

    public func lockVault() {
        clearRamKeys()
        onClearVaultDiskCache()
        Task { @MainActor in
            self.status = self.bundle != nil ? .locked : .notSetup
        }
    }

    public func resetOnLogout() {
        clearRamKeys()
        onClearVaultDiskCache()
        disableBackgroundKeyPersistence()
        disableAppLockVaultLink()
        disableBiometricVaultUnlock()
        Task { @MainActor in
            self.bundle = nil
            self.status = .loading
        }
    }

    // MARK: - Album Share Keys & Item File Keys

    public func registerAlbumShareKey(albumId: String, ask: Data) {
        lock.lock()
        albumShareKeyCache[albumId]?.zeroOut()
        albumShareKeyCache[albumId] = Data(ask)
        lock.unlock()
        Task { @MainActor in
            self.shareKeyVersion += 1
            self.metaVersion += 1
        }
    }

    public func getCachedAlbumShareKey(albumId: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return albumShareKeyCache[albumId].map { Data($0) }
    }

    public func resolveAlbumShareKey(album: AlbumSummary) async -> Data? {
        if let cached = getCachedAlbumShareKey(albumId: album.id) { return cached }
        guard let mk = getMasterKeyCopy() else { return nil }

        if !album.isSharedWithMe,
           let wrapped = album.ownerWrappedAskB64, !wrapped.isEmpty,
           let iv = album.ownerAskIvB64, !iv.isEmpty {
            if let ask = try? PiksCryptoEngine.unwrapAlbumShareKeyForOwner(
                masterKey: mk,
                ownerWrappedAskB64: wrapped,
                ownerAskIvB64: iv
            ) {
                registerAlbumShareKey(albumId: album.id, ask: ask)
                return ask
            }
        }

        if album.isSharedWithMe, let recipWrap = album.recipientWrappedAsk {
            lock.lock()
            var kp = shareKeypair
            lock.unlock()
            if kp == nil {
                var b = await MainActor.run { self.bundle }
                if b == nil {
                    b = try? await api.getVaultKeyBundle()
                    await MainActor.run { self.bundle = b }
                }
                if let b {
                    await ensureShareKeypairLoaded(mk: mk, currentBundle: b)
                }
                lock.lock()
                kp = shareKeypair
                lock.unlock()
            }
            if let kp,
               let ask = try? PiksCryptoEngine.unwrapAlbumShareKeyForRecipient(
                   myPrivateKey: kp.privateKey,
                   myPublicKey: kp.publicKey,
                   wrappedAskB64: recipWrap.wrappedAskB64,
                   askIvB64: recipWrap.askIvB64,
                   ephemeralPubB64: recipWrap.ephemeralPubB64
               ) {
                registerAlbumShareKey(albumId: album.id, ask: ask)
                return ask
            }
        }
        return nil
    }

    private func ensureShareKeypairLoaded(mk: Data, currentBundle: VaultKeyBundle) async {
        if let pubB64 = currentBundle.sharePublicKeyB64, !pubB64.isEmpty,
           let privB64 = currentBundle.wrappedSharePrivateKeyB64, !privB64.isEmpty,
           let ivB64 = currentBundle.sharePrivateKeyIvB64, !ivB64.isEmpty,
           let pub = try? PiksCryptoEngine.fromBase64(pubB64),
           let priv = try? PiksCryptoEngine.unwrapSharePrivateKey(
               masterKey: mk,
               wrappedSharePrivateKeyB64: privB64,
               sharePrivateKeyIvB64: ivB64
           ) {
            lock.lock()
            shareKeypair = PiksCryptoEngine.ShareKeypair(publicKey: pub, privateKey: priv)
            lock.unlock()
            return
        }

        // Seamless one-time backfill for existing Vault accounts
        do {
            var kp = PiksCryptoEngine.generateShareKeypair()
            let (wrappedPriv, privIv) = try PiksCryptoEngine.wrapSharePrivateKey(masterKey: mk, privateKey: kp.privateKey)
            let saved = try await api.putVaultShareKeypair(
                sharePublicKeyB64: PiksCryptoEngine.toBase64(kp.publicKey),
                wrappedSharePrivateKeyB64: wrappedPriv,
                sharePrivateKeyIvB64: privIv
            )
            await MainActor.run { self.bundle = saved }
            if let pubB64 = saved.sharePublicKeyB64, !pubB64.isEmpty,
               let privB64 = saved.wrappedSharePrivateKeyB64, !privB64.isEmpty,
               let ivB64 = saved.sharePrivateKeyIvB64, !ivB64.isEmpty,
               let pub = try? PiksCryptoEngine.fromBase64(pubB64),
               let priv = try? PiksCryptoEngine.unwrapSharePrivateKey(
                   masterKey: mk,
                   wrappedSharePrivateKeyB64: privB64,
                   sharePrivateKeyIvB64: ivB64
               ) {
                kp.privateKey.zeroOut()
                lock.lock()
                shareKeypair = PiksCryptoEngine.ShareKeypair(publicKey: pub, privateKey: priv)
                lock.unlock()
            } else {
                lock.lock()
                shareKeypair = kp
                lock.unlock()
            }
        } catch {
            // Best-effort backfill
        }
    }

    public func unwrapItemFileKey(_ item: MediaItem) -> Data? {
        lock.lock()
        if let cached = fileKeyCache[item.id] {
            let copy = Data(cached)
            lock.unlock()
            return copy
        }
        let mk = masterKey
        let askMap = albumShareKeyCache
        lock.unlock()

        if let mk,
           let encFek = item.encryptedFileKeyB64, !encFek.isEmpty,
           let fekIv = item.fileKeyIvB64, !fekIv.isEmpty,
           let unwrapped = try? PiksCryptoEngine.unwrapFileKey(
               masterKey: mk,
               encryptedFileKeyB64: encFek,
               fileKeyIvB64: fekIv
           ) {
            lock.lock()
            fileKeyCache[item.id] = Data(unwrapped)
            lock.unlock()
            return unwrapped
        }

        if let sharedFek = item.sharedEncryptedFileKeyB64, !sharedFek.isEmpty,
           let sharedIv = item.sharedFileKeyIvB64, !sharedIv.isEmpty {
            var candidates: [Data] = []
            for aid in item.albumIds ?? [] {
                if let ask = askMap[aid] { candidates.append(ask) }
            }
            candidates.append(contentsOf: askMap.values)
            for ask in candidates {
                if let unwrapped = try? PiksCryptoEngine.unwrapFileKeyForAlbum(
                    albumShareKey: ask,
                    wrappedFekB64: sharedFek,
                    fekIvB64: sharedIv
                ) {
                    lock.lock()
                    fileKeyCache[item.id] = Data(unwrapped)
                    lock.unlock()
                    return unwrapped
                }
            }
        }
        return nil
    }

    public func getCachedMetadata(mediaId: String) -> EncryptedMediaMetadata? {
        lock.lock()
        defer { lock.unlock() }
        return metadataCache[mediaId]
    }

    public func putCachedMetadata(mediaId: String, meta: EncryptedMediaMetadata) {
        lock.lock()
        metadataCache[mediaId] = meta
        lock.unlock()
        Task { @MainActor in self.metaVersion += 1 }
    }

    public func getDecryptedMetadata(for item: MediaItem) async -> EncryptedMediaMetadata? {
        guard item.isEncrypted else { return nil }
        if let cached = getCachedMetadata(mediaId: item.id) { return cached }
        guard let encMeta = item.encryptedMetadataB64, let metaIv = item.metadataIvB64 else { return nil }

        guard var fek = unwrapItemFileKey(item) else { return nil }
        defer { fek.zeroOut() }
        if let meta = try? PiksCryptoEngine.decryptMetadata(
            fileKey: fek,
            encryptedMetadataB64: encMeta,
            metadataIvB64: metaIv
        ) {
            putCachedMetadata(mediaId: item.id, meta: meta)
            return meta
        }
        return nil
    }

    public func getCachedDecryptedThumb(mediaId: String) -> Data? {
        decryptedThumbCache.object(forKey: mediaId as NSString) as Data?
    }

    public func putCachedDecryptedThumb(mediaId: String, bytes: Data) {
        decryptedThumbCache.setObject(bytes as NSData, forKey: mediaId as NSString)
    }

    // MARK: - Internals

    private func setRamKeys(_ mk: Data) {
        clearRamKeys()
        let dk = PiksCryptoEngine.deriveDedupSubkey(masterKey: mk)
        lock.lock()
        masterKey = Data(mk)
        dedupKey = dk
        lock.unlock()
    }

    private func clearRamKeys() {
        lock.lock()
        autoLockTask?.cancel()
        autoLockTask = nil
        masterKey?.zeroOut()
        masterKey = nil
        dedupKey?.zeroOut()
        dedupKey = nil
        for k in fileKeyCache.keys { fileKeyCache[k]?.zeroOut() }
        fileKeyCache.removeAll()
        for k in albumShareKeyCache.keys { albumShareKeyCache[k]?.zeroOut() }
        albumShareKeyCache.removeAll()
        shareKeypair?.privateKey.zeroOut()
        shareKeypair = nil
        metadataCache.removeAll()
        decryptedThumbCache.removeAllObjects()
        lock.unlock()

        Task { @MainActor in
            self.autoLockDeadlineEpochMs = nil
            self.metaVersion += 1
        }
    }

    private func scheduleAutoLock() {
        lock.lock()
        autoLockTask?.cancel()
        let mins = autoLockMinutes
        if mins <= 0 {
            autoLockTask = nil
            lock.unlock()
            Task { @MainActor in self.autoLockDeadlineEpochMs = nil }
            return
        }
        let durationNs = UInt64(mins) * 60 * 1_000_000_000
        let deadlineMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(mins) * 60_000
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: durationNs)
            guard !Task.isCancelled else { return }
            self?.lockVault()
        }
        autoLockTask = task
        lock.unlock()

        Task { @MainActor in
            self.autoLockDeadlineEpochMs = deadlineMs
        }
    }
}
