import XCTest
@testable import PiksCore

final class PiksCryptoEngineTests: XCTestCase {
    func testHeaderEncodeDecodeRoundTrip() throws {
        let noncePrefix = Data([1, 2, 3, 4, 5, 6, 7, 8])
        let header = Piks1Format.Header(
            cipherId: Piks1Format.cipherAes256Gcm,
            chunkSize: Piks1Format.defaultChunkSize,
            noncePrefix: noncePrefix,
            plaintextSize: 9_876_543_210
        )
        let encoded = try Piks1Format.encodeHeader(header)
        XCTAssertEqual(encoded.count, 32)
        XCTAssertEqual(encoded[0], UInt8(ascii: "P"))
        XCTAssertEqual(encoded[1], UInt8(ascii: "I"))
        XCTAssertEqual(encoded[2], UInt8(ascii: "K"))
        XCTAssertEqual(encoded[3], UInt8(ascii: "S"))
        XCTAssertEqual(encoded[4], 0x01)

        let decoded = try Piks1Format.decodeHeader(encoded)
        XCTAssertEqual(decoded, header)
    }

    func testChunkBufferAndStreamEncryptDecryptMatch() async throws {
        let fileKey = PiksCryptoEngine.randomBytes(32)
        let chunkSize = 8192
        let plaintext = Data((0..<25_000).map { UInt8(($0 * 31 + 7) & 0xFF) })

        let encrypted = try PiksCryptoEngine.encryptBufferPiks1(
            plaintext: plaintext,
            fileKey: fileKey,
            chunkSize: chunkSize
        )
        let expectedSize = Piks1Format.getEncryptedTotalSize(
            plaintextSize: Int64(plaintext.count),
            chunkSize: chunkSize
        )
        XCTAssertEqual(Int64(encrypted.count), expectedSize)

        let decrypted = try PiksCryptoEngine.decryptBufferPiks1(ciphertext: encrypted, fileKey: fileKey)
        XCTAssertEqual(decrypted, plaintext)

        // Streaming encryption with same nonce prefix must produce byte-identical ciphertext
        let header = try Piks1Format.decodeHeader(encrypted)
        let tmpPlain = FileManager.default.temporaryDirectory.appendingPathComponent("piks_plain_\(UUID().uuidString).bin")
        try plaintext.write(to: tmpPlain)
        defer { try? FileManager.default.removeItem(at: tmpPlain) }

        var streamed = Data()
        try await PiksCryptoEngine.encryptStreamPiks1(
            fileURL: tmpPlain,
            plaintextSize: Int64(plaintext.count),
            fileKey: fileKey,
            chunkSize: chunkSize,
            noncePrefix: header.noncePrefix
        ) { seg in
            streamed.append(seg)
        }
        XCTAssertEqual(streamed, encrypted)

        // Streaming decryption must produce identical plaintext
        let tmpEnc = FileManager.default.temporaryDirectory.appendingPathComponent("piks_enc_\(UUID().uuidString).bin")
        let tmpOut = FileManager.default.temporaryDirectory.appendingPathComponent("piks_out_\(UUID().uuidString).bin")
        try encrypted.write(to: tmpEnc)
        defer {
            try? FileManager.default.removeItem(at: tmpEnc)
            try? FileManager.default.removeItem(at: tmpOut)
        }
        _ = try PiksCryptoEngine.decryptStreamPiks1(inputURL: tmpEnc, outputURL: tmpOut, fileKey: fileKey)
        XCTAssertEqual(try Data(contentsOf: tmpOut), plaintext)
    }

    func testEmptyFileProducesAuthenticatedSingleChunk() throws {
        let fileKey = PiksCryptoEngine.randomBytes(32)
        let encrypted = try PiksCryptoEngine.encryptBufferPiks1(plaintext: Data(), fileKey: fileKey, chunkSize: 4096)
        XCTAssertEqual(encrypted.count, 32 + 16)
        let decrypted = try PiksCryptoEngine.decryptBufferPiks1(ciphertext: encrypted, fileKey: fileKey)
        XCTAssertEqual(decrypted.count, 0)
    }

