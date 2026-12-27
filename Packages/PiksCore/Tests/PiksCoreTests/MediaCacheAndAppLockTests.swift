import XCTest
@testable import PiksCore

final class MediaCacheAndAppLockTests: XCTestCase {
    func testMediaCacheIsolatesVaultAndEvictsLru() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("piks_cache_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = PiksMediaCache(rootDir: root, maxBytesProvider: { 1000 })
        cache.put(key: "std1", bytes: Data(repeating: 1, count: 400), vault: false)
        cache.put(key: "vault1", bytes: Data(repeating: 2, count: 400), vault: true)

        XCTAssertEqual(cache.get(key: "std1", vault: false)?.count, 400)
        XCTAssertEqual(cache.get(key: "vault1", vault: true)?.count, 400)
        XCTAssertEqual(cache.stats().vaultBytes, 400)

        cache.clearVault()
        XCTAssertNil(cache.get(key: "vault1", vault: true))
        XCTAssertNotNil(cache.get(key: "std1", vault: false))
        XCTAssertEqual(cache.stats().vaultBytes, 0)

        // Trigger LRU eviction over 1000-byte cap
        cache.put(key: "std2", bytes: Data(repeating: 3, count: 450), vault: false)
        cache.put(key: "std3", bytes: Data(repeating: 4, count: 450), vault: false)
        XCTAssertLessThanOrEqual(cache.stats().usedBytes, 1000)
    }

