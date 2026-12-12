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

    func testPinHasherVerifiesCorrectPinAndRejectsWrongPin() {
        let record = PinHasher.hashPin("2580")
        XCTAssertTrue(PinHasher.verifyPin("2580", storedRecord: record))
        XCTAssertFalse(PinHasher.verifyPin("0000", storedRecord: record))
        XCTAssertFalse(PinHasher.verifyPin("2580", storedRecord: "malformed"))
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
}