    func testRandomAccessRangeDecryptionAcrossChunkBoundaries() throws {
        let fileKey = PiksCryptoEngine.randomBytes(32)
        let chunkSize = 4096
        let plaintext = Data((0..<15_000).map { UInt8($0 % 251) })
        let encrypted = try PiksCryptoEngine.encryptBufferPiks1(plaintext: plaintext, fileKey: fileKey, chunkSize: chunkSize)
        let header = try Piks1Format.decodeHeader(encrypted)

        let start: Int64 = 3900
        let end: Int64 = 9100
        let decryptedRange = try PiksCryptoEngine.decryptRangePiks1(
            header: header,
            fileKey: fileKey,
            start: start,
            end: end
        ) { encStart, encEnd in
            Data(encrypted[Int(encStart)...Int(encEnd)])
        }

        let expectedSlice = Data(plaintext[Int(start)...Int(end)])
        XCTAssertEqual(decryptedRange, expectedSlice)
    }

    func testVaultPassphraseRecoveryAndRotationRoundTrip() throws {
        let testParams = VaultKdfParams(algorithm: "argon2id", timeCost: 2, memoryKiB: 4096, parallelism: 1)
        let created = try PiksCryptoEngine.createVaultBundle(passphrase: "correct horse battery staple", kdfParams: testParams)
        let bundle = VaultKeyBundle(
            keyVersion: 1,
            kdfParams: created.setupPayload.kdfParams,
            kdfSaltB64: created.setupPayload.kdfSaltB64,
            wrappedMasterKeyB64: created.setupPayload.wrappedMasterKeyB64,
            wrapIvB64: created.setupPayload.wrapIvB64,
            recoveryWrappedMkB64: created.setupPayload.recoveryWrappedMkB64,
            recoveryWrapIvB64: created.setupPayload.recoveryWrapIvB64,
            sharePublicKeyB64: created.setupPayload.sharePublicKeyB64,
            wrappedSharePrivateKeyB64: created.setupPayload.wrappedSharePrivateKeyB64,
            sharePrivateKeyIvB64: created.setupPayload.sharePrivateKeyIvB64
        )

        let unwrappedByPass = try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: bundle, passphrase: "correct horse battery staple")
        XCTAssertEqual(unwrappedByPass, created.masterKey)

        let unwrappedByRec = try PiksCryptoEngine.unwrapMasterKeyWithRecovery(bundle: bundle, recoveryKeyText: created.recoveryKeyText)
        XCTAssertEqual(unwrappedByRec, created.masterKey)