    func testThumbnailCacheIsIsolatedAndCiphertextSurvivesVaultLock() throws {
        final class LimitBox: @unchecked Sendable {
            var value: Int64
            init(_ value: Int64) { self.value = value }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("piks_thumb_cache_test_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let thumbLimit = LimitBox(2500)
        let cache = PiksMediaCache(
            rootDir: root,
            maxBytesProvider: { 1500 },
            maxThumbBytesProvider: { thumbLimit.value }
        )

        let thumb1 = Data(repeating: 7, count: 800)
        let thumbCipher = Data(repeating: 9, count: 900)
        let thumbVaultPlain = Data(repeating: 5, count: 700)

        cache.put(key: PiksMediaCache.photoThumbKey("t1"), bytes: thumb1, vault: false)
        cache.putThumbCipher(mediaId: "enc1", bytes: thumbCipher)
        cache.put(key: PiksMediaCache.photoThumbKey("enc1"), bytes: thumbVaultPlain, vault: true)

        // Filling and evicting the full media pool must never evict thumbnails
        cache.put(key: PiksMediaCache.photoFullKey("p1"), bytes: Data(repeating: 1, count: 900), vault: false)
        cache.put(key: PiksMediaCache.photoFullKey("p2"), bytes: Data(repeating: 2, count: 900), vault: false)

        XCTAssertEqual(cache.get(key: PiksMediaCache.photoThumbKey("t1"), vault: false), thumb1)
        XCTAssertEqual(cache.getThumbCipher(mediaId: "enc1"), thumbCipher)
        XCTAssertEqual(cache.get(key: PiksMediaCache.photoThumbKey("enc1"), vault: true), thumbVaultPlain)

        // Vault lock clears decrypted vault thumbnails while preserving encrypted ciphertext thumbnails
        cache.clearVault()
        XCTAssertNil(cache.get(key: PiksMediaCache.photoThumbKey("enc1"), vault: true))
        XCTAssertEqual(cache.getThumbCipher(mediaId: "enc1"), thumbCipher)
        XCTAssertEqual(cache.get(key: PiksMediaCache.photoThumbKey("t1"), vault: false), thumb1)

        let s = cache.stats()
        XCTAssertEqual(s.thumbUsedBytes, 1700)
        XCTAssertEqual(s.thumbCipherBytes, 900)
        XCTAssertEqual(s.thumbFileCount, 2)

        // Lowering thumbnail limit evicts thumbnails only, leaving full media intact
        thumbLimit.value = 1000
        cache.trimThumbToMaxBytes()
        XCTAssertLessThanOrEqual(cache.stats().thumbUsedBytes, 1000)
        XCTAssertNotNil(cache.get(key: PiksMediaCache.photoFullKey("p2"), vault: false))

        // clearThumbCache clears only thumbnails; clearAll clears everything including ciphertext
        cache.clearThumbCache()
        XCTAssertEqual(cache.stats().thumbUsedBytes, 0)
        XCTAssertNil(cache.getThumbCipher(mediaId: "enc1"))
        XCTAssertNotNil(cache.get(key: PiksMediaCache.photoFullKey("p2"), vault: false))

        cache.clearAll()
        XCTAssertEqual(cache.stats().usedBytes, 0)
        XCTAssertEqual(cache.stats().thumbUsedBytes, 0)
    }

    func testSettingsStoreMaxThumbCacheDefaultsTo100Mb() {
        let suiteName = "com.piks.tests.thumbsetting.\(UUID().uuidString)"
        let store = SettingsStore(suiteName: suiteName)
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(SettingsStore.defaultMaxCacheMb, 2048)
        XCTAssertEqual(store.maxCacheSizeMb, 2048)
        XCTAssertEqual(SettingsStore.defaultMaxThumbCacheMb, 500)
        XCTAssertEqual(store.maxThumbCacheSizeMb, 500)

        store.setMaxThumbCacheSizeMb(250)
        XCTAssertEqual(store.maxThumbCacheSizeMb, 250)

        store.setMaxThumbCacheSizeMb(99999)
        XCTAssertEqual(store.maxThumbCacheSizeMb, 2048)

        store.setMaxThumbCacheSizeMb(-5)
        XCTAssertEqual(store.maxThumbCacheSizeMb, 0)
    }

    func testCloudServerUrlIsHiddenByDisplayLabel() {
        let cloudUrl = PiksCoreInfo.defaultCloudURL
        XCTAssertTrue(PiksCoreInfo.isCloudServerURL(cloudUrl))
        XCTAssertTrue(PiksCoreInfo.isCloudServerURL("\(cloudUrl)/"))
        XCTAssertTrue(PiksCoreInfo.isCloudServerURL(""))
        XCTAssertEqual(PiksCoreInfo.displayServerLabel(for: cloudUrl), "Piks Cloud")
        XCTAssertFalse(PiksCoreInfo.displayServerLabel(for: cloudUrl).lowercased().contains("doomtrain"))
        XCTAssertFalse(PiksCoreInfo.isCloudServerURL("https://photos.example.com"))
        XCTAssertEqual(PiksCoreInfo.displayServerLabel(for: "https://photos.example.com/"), "https://photos.example.com")

        let status5Gb = SetupStatusResponse(
            needsSetup: false,
            allowRegistration: true,
            freeQuotaBytes: 1_073_741_824,
            defaultUserQuotaBytes: 5 * 1_073_741_824
        )
        XCTAssertEqual(status5Gb.freeQuotaSubtitle(), "Includes 5 GB free encrypted storage")

        let statusUnlimited = SetupStatusResponse(
            needsSetup: false,
            allowRegistration: true,
            freeQuotaBytes: 0,
            defaultUserQuotaBytes: 0
        )
        XCTAssertEqual(statusUnlimited.freeQuotaSubtitle(), "Includes free encrypted storage")
    }

    func testPinHasherVerifiesCorrectPinAndRejectsWrongPin() {
        let record = PinHasher.hashPin("2580")
        XCTAssertTrue(PinHasher.verifyPin("2580", storedRecord: record))
        XCTAssertFalse(PinHasher.verifyPin("0000", storedRecord: record))
        XCTAssertFalse(PinHasher.verifyPin("2580", storedRecord: "malformed"))
    }

    func testPinSanitizationAndValidationRejectsNonDigitsAndNonAscii() {
        XCTAssertEqual(PinHasher.sanitizePinInput("12a3-4b5678"), "123456")
        XCTAssertEqual(PinHasher.sanitizePinInput("١٢٣٤"), "")
        XCTAssertTrue(PinHasher.isValidPin("2580"))
        XCTAssertTrue(PinHasher.isValidPin("123456"))
        XCTAssertFalse(PinHasher.isValidPin("123"))
        XCTAssertFalse(PinHasher.isValidPin("1234567"))
        XCTAssertFalse(PinHasher.isValidPin("12a4"))
        XCTAssertFalse(PinHasher.isValidPin("١٢٣٤"))
    }

    func testTrackedLocalFilePathsExcludesFinishedTasks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("piks_tracked_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let queuedFile = dir.appendingPathComponent("queued.jpg")
        let failedFile = dir.appendingPathComponent("failed.jpg")
        let doneFile = dir.appendingPathComponent("done.jpg")
        for f in [queuedFile, failedFile, doneFile] {
            try Data([1, 2, 3]).write(to: f)
        }

        let db = try PiksDatabase(dbURL: dir.appendingPathComponent("db.sqlite"))
        db.insertTasks([
            UploadTaskEntity(uriString: queuedFile.absoluteString, displayName: "queued.jpg", mimeType: "image/jpeg", mediaType: "photo", fileSize: 3, status: UploadTaskStatus.queued),
            UploadTaskEntity(uriString: failedFile.absoluteString, displayName: "failed.jpg", mimeType: "image/jpeg", mediaType: "photo", fileSize: 3, status: UploadTaskStatus.failed),
            UploadTaskEntity(uriString: doneFile.absoluteString, displayName: "done.jpg", mimeType: "image/jpeg", mediaType: "photo", fileSize: 3, status: UploadTaskStatus.done),
        ])

        let tracked = db.getTrackedLocalFilePaths()
        XCTAssertTrue(tracked.contains(queuedFile.resolvingSymlinksInPath().standardizedFileURL.path))
        XCTAssertTrue(tracked.contains(failedFile.resolvingSymlinksInPath().standardizedFileURL.path))
        XCTAssertFalse(tracked.contains(doneFile.resolvingSymlinksInPath().standardizedFileURL.path))
    }

    func testDatabaseQueueOrderingAndCrud() throws {
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("piks_db_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let db = try PiksDatabase(dbURL: dbURL)
        let id1 = db.insertTask(UploadTaskEntity(
            uriString: "file:///a.jpg",
            displayName: "a.jpg",
            mimeType: "image/jpeg",
            mediaType: "photo",
            fileSize: 100,
            status: UploadTaskStatus.done
        ))
        let id2 = db.insertTask(UploadTaskEntity(
            uriString: "file:///b.jpg",
            displayName: "b.jpg",
            mimeType: "image/jpeg",
            mediaType: "photo",
            fileSize: 200,
            status: UploadTaskStatus.queued
        ))

        XCTAssertGreaterThan(id1, 0)
        XCTAssertGreaterThan(id2, 0)
        XCTAssertEqual(db.getPendingCount(), 1)

        let all = db.getAllTasks()
        XCTAssertEqual(all.count, 2)
        // Queued/active tasks must appear ahead of finished tasks
        XCTAssertEqual(all[0].displayName, "b.jpg")
        XCTAssertEqual(all[1].displayName, "a.jpg")

        db.clearCompletedTasks()
        XCTAssertEqual(db.getAllTasks().count, 1)
    }

    func testSettingsStoreCachedUserProfileScopedByServerAndClearedOnLogout() {
        let suiteName = "com.piks.tests.settings.\(UUID().uuidString)"
        let store = SettingsStore(suiteName: suiteName)
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let profile = UserProfile(
            id: "u1",
            username: "alice",
            displayName: "Alice",
            role: "admin",
            hasVault: true
        )
        store.saveCachedUserProfile(profile, serverUrl: "https://piks.example.test/")

        let loaded = store.loadCachedUserProfile(forServerUrl: "https://piks.example.test")
        XCTAssertEqual(loaded, profile)
        XCTAssertNil(store.loadCachedUserProfile(forServerUrl: "https://other.example.test"))

        store.saveCachedUserProfile(nil, serverUrl: "https://piks.example.test")
        XCTAssertNil(store.loadCachedUserProfile(forServerUrl: "https://piks.example.test"))
    }
}
