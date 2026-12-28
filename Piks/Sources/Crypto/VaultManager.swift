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

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let keychain: KeychainHelper
    @ObservationIgnored private let onClearVaultDiskCache: () -> Void
    @ObservationIgnored private let onLog: @Sendable (String) -> Void
    @ObservationIgnored private let cryptoQueue = DispatchQueue(label: "com.piks.ios.vault.crypto", qos: .userInitiated, attributes: .concurrent)

    // Observable UI state — MUST only be mutated on the main thread
    public private(set) var status: VaultStatus = .loading
    public private(set) var bundle: VaultKeyBundle? = nil
    public private(set) var backgroundKeyPersisted: Bool = false
    public private(set) var biometricVaultEnabled: Bool = false
    public private(set) var metaVersion: Int64 = 0
    public private(set) var shareKeyVersion: Int64 = 0
    public private(set) var autoLockDeadlineEpochMs: Int64? = nil

    // Thread-safe internal key material & caches — NEVER trigger SwiftUI observation
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var masterKey: Data? = nil
    @ObservationIgnored private var dedupKey: Data? = nil
    @ObservationIgnored private var shareKeypair: PiksCryptoEngine.ShareKeypair? = nil
    @ObservationIgnored private var autoLockMinutes: Int = 30
    @ObservationIgnored private var autoLockTask: Task<Void, Never>? = nil
    /// Sleep-aware monotonic deadline (`mach_continuous_time`) + wall-clock deadline so Vault auto-lock
    /// fires immediately on foreground wake even after hours of iOS suspension.
    @ObservationIgnored private var autoLockDeadlineMono: ContinuousClock.Instant? = nil
    @ObservationIgnored private var autoLockDeadlineWallMs: Int64? = nil
    @ObservationIgnored private var hasKnownVault: Bool = false

    @ObservationIgnored private var metadataCache: [String: EncryptedMediaMetadata] = [:]
    @ObservationIgnored private var fileKeyCache: [String: Data] = [:]
    @ObservationIgnored private var albumShareKeyCache: [String: Data] = [:]
    @ObservationIgnored private let decryptedThumbCache = NSCache<NSString, NSData>()

    public init(
        api: PiksApiClient,
        keychain: KeychainHelper,
        onClearVaultDiskCache: @escaping () -> Void = {},
        onLog: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.api = api
        self.keychain = keychain
        self.onClearVaultDiskCache = onClearVaultDiskCache
        self.onLog = onLog
        self.backgroundKeyPersisted = keychain.contains(key: Self.keyBackgroundMk)
        self.biometricVaultEnabled = keychain.contains(key: Self.keyBiometricVaultMk)
        self.decryptedThumbCache.countLimit = 120
    }

    /// Always reads `status` FIRST so SwiftUI `@Observable` always subscribes to `vault.status`
    /// even when currently locked (`masterKey == nil`).
    public func isUnlocked() -> Bool {
        guard status == .unlocked else { return false }
        return lock.withLock { masterKey != nil }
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

    public func applyOfflineFallback(hasVault: Bool, autoLockMins: Int) {
        lock.lock()
        self.autoLockMinutes = autoLockMins
        self.hasKnownVault = hasVault || (masterKey != nil)
        let hasMk = masterKey != nil
        lock.unlock()
        Task { @MainActor in
            self.status = hasMk ? .unlocked : (hasVault ? .locked : .notSetup)
        }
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
                lock.lock()
                self.hasKnownVault = false
                lock.unlock()
                clearRamKeys()
                disableBackgroundKeyPersistence()
                disableAppLockVaultLink()
                await MainActor.run { self.status = .notSetup }
            } else {
                lock.lock()
                self.hasKnownVault = true
                let hasMk = masterKey != nil
                lock.unlock()
                await MainActor.run { self.status = hasMk ? .unlocked : .locked }
                if hasMk { scheduleAutoLock() }
            }
        } catch {
            lock.lock()
            let hasMk = masterKey != nil
            let knownVault = hasKnownVault
            lock.unlock()
            await MainActor.run {
                if hasMk {
                    self.status = .unlocked
                } else if self.bundle != nil || knownVault {
                    self.status = .locked
                } else {
                    self.status = .notSetup
                }
            }
        }
    }

    public func setupVault(passphrase: String) async throws -> String {
        let t0 = Date()
        let created = try await runCryptoOffCooperativePool {
            try PiksCryptoEngine.createVaultBundle(passphrase: passphrase)
        }
        onLog("Derived new Vault bundle in \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        let savedBundle = try await api.setupVault(payload: created.setupPayload)
        setRamKeys(created.masterKey)
        tryUnwrapLocalShareKeypair(mk: created.masterKey, currentBundle: savedBundle)
        await MainActor.run {
            self.bundle = savedBundle
            self.status = .unlocked
        }
        scheduleAutoLock()
        scheduleShareKeypairBackfillIfNeeded(mk: created.masterKey, currentBundle: savedBundle)
        return created.recoveryKeyText
    }

    public func unlockWithDerivedMasterKey(_ derivedMasterKey: Data, bundle providedBundle: VaultKeyBundle? = nil) async {
        var resolved = providedBundle
        if resolved == nil {
            resolved = try? await api.getVaultKeyBundle()
        }
        setRamKeys(derivedMasterKey, notifyMeta: false)
        if let resolved {
            lock.lock()
            hasKnownVault = true
            lock.unlock()
            tryUnwrapLocalShareKeypair(mk: derivedMasterKey, currentBundle: resolved)
            await MainActor.run {
                self.bundle = resolved
                self.status = .unlocked
            }
            scheduleShareKeypairBackfillIfNeeded(mk: derivedMasterKey, currentBundle: resolved)
        } else {
            await MainActor.run { self.status = .unlocked }
        }
        scheduleAutoLock()
    }

    public func unlockWithPassphrase(_ passphrase: String, deferStatusBroadcast: Bool = false) async throws {
        let t0 = Date()
        var currentBundle = await MainActor.run { self.bundle }
        if currentBundle == nil {
            onLog("Fetching Vault key bundle from server...")
            currentBundle = try await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = currentBundle }
        }
        guard let currentBundle else {
            throw NSError(domain: "VaultManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Vault has not been initialized yet"])
        }
        let kp = currentBundle.kdfParams
        onLog("Unwrapping MK via \(kp.algorithm) (m=\(kp.memoryKiB)KiB, t=\(kp.timeCost), p=\(kp.parallelism))")
        let mk = try await runCryptoOffCooperativePool {
            try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: currentBundle, passphrase: passphrase)
        }
        onLog("Unwrapped MK in \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        setRamKeys(mk, notifyMeta: false)
        tryUnwrapLocalShareKeypair(mk: mk, currentBundle: currentBundle)
        scheduleShareKeypairBackfillIfNeeded(mk: mk, currentBundle: currentBundle)
        if !deferStatusBroadcast {
            await commitUnlockedState()
        }
    }

    public func unlockWithRecoveryKey(_ recoveryKeyText: String, deferStatusBroadcast: Bool = false) async throws {
        let t0 = Date()
        var currentBundle = await MainActor.run { self.bundle }
        if currentBundle == nil {
            onLog("Fetching Vault key bundle from server...")
            currentBundle = try await api.getVaultKeyBundle()
            await MainActor.run { self.bundle = currentBundle }
        }
        guard let currentBundle else {
            throw NSError(domain: "VaultManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Vault has not been initialized yet"])
        }
        let mk = try await runCryptoOffCooperativePool {
            try PiksCryptoEngine.unwrapMasterKeyWithRecovery(bundle: currentBundle, recoveryKeyText: recoveryKeyText)
        }
        onLog("Unwrapped MK via recovery key in \(Int(Date().timeIntervalSince(t0) * 1000))ms")
        setRamKeys(mk, notifyMeta: false)
        tryUnwrapLocalShareKeypair(mk: mk, currentBundle: currentBundle)
        scheduleShareKeypairBackfillIfNeeded(mk: mk, currentBundle: currentBundle)
        if !deferStatusBroadcast {
            await commitUnlockedState()
        }
    }

    @MainActor
    public func setBundle(_ bundle: VaultKeyBundle?) {
        self.bundle = bundle
    }

    public func installUnlockedMasterKey(_ mk: Data, bundle: VaultKeyBundle) {
        setRamKeys(mk, notifyMeta: false)
        tryUnwrapLocalShareKeypair(mk: mk, currentBundle: bundle)
        scheduleShareKeypairBackfillIfNeeded(mk: mk, currentBundle: bundle)
    }

    @MainActor
    public func commitUnlockedState() {
        self.status = .unlocked
        scheduleAutoLock()
    }

    public func rotatePassphrase(newPassphrase: String) async throws {
        guard let mk = getMasterKeyCopy() else {
            throw NSError(domain: "VaultManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unlock vault before rotating passphrase"])
        }
        let payload = try await runCryptoOffCooperativePool {
            try PiksCryptoEngine.rewrapMasterKeyForNewPassphrase(masterKey: mk, newPassphrase: newPassphrase)
        }
        let updated = try await api.rotateVaultPassphrase(payload: payload)
        await MainActor.run { self.bundle = updated }
    }

    private func runCryptoOffCooperativePool<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            cryptoQueue.async {
                do {
                    cont.resume(returning: try work())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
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
    public func hasPersistedDeviceVaultKey() -> Bool {
        keychain.contains(key: Self.keyAppLockMk) ||
            keychain.contains(key: Self.keyBiometricVaultMk) ||
            keychain.contains(key: Self.keyBackgroundMk)
    }

    public func unlockFromAppLockLink() -> Bool {
        if getMasterKeyCopy() != nil {
            Task { @MainActor in self.status = .unlocked }
            scheduleAutoLock()
            return true
        }
        guard let persistedMk = keychain.getData(forKey: Self.keyAppLockMk)
            ?? keychain.getData(forKey: Self.keyBiometricVaultMk)
            ?? keychain.getData(forKey: Self.keyBackgroundMk) else { return false }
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
        let hadKnownVault: Bool = lock.withLock { hasKnownVault || masterKey != nil }
        clearRamKeys(notifyMeta: false)
        onClearVaultDiskCache()
        let apply: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.autoLockDeadlineEpochMs = nil
            self.status = (self.bundle != nil || hadKnownVault) ? .locked : .notSetup
            self.metaVersion += 1
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Checks whether the Vault auto-lock deadline elapsed while the device was asleep / suspended.
    /// Locks the Vault immediately if expired, or re-arms the timer for the exact remaining duration.
    /// Returns `true` if the Vault was locked by this check.
    @discardableResult
    public func checkAutoLockExpiration() -> Bool {
        let nowMono = ContinuousClock.now
        let nowWallMs = Int64(Date().timeIntervalSince1970 * 1000)

        enum Action {
            case none
            case lockNow
            case reschedule(ContinuousClock.Instant, Int64)
        }

        let action: Action = lock.withLock {
            guard masterKey != nil else { return .none }
            if autoLockMinutes <= 0 { return .none }
            let monoExpired = autoLockDeadlineMono.map { nowMono >= $0 } ?? false
            let wallExpired = autoLockDeadlineWallMs.map { nowWallMs >= $0 } ?? false
            if monoExpired || wallExpired {
                return .lockNow
            }
            if let monoDl = autoLockDeadlineMono, let wallDl = autoLockDeadlineWallMs {
                return .reschedule(monoDl, wallDl)
            }
            return .none
        }

        switch action {
        case .none:
            return false
        case .lockNow:
            lockVault()
            return true
        case .reschedule(let monoDl, let wallDl):
            armAutoLockTask(deadlineMono: monoDl, deadlineWallMs: wallDl)
            return false
        }
    }

    public func resetOnLogout() {
        lock.withLock { hasKnownVault = false }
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

    @discardableResult
    private func tryUnwrapLocalShareKeypair(mk: Data, currentBundle: VaultKeyBundle) -> Bool {
        if let pubB64 = currentBundle.sharePublicKeyB64, !pubB64.isEmpty,
           let privB64 = currentBundle.wrappedSharePrivateKeyB64, !privB64.isEmpty,
           let ivB64 = currentBundle.sharePrivateKeyIvB64, !ivB64.isEmpty,
           let pub = try? PiksCryptoEngine.fromBase64(pubB64),
           let priv = try? PiksCryptoEngine.unwrapSharePrivateKey(
               masterKey: mk,
               wrappedSharePrivateKeyB64: privB64,
               sharePrivateKeyIvB64: ivB64
           ) {
            lock.withLock {
                shareKeypair = PiksCryptoEngine.ShareKeypair(publicKey: pub, privateKey: priv)
            }
            return true
        }
        return false
    }

    private func scheduleShareKeypairBackfillIfNeeded(mk: Data, currentBundle: VaultKeyBundle) {
        let alreadyLoaded = lock.withLock { shareKeypair != nil }
        guard !alreadyLoaded else { return }
        let mkCopy = Data(mk)
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.ensureShareKeypairLoaded(mk: mkCopy, currentBundle: currentBundle)
        }
    }

    private func ensureShareKeypairLoaded(mk: Data, currentBundle: VaultKeyBundle) async {
        if tryUnwrapLocalShareKeypair(mk: mk, currentBundle: currentBundle) {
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
            if !tryUnwrapLocalShareKeypair(mk: mk, currentBundle: saved) {
                lock.withLock { shareKeypair = kp }
            } else {
                kp.privateKey.zeroOut()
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

    public func putCachedMetadata(mediaId: String, meta: EncryptedMediaMetadata, notify: Bool = true) {
        lock.withLock {
            metadataCache[mediaId] = meta
        }
        if notify {
            Task { @MainActor in self.metaVersion += 1 }
        }
    }

    /// Batch-decrypts metadata on a background GCD queue and triggers at most ONE MainActor version bump.
    public func warmDecryptedMetadata(for items: [MediaItem]) {
        let encrypted = items.filter { $0.isEncrypted && $0.encryptedMetadataB64 != nil && $0.metadataIvB64 != nil }
        guard !encrypted.isEmpty else { return }
        cryptoQueue.async { [weak self] in
            guard let self else { return }
            var decryptedCount = 0
            for item in encrypted {
                if self.getCachedMetadata(mediaId: item.id) != nil { continue }
                guard let encMeta = item.encryptedMetadataB64, let metaIv = item.metadataIvB64 else { continue }
                guard var fek = self.unwrapItemFileKey(item) else { continue }
                defer { fek.zeroOut() }
                if let meta = try? PiksCryptoEngine.decryptMetadata(
                    fileKey: fek,
                    encryptedMetadataB64: encMeta,
                    metadataIvB64: metaIv
                ) {
                    self.putCachedMetadata(mediaId: item.id, meta: meta, notify: false)
                    decryptedCount += 1
                }
            }
            if decryptedCount > 0 {
                Task { @MainActor [weak self] in
                    self?.metaVersion += 1
                }
            }
        }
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

    private func setRamKeys(_ mk: Data, notifyMeta: Bool = true) {
        clearRamKeys(notifyMeta: notifyMeta)
        let dk = PiksCryptoEngine.deriveDedupSubkey(masterKey: mk)
        lock.lock()
        masterKey = Data(mk)
        dedupKey = dk
        lock.unlock()
        // Always persist Keychain-wrapped copy so unified App & Vault Lock and background backups work seamlessly (wiped on logout)
        _ = keychain.setData(mk, forKey: Self.keyAppLockMk)
        _ = keychain.setData(mk, forKey: Self.keyBackgroundMk)
        Task { @MainActor in self.backgroundKeyPersisted = true }
    }

    private func clearRamKeys(notifyMeta: Bool = true) {
        lock.lock()
        autoLockTask?.cancel()
        autoLockTask = nil
        autoLockDeadlineMono = nil
        autoLockDeadlineWallMs = nil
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

        if notifyMeta {
            Task { @MainActor in
                self.autoLockDeadlineEpochMs = nil
                self.metaVersion += 1
            }
        }
    }

    private func scheduleAutoLock() {
        let mins: Int = lock.withLock {
            autoLockTask?.cancel()
            autoLockTask = nil
            if autoLockMinutes <= 0 {
                autoLockDeadlineMono = nil
                autoLockDeadlineWallMs = nil
            }
            return autoLockMinutes
        }
        if mins <= 0 {
            Task { @MainActor in self.autoLockDeadlineEpochMs = nil }
            return
        }
        let deadlineMono = ContinuousClock.now.advanced(by: .seconds(mins * 60))
        let deadlineWallMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(mins) * 60_000
        armAutoLockTask(deadlineMono: deadlineMono, deadlineWallMs: deadlineWallMs)
    }

    private func armAutoLockTask(deadlineMono: ContinuousClock.Instant, deadlineWallMs: Int64) {
        lock.lock()
        autoLockTask?.cancel()
        autoLockDeadlineMono = deadlineMono
        autoLockDeadlineWallMs = deadlineWallMs
        let task = Task { [weak self] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                let remaining = clock.now.duration(to: deadlineMono)
                if remaining <= .zero {
                    break
                }
                do {
                    try await clock.sleep(until: deadlineMono, tolerance: .seconds(1))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.lockVault()
        }
        autoLockTask = task
        lock.unlock()

        Task { @MainActor in
            self.autoLockDeadlineEpochMs = deadlineWallMs
        }
    }
}
