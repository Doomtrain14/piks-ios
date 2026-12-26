import XCTest
@testable import PiksCore

final class PiksCoreSmokeTests: XCTestCase {
    func testArgon2idLinksAndProducesDeterministicOutput() throws {
        let salt = Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16])
        let k1 = try PiksCoreInfo.argon2idSmoke(passphrase: "piks-smoke", salt: salt)
        let k2 = try PiksCoreInfo.argon2idSmoke(passphrase: "piks-smoke", salt: salt)
        XCTAssertEqual(k1.count, 32)
        XCTAssertEqual(k1, k2)
    }

    func testSharedPasteboardChunkerStreamsAndReassemblesMultipleVideos() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("piks_chunker_test_\(UUID().uuidString)", isDirectory: true)
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let v1Bytes = Data((0..<(200 * 1024)).map { UInt8($0 & 0xFF) })
        let v2Bytes = Data((0..<(140 * 1024)).map { UInt8(($0 * 7) & 0xFF) })
        let v1URL = root.appendingPathComponent("clip_one.mp4")
        let v2URL = root.appendingPathComponent("clip_two.mov")
        try v1Bytes.write(to: v1URL)
        try v2Bytes.write(to: v2URL)

        let sources = [
            SharedPasteboardChunker.SourceFile(fileURL: v1URL, filename: "clip_one.mp4", mediaType: "video", fileSize: Int64(v1Bytes.count)),
            SharedPasteboardChunker.SourceFile(fileURL: v2URL, filename: "clip_two.mov", mediaType: "video", fileSize: Int64(v2Bytes.count)),
        ]
        let manifest = SharedPasteboardChunker.buildManifest(sources: sources, chunkSizeBytes: 64 * 1024)
        XCTAssertEqual(manifest.files.count, 2)
        XCTAssertEqual(manifest.files[0].chunkCount, 4) // ceil(200/64)
        XCTAssertEqual(manifest.files[1].chunkCount, 3) // ceil(140/64)
        XCTAssertEqual(manifest.totalChunkCount, 7)

        var storedChunks: [String: Data] = [:]
        var lastEmitted = 0
        try SharedPasteboardChunker.streamChunks(sources: sources, manifest: manifest) { meta, data, emitted, total in
            XCTAssertEqual(meta.transferId, manifest.transferId)
            XCTAssertEqual(total, 7)
            lastEmitted = emitted
            storedChunks["\(meta.fileIndex):\(meta.chunkIndex)"] = data
        }
        XCTAssertEqual(lastEmitted, 7)
        XCTAssertEqual(storedChunks.count, 7)

        let reassembled = SharedPasteboardChunker.reassembleToDirectory(manifest: manifest, inboxDir: inbox) { fIdx, cIdx in
            storedChunks["\(fIdx):\(cIdx)"]
        }
        XCTAssertEqual(reassembled.count, 2)
        XCTAssertEqual(try Data(contentsOf: reassembled[0]), v1Bytes)
        XCTAssertEqual(try Data(contentsOf: reassembled[1]), v2Bytes)

        // Missing chunk must not produce a corrupted partial file
        let brokenInbox = root.appendingPathComponent("broken_inbox", isDirectory: true)
        storedChunks.removeValue(forKey: "1:1")
        let partial = SharedPasteboardChunker.reassembleToDirectory(manifest: manifest, inboxDir: brokenInbox) { fIdx, cIdx in
            storedChunks["\(fIdx):\(cIdx)"]
        }
        XCTAssertEqual(partial.count, 1)
        XCTAssertEqual(partial[0].lastPathComponent, "clip_one.mp4")
    }

    func testAlbumAddFeedbackFormatterSeparatesAddedMediaAndDuplicates() {
        let items = [
            AlbumAddFeedbackFormatter.SelectedItem(id: "1", mediaType: "photo", alreadyInAlbumLocally: false),
            AlbumAddFeedbackFormatter.SelectedItem(id: "2", mediaType: "photo", alreadyInAlbumLocally: true),
            AlbumAddFeedbackFormatter.SelectedItem(id: "3", mediaType: "video", alreadyInAlbumLocally: false),
        ]

        // 1 new photo + 1 new video, 1 duplicate already in album
        XCTAssertEqual(
            AlbumAddFeedbackFormatter.format(
                albumName: "Trip",
                selectedItems: items,
                totalRequested: 3,
                serverAdded: 2
            ),
            "Added 1 photo and 1 video to \"Trip\" (1 already in album)"
        )

        // All newly added
        XCTAssertEqual(
            AlbumAddFeedbackFormatter.format(
                albumName: "Trip",
                selectedItems: items,
                totalRequested: 3,
                serverAdded: 3
            ),
            "Added 2 photos and 1 video to \"Trip\""
        )

        // All duplicates (multiple)
        XCTAssertEqual(
            AlbumAddFeedbackFormatter.format(
                albumName: "Trip",
                selectedItems: items,
                totalRequested: 3,
                serverAdded: 0
            ),
            "3 already in \"Trip\""
        )

        // Single duplicate
        XCTAssertEqual(
            AlbumAddFeedbackFormatter.format(
                albumName: "Trip",
                selectedItems: [items[1]],
                totalRequested: 1,
                serverAdded: 0
            ),
            "Already in \"Trip\""
        )

        // Same-type partial duplicate even if local albumIds was stale
        let allPhotos = [
            AlbumAddFeedbackFormatter.SelectedItem(id: "p1", mediaType: "photo", alreadyInAlbumLocally: false),
            AlbumAddFeedbackFormatter.SelectedItem(id: "p2", mediaType: "photo", alreadyInAlbumLocally: false),
            AlbumAddFeedbackFormatter.SelectedItem(id: "p3", mediaType: "photo", alreadyInAlbumLocally: false),
        ]
        XCTAssertEqual(
            AlbumAddFeedbackFormatter.format(
                albumName: "Family",
                selectedItems: allPhotos,
                totalRequested: 3,
                serverAdded: 1
            ),
            "Added 1 photo to \"Family\" (2 already in album)"
        )
    }
}