        XCTAssertThrowsError(try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: bundle, passphrase: "wrong"))

        let rotated = try PiksCryptoEngine.rewrapMasterKeyForNewPassphrase(
            masterKey: created.masterKey,
            newPassphrase: "new secret passphrase",
            kdfParams: testParams
        )
        let rotatedBundle = VaultKeyBundle(
            keyVersion: 2,
            kdfParams: rotated.kdfParams,
            kdfSaltB64: rotated.kdfSaltB64,
            wrappedMasterKeyB64: rotated.wrappedMasterKeyB64,
            wrapIvB64: rotated.wrapIvB64
        )
        let afterRotate = try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: rotatedBundle, passphrase: "new secret passphrase")
        XCTAssertEqual(afterRotate, created.masterKey)
    }

    func testBlindDedupAndMetadataEncryptionAndAlbumSharingX25519() throws {
        let mk = PiksCryptoEngine.randomBytes(32)
        let dedupKey = PiksCryptoEngine.deriveDedupSubkey(masterKey: mk)
        let sha = PiksCryptoEngine.sha256Hex(Data("hello piks".utf8))
        let h1 = PiksCryptoEngine.computeBlindDedupHash(dedupKey: dedupKey, plaintextSha256Hex: sha)
        let h2 = PiksCryptoEngine.computeBlindDedupHash(dedupKey: dedupKey, plaintextSha256Hex: sha)
        XCTAssertTrue(h1.hasPrefix("blind:"))
        XCTAssertEqual(h1, h2)

        let fek = PiksCryptoEngine.randomBytes(32)
        let (wrappedFek, fekIv) = try PiksCryptoEngine.wrapFileKey(masterKey: mk, fileKey: fek)
        XCTAssertEqual(try PiksCryptoEngine.unwrapFileKey(masterKey: mk, encryptedFileKeyB64: wrappedFek, fileKeyIvB64: fekIv), fek)

        let meta = EncryptedMediaMetadata(
            filename: "IMG_1234.JPG",
            mimeType: "image/jpeg",
            originalSize: 420_000,
            exif: MediaExifInfo(cameraMake: "Apple", cameraModel: "iPhone 16 Pro", latitude: 37.7749, longitude: -122.4194),
            tags: ["vacation", "beach"],
            uploadQuality: "storage_saver",
            savedBytes: 120_000
        )
        let (encMeta, metaIv) = try PiksCryptoEngine.encryptMetadata(fileKey: fek, metadata: meta)
        let decMeta = try PiksCryptoEngine.decryptMetadata(fileKey: fek, encryptedMetadataB64: encMeta, metadataIvB64: metaIv)
        XCTAssertEqual(decMeta, meta)

        // Zero-knowledge X25519 album sharing
        let recipientKp = PiksCryptoEngine.generateShareKeypair()
        let ask = PiksCryptoEngine.generateAlbumShareKey()
        let (ownerAsk, ownerIv) = try PiksCryptoEngine.wrapAlbumShareKeyForOwner(masterKey: mk, albumShareKey: ask)
        XCTAssertEqual(try PiksCryptoEngine.unwrapAlbumShareKeyForOwner(masterKey: mk, ownerWrappedAskB64: ownerAsk, ownerAskIvB64: ownerIv), ask)

        let recipWrapped = try PiksCryptoEngine.wrapAlbumShareKeyForRecipient(
            recipientPublicKeyB64: PiksCryptoEngine.toBase64(recipientKp.publicKey),
            albumShareKey: ask
        )
        let unwrappedAsk = try PiksCryptoEngine.unwrapAlbumShareKeyForRecipient(
            myPrivateKey: recipientKp.privateKey,
            myPublicKey: recipientKp.publicKey,
            wrappedAskB64: recipWrapped.wrappedAskB64,
            askIvB64: recipWrapped.askIvB64,
            ephemeralPubB64: recipWrapped.ephemeralPubB64
        )
        XCTAssertEqual(unwrappedAsk, ask)

        let (albumFek, albumFekIv) = try PiksCryptoEngine.wrapFileKeyForAlbum(albumShareKey: ask, fileKey: fek)
        let unwrappedAlbumFek = try PiksCryptoEngine.unwrapFileKeyForAlbum(
            albumShareKey: unwrappedAsk,
            wrappedFekB64: albumFek,
            fekIvB64: albumFekIv
        )
        XCTAssertEqual(unwrappedAlbumFek, fek)
    }

    func testSplitKeyDerivationAndDualUnwrapWorkAcrossV1AndLegacy() throws {
        let fastKdf = VaultKdfParams(algorithm: "argon2id", timeCost: 1, memoryKiB: 1024, parallelism: 1)
        let salt = PiksCryptoEngine.randomBytes(16)
        var derived = try PiksCryptoEngine.deriveSplitKeys(password: "single-password-123", salt: salt, params: fastKdf)
        defer { derived.wipe() }

        XCTAssertEqual(derived.authKey.count, 32)
        XCTAssertEqual(derived.vaultKek.count, 32)
        XCTAssertNotEqual(derived.authKey, derived.vaultKek)
        XCTAssertNotEqual(derived.authKey, derived.mpk)

        let created = try PiksCryptoEngine.createVaultBundleWithKek(
            vaultKek: derived.vaultKek,
            kdfSalt: salt,
            kdfParams: fastKdf
        )
        let bundle = VaultKeyBundle(
            keyVersion: 1,
            kdfParams: created.setupPayload.kdfParams,
            kdfSaltB64: created.setupPayload.kdfSaltB64,
            wrappedMasterKeyB64: created.setupPayload.wrappedMasterKeyB64,
            wrapIvB64: created.setupPayload.wrapIvB64,
            recoveryWrappedMkB64: created.setupPayload.recoveryWrappedMkB64,
            recoveryWrapIvB64: created.setupPayload.recoveryWrapIvB64,
            sharePublicKeyB64: created.setupPayload.sharePublicKeyB64,
            wrappedSharePrivateKeyB64: created.setupPayload.wrappedSharePrivateKeyB64,
            sharePrivateKeyIvB64: created.setupPayload.sharePrivateKeyIvB64
        )

        XCTAssertEqual(try PiksCryptoEngine.unwrapMasterKeyWithKek(bundle: bundle, vaultKek: derived.vaultKek), created.masterKey)
        XCTAssertEqual(try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: bundle, passphrase: "single-password-123"), created.masterKey)
        XCTAssertEqual(try PiksCryptoEngine.unwrapMasterKeyWithRecovery(bundle: bundle, recoveryKeyText: created.recoveryKeyText), created.masterKey)

        // Atomic password rotation preserves MK
        let nextSalt = PiksCryptoEngine.randomBytes(16)
        var nextDerived = try PiksCryptoEngine.deriveSplitKeys(password: "rotated-password-456", salt: nextSalt, params: fastKdf)
        defer { nextDerived.wipe() }
        let rotated = try PiksCryptoEngine.rewrapMasterKeyWithKek(
            masterKey: created.masterKey,
            vaultKek: nextDerived.vaultKek,
            kdfSalt: nextSalt,
            kdfParams: fastKdf
        )
        let rotatedBundle = VaultKeyBundle(
            keyVersion: 1,
            kdfParams: rotated.kdfParams,
            kdfSaltB64: rotated.kdfSaltB64,
            wrappedMasterKeyB64: rotated.wrappedMasterKeyB64,
            wrapIvB64: rotated.wrapIvB64
        )
        XCTAssertEqual(try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: rotatedBundle, passphrase: "rotated-password-456"), created.masterKey)

        // Legacy v0 / Option-1 raw MPK bundle still unwraps cleanly
        let legacy = try PiksCryptoEngine.createVaultBundle(passphrase: "legacy-vault-pass", kdfParams: fastKdf)
        let legacyBundle = VaultKeyBundle(
            keyVersion: 1,
            kdfParams: legacy.setupPayload.kdfParams,
            kdfSaltB64: legacy.setupPayload.kdfSaltB64,
            wrappedMasterKeyB64: legacy.setupPayload.wrappedMasterKeyB64,
            wrapIvB64: legacy.setupPayload.wrapIvB64
        )
        XCTAssertEqual(try PiksCryptoEngine.unwrapMasterKeyWithPassphrase(bundle: legacyBundle, passphrase: "legacy-vault-pass"), legacy.masterKey)
    }

    func testSearchSubkeyEncryptionAndInt8CosineSimilarity() throws {
        let mk = PiksCryptoEngine.randomBytes(32)
        let searchKey = PiksCryptoEngine.deriveSearchSubkey(masterKey: mk)
        XCTAssertEqual(searchKey.count, 32)
        XCTAssertNotEqual(searchKey, PiksCryptoEngine.deriveDedupSubkey(masterKey: mk))

        let vecA: [Float] = (0..<512).map { i in i % 2 == 0 ? 1.0 : 0.25 }
        let vecB: [Float] = (0..<512).map { i in i % 2 == 0 ? -1.0 : 0.25 }
        let qA = PiksCryptoEngine.quantizeEmbeddingToInt8(vecA)
        XCTAssertEqual(qA.count, 512)

        // Normalize vecA & vecB for query cosine test
        let normA = sqrt(vecA.reduce(0) { $0 + $1 * $1 })
        let unitA = vecA.map { $0 / normA }
        let normB = sqrt(vecB.reduce(0) { $0 + $1 * $1 })
        let unitB = vecB.map { $0 / normB }

        let simSame = PiksCryptoEngine.cosineSimilarityInt8(queryUnit: unitA, quantizedInt8: qA)
        let simDiff = PiksCryptoEngine.cosineSimilarityInt8(queryUnit: unitB, quantizedInt8: qA)
        XCTAssertGreaterThan(simSame, 0.99)
        XCTAssertLessThan(simDiff, 0.0)

        let payload = DecryptedSearchPayload(
            v: 1,
            model: "mobileclip-s0-v1",
            vecB64: PiksCryptoEngine.toBase64(qA),
            ocr: "Coffee Shop Receipt $4.50"
        )
        let (blob, iv) = try PiksCryptoEngine.encryptSearchPayload(searchKey: searchKey, payload: payload)
        let dec = try PiksCryptoEngine.decryptSearchPayload(searchKey: searchKey, encryptedBlobB64: blob, ivB64: iv)
        XCTAssertEqual(dec, payload)
    }
}

