import Foundation
import CryptoKit
import Security
import argon2

public enum PiksCryptoError: Error, LocalizedError {
    case randomGenerationFailed
    case argon2Failed(Int32)
    case invalidBase64
    case invalidCiphertextLength
    case incorrectPassphrase
    case recoveryKeyNotConfigured
    case invalidRecoveryKey(String)
    case encryptedSizeMismatch(expected: Int64, actual: Int)
    case unexpectedEOF(expected: Int, actual: Int)
    case invalidPublicKeyLength

    public var errorDescription: String? {
        switch self {
        case .randomGenerationFailed: return "Failed to generate cryptographically secure random bytes"
        case .argon2Failed(let code): return "Argon2id KDF failed with error code \(code)"
        case .invalidBase64: return "Invalid base64 input"
        case .invalidCiphertextLength: return "Ciphertext shorter than authentication tag"
        case .incorrectPassphrase: return "Incorrect encryption passphrase"
        case .recoveryKeyNotConfigured: return "Recovery key is not configured for this vault"
        case .invalidRecoveryKey(let msg): return msg
        case .encryptedSizeMismatch(let exp, let act): return "Encrypted size mismatch: expected \(exp) bytes, got \(act)"
        case .unexpectedEOF(let exp, let act): return "Unexpected EOF in PIKS1 stream (expected \(exp), got \(act))"
        case .invalidPublicKeyLength: return "Invalid X25519 public key length"
        }
    }
}

/// Cryptographic primitives matching Piks Web and Android 1:1.
public enum PiksCryptoEngine {
    public static let defaultKdfParams = VaultKdfParams(
        algorithm: "argon2id",
        timeCost: 3,
        memoryKiB: 32768,
        parallelism: 1
    )

    private static let base32Alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    private static let base32Lookup: [Character: Int] = {
        var map: [Character: Int] = [:]
        for (i, ch) in base32Alphabet.enumerated() {
            map[ch] = i
        }
        return map
    }()

    // MARK: - Random & Encoding

    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in 0..<count {
                bytes[i] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return Data(bytes)
    }

    public static func toBase64(_ data: Data) -> String {
        data.base64EncodedString()
    }

    public static func fromBase64(_ b64: String) throws -> Data {
        guard let data = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw PiksCryptoError.invalidBase64
        }
        return data
    }

    public static func toBase64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func fromBase64Url(_ b64u: String) throws -> Data {
        var s = b64u.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 {
            s.append(String(repeating: "=", count: 4 - rem))
        }
        guard let data = Data(base64Encoded: s) else {
            throw PiksCryptoError.invalidBase64
        }
        return data
    }

    public static func bytesToHex(_ data: Data) -> String {
        let hexChars = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for b in data {
            out.append(hexChars[Int(b >> 4)])
            out.append(hexChars[Int(b & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: - SHA-256

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return bytesToHex(Data(digest))
    }

    public static func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return bytesToHex(Data(hasher.finalize()))
    }

    // MARK: - AES-256-GCM (ciphertext || 16-byte tag)

    public static func aesGcmEncrypt(
        keyBytes: Data,
        nonce: Data,
        plaintext: Data,
        aad: Data? = nil
    ) throws -> Data {
        let key = SymmetricKey(data: keyBytes)
        let gcmNonce = try AES.GCM.Nonce(data: nonce)
        let sealed: AES.GCM.SealedBox
        if let aad {
            sealed = try AES.GCM.seal(plaintext, using: key, nonce: gcmNonce, authenticating: aad)
        } else {
            sealed = try AES.GCM.seal(plaintext, using: key, nonce: gcmNonce)
        }
        var out = Data(capacity: sealed.ciphertext.count + sealed.tag.count)
        out.append(sealed.ciphertext)
        out.append(sealed.tag)
        return out
    }

    public static func aesGcmDecrypt(
        keyBytes: Data,
        nonce: Data,
        ciphertextAndTag: Data,
        aad: Data? = nil
    ) throws -> Data {
        guard ciphertextAndTag.count >= Piks1Format.authTagSize else {
            throw PiksCryptoError.invalidCiphertextLength
        }
        let key = SymmetricKey(data: keyBytes)
        return try aesGcmDecrypt(key: key, nonce: nonce, ciphertextAndTag: ciphertextAndTag, aad: aad)
    }

    public static func aesGcmDecrypt(
        key: SymmetricKey,
        nonce: Data,
        ciphertextAndTag: Data,
        aad: Data? = nil
    ) throws -> Data {
        guard ciphertextAndTag.count >= Piks1Format.authTagSize else {
            throw PiksCryptoError.invalidCiphertextLength
        }
        let gcmNonce = try AES.GCM.Nonce(data: nonce)
        let splitIdx = ciphertextAndTag.endIndex - Piks1Format.authTagSize
        let ct = ciphertextAndTag[ciphertextAndTag.startIndex..<splitIdx]
        let tag = ciphertextAndTag[splitIdx..<ciphertextAndTag.endIndex]
        let box = try AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: ct, tag: tag)
        if let aad {
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } else {
            return try AES.GCM.open(box, using: key)
        }
    }

    // MARK: - Argon2id KDF & HKDF-SHA256

    public static func deriveKekFromPassphrase(
        _ passphrase: String,
        salt: Data,
        params: VaultKdfParams = defaultKdfParams
    ) throws -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        let pwdBytes = Array(passphrase.utf8)
        let saltBytes = Array(salt)
        let rc = pwdBytes.withUnsafeBufferPointer { pwdPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                argon2id_hash_raw(
                    UInt32(params.timeCost),
                    UInt32(params.memoryKiB),
                    UInt32(params.parallelism),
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
            throw PiksCryptoError.argon2Failed(rc)
        }
        return Data(out)
    }

    private static func hmacSha256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
    }

    private static func hkdfSha256(ikm: Data, salt: Data, info: Data) -> Data {
        let prk = hmacSha256(key: salt, message: ikm)
        var t1Input = Data(capacity: info.count + 1)
        t1Input.append(info)
        t1Input.append(0x01)
        return hmacSha256(key: prk, message: t1Input)
    }

    /// RFC 5869 HKDF-SHA256 with 32-byte zero salt and info "piks-dedup-v1".
    public static func deriveDedupSubkey(masterKey: Data) -> Data {
        let zeroSalt = Data(repeating: 0, count: 32)
        return hkdfSha256(ikm: masterKey, salt: zeroSalt, info: Data("piks-dedup-v1".utf8))
    }

    /// RFC 5869 HKDF-SHA256 with 32-byte zero salt and info "piks-search-index-v1"
    /// for zero-knowledge cross-device encrypted Smart Search embeddings + OCR.
    public static func deriveSearchSubkey(masterKey: Data) -> Data {
        let zeroSalt = Data(repeating: 0, count: 32)
        return hkdfSha256(ikm: masterKey, salt: zeroSalt, info: Data("piks-search-index-v1".utf8))
    }

    public static func encryptSearchPayload(
        searchKey: Data,
        payload: DecryptedSearchPayload
    ) throws -> (encryptedBlobB64: String, ivB64: String) {
        let iv = randomBytes(12)
        let encoded = try JSONEncoder().encode(payload)
        let cipher = try aesGcmEncrypt(
            keyBytes: searchKey,
            nonce: iv,
            plaintext: encoded,
            aad: Data("piks-search-v1".utf8)
        )
        return (toBase64(cipher), toBase64(iv))
    }

    public static func decryptSearchPayload(
        searchKey: Data,
        encryptedBlobB64: String,
        ivB64: String
    ) throws -> DecryptedSearchPayload {
        let plain = try aesGcmDecrypt(
            keyBytes: searchKey,
            nonce: try fromBase64(ivB64),
            ciphertextAndTag: try fromBase64(encryptedBlobB64),
            aad: Data("piks-search-v1".utf8)
        )
        return try JSONDecoder().decode(DecryptedSearchPayload.self, from: plain)
    }

    /// L2-normalizes a float embedding vector to unit norm and quantizes each dim to signed int8 [-127, 127].
    public static func quantizeEmbeddingToInt8(_ floats: [Float]) -> Data {
        guard !floats.isEmpty else { return Data() }
        var sumSq: Float = 0
        for v in floats { sumSq += v * v }
        let norm = max(sqrt(sumSq), 1e-8)
        var bytes = [UInt8](repeating: 0, count: floats.count)
        for i in 0..<floats.count {
            let scaled = (floats[i] / norm) * 127.0
            let clamped = max(-127.0, min(127.0, scaled.rounded()))
            bytes[i] = UInt8(bitPattern: Int8(clamped))
        }
        return Data(bytes)
    }

    /// Fast cosine similarity between a L2-normalized float query vector and a quantized int8 embedding.
    public static func cosineSimilarityInt8(queryUnit: [Float], quantizedInt8: Data) -> Float {
        let n = queryUnit.count
        guard n > 0, quantizedInt8.count == n else { return -1 }
        var dot: Float = 0
        quantizedInt8.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int8.self)
            for i in 0..<n {
                dot += queryUnit[i] * Float(ptr[i])
            }
        }
        return dot / 127.0
    }

    public struct SplitKeyDerivation: Sendable {
        public var mpk: Data
        public var authKey: Data
        public let authKeyB64: String
        public var vaultKek: Data

        public mutating func wipe() {
            mpk.zeroOut()
            authKey.zeroOut()
            vaultKek.zeroOut()
        }
    }

    public static func deriveVaultKekFromMpk(_ mpk: Data) -> Data {
        let zeroSalt = Data(repeating: 0, count: 32)
        return hkdfSha256(ikm: mpk, salt: zeroSalt, info: Data("piks-vault-kek-v1".utf8))
    }

    public static func deriveSplitKeys(
        password: String,
        salt: Data,
        params: VaultKdfParams = defaultKdfParams
    ) throws -> SplitKeyDerivation {
        let mpk = try deriveKekFromPassphrase(password, salt: salt, params: params)
        let zeroSalt = Data(repeating: 0, count: 32)
        let authKey = hkdfSha256(ikm: mpk, salt: zeroSalt, info: Data("piks-auth-login-v1".utf8))
        let vaultKek = deriveVaultKekFromMpk(mpk)
        return SplitKeyDerivation(
            mpk: mpk,
            authKey: authKey,
            authKeyB64: toBase64(authKey),
            vaultKek: vaultKek
        )
    }

    public static func computeBlindDedupHash(dedupKey: Data, plaintextSha256Hex: String) -> String {
        let mac = hmacSha256(key: dedupKey, message: Data(plaintextSha256Hex.utf8))
        return "blind:\(bytesToHex(mac))"
    }

    // MARK: - Recovery Key Base32

    public static func encodeRecoveryKey(_ rawKey: Data) -> String {
        var bits = 0
        var value = 0
        var chars = [Character]()
        for byte in rawKey {
            value = (value << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                chars.append(base32Alphabet[(value >> bits) & 0x1F])
            }
        }
        if bits > 0 {
            chars.append(base32Alphabet[(value << (5 - bits)) & 0x1F])
        }
        var grouped = ""
        for (i, ch) in chars.enumerated() {
            if i > 0 && i % 4 == 0 { grouped.append("-") }
            grouped.append(ch)
        }
        return grouped
    }

    public static func decodeRecoveryKey(_ formatted: String) throws -> Data {
        let cleaned = formatted.uppercased().filter { $0.isLetter || $0.isNumber }
        var bits = 0
        var value = 0
        var bytes = [UInt8]()
        bytes.reserveCapacity(33)
        for ch in cleaned {
            guard let idx = base32Lookup[ch] else {
                throw PiksCryptoError.invalidRecoveryKey("Invalid character in recovery key: \(ch)")
            }
            value = (value << 5) | idx
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((value >> bits) & 0xFF))
            }
        }
        guard bytes.count >= 32 else {
            throw PiksCryptoError.invalidRecoveryKey("Recovery key is incomplete")
        }
        return Data(bytes.prefix(32))
    }

    // MARK: - Vault Setup / Unlock / Rotate

    public struct CreatedVault: Sendable {
        public let masterKey: Data
        public let recoveryKeyText: String
        public let setupPayload: VaultSetupPayload
    }

    public static func createVaultBundleWithKek(
        vaultKek: Data,
        kdfSalt: Data,
        kdfParams: VaultKdfParams = defaultKdfParams
    ) throws -> CreatedVault {
        let masterKey = randomBytes(32)
        let wrapIv = randomBytes(12)
        let wrappedMk = try aesGcmEncrypt(
            keyBytes: vaultKek,
            nonce: wrapIv,
            plaintext: masterKey,
            aad: Data("piks-mk-wrap-v1".utf8)
        )

        var recoveryRaw = randomBytes(32)
        defer { recoveryRaw.zeroOut() }
        let recoveryWrapIv = randomBytes(12)
        let recoveryWrappedMk = try aesGcmEncrypt(
            keyBytes: recoveryRaw,
            nonce: recoveryWrapIv,
            plaintext: masterKey,
            aad: Data("piks-mk-recovery-v1".utf8)
        )
        let recoveryKeyText = encodeRecoveryKey(recoveryRaw)

        var shareKp = generateShareKeypair()
        defer { shareKp.privateKey.zeroOut() }
        let (wrappedSharePriv, sharePrivIv) = try wrapSharePrivateKey(
            masterKey: masterKey,
            privateKey: shareKp.privateKey
        )

        return CreatedVault(
            masterKey: masterKey,
            recoveryKeyText: recoveryKeyText,
            setupPayload: VaultSetupPayload(
                kdfParams: kdfParams,
                kdfSaltB64: toBase64(kdfSalt),
                wrappedMasterKeyB64: toBase64(wrappedMk),
                wrapIvB64: toBase64(wrapIv),
                recoveryWrappedMkB64: toBase64(recoveryWrappedMk),
                recoveryWrapIvB64: toBase64(recoveryWrapIv),
                sharePublicKeyB64: toBase64(shareKp.publicKey),
                wrappedSharePrivateKeyB64: wrappedSharePriv,
                sharePrivateKeyIvB64: sharePrivIv
            )
        )
    }

    public static func createVaultBundle(
        passphrase: String,
        kdfParams: VaultKdfParams = defaultKdfParams
    ) throws -> CreatedVault {
        let kdfSalt = randomBytes(16)
        var kek = try deriveKekFromPassphrase(passphrase, salt: kdfSalt, params: kdfParams)
        defer { kek.zeroOut() }
        return try createVaultBundleWithKek(vaultKek: kek, kdfSalt: kdfSalt, kdfParams: kdfParams)
    }

    public static func unwrapMasterKeyWithKek(
        bundle: VaultKeyBundle,
        vaultKek: Data
    ) throws -> Data {
        do {
            return try aesGcmDecrypt(
                keyBytes: vaultKek,
                nonce: try fromBase64(bundle.wrapIvB64),
                ciphertextAndTag: try fromBase64(bundle.wrappedMasterKeyB64),
                aad: Data("piks-mk-wrap-v1".utf8)
            )
        } catch {
            throw PiksCryptoError.incorrectPassphrase
        }
    }

    public static func unwrapMasterKeyWithPassphrase(
        bundle: VaultKeyBundle,
        passphrase: String
    ) throws -> Data {
        let salt = try fromBase64(bundle.kdfSaltB64)
        var mpk = try deriveKekFromPassphrase(passphrase, salt: salt, params: bundle.kdfParams)
        defer { mpk.zeroOut() }
        var splitKek = deriveVaultKekFromMpk(mpk)
        defer { splitKek.zeroOut() }

        let nonce = try fromBase64(bundle.wrapIvB64)
        let ct = try fromBase64(bundle.wrappedMasterKeyB64)
        let aad = Data("piks-mk-wrap-v1".utf8)
        // Dual-unwrap: try v1 Split-Key HKDF KEK first, then fall back to legacy/Option-1 raw MPK
        if let mk = try? aesGcmDecrypt(keyBytes: splitKek, nonce: nonce, ciphertextAndTag: ct, aad: aad) {
            return mk
        }
        do {
            return try aesGcmDecrypt(keyBytes: mpk, nonce: nonce, ciphertextAndTag: ct, aad: aad)
        } catch {
            throw PiksCryptoError.incorrectPassphrase
        }
    }

    public static func rewrapMasterKeyWithKek(
        masterKey: Data,
        vaultKek: Data,
        kdfSalt: Data,
        kdfParams: VaultKdfParams = defaultKdfParams
    ) throws -> VaultRotatePassphrasePayload {
        let wrapIv = randomBytes(12)
        let wrappedMk = try aesGcmEncrypt(
            keyBytes: vaultKek,
            nonce: wrapIv,
            plaintext: masterKey,
            aad: Data("piks-mk-wrap-v1".utf8)
        )
        return VaultRotatePassphrasePayload(
            kdfParams: kdfParams,
            kdfSaltB64: toBase64(kdfSalt),
            wrappedMasterKeyB64: toBase64(wrappedMk),
            wrapIvB64: toBase64(wrapIv)
        )
    }

    public static func unwrapMasterKeyWithRecovery(
        bundle: VaultKeyBundle,
        recoveryKeyText: String
    ) throws -> Data {
        guard let wrappedB64 = bundle.recoveryWrappedMkB64,
              let ivB64 = bundle.recoveryWrapIvB64 else {
            throw PiksCryptoError.recoveryKeyNotConfigured
        }
        var recoveryRaw = try decodeRecoveryKey(recoveryKeyText)
        defer { recoveryRaw.zeroOut() }
        do {
            return try aesGcmDecrypt(
                keyBytes: recoveryRaw,
                nonce: try fromBase64(ivB64),
                ciphertextAndTag: try fromBase64(wrappedB64),
                aad: Data("piks-mk-recovery-v1".utf8)
            )
        } catch {
            throw PiksCryptoError.invalidRecoveryKey("Invalid recovery key")
        }
    }

    public static func rewrapMasterKeyForNewPassphrase(
        masterKey: Data,
        newPassphrase: String,
        kdfParams: VaultKdfParams = defaultKdfParams
    ) throws -> VaultRotatePassphrasePayload {
        let kdfSalt = randomBytes(16)
        var kek = try deriveKekFromPassphrase(newPassphrase, salt: kdfSalt, params: kdfParams)
        defer { kek.zeroOut() }
        let wrapIv = randomBytes(12)
        let wrappedMk = try aesGcmEncrypt(
            keyBytes: kek,
            nonce: wrapIv,
            plaintext: masterKey,
            aad: Data("piks-mk-wrap-v1".utf8)
        )
        return VaultRotatePassphrasePayload(
            kdfParams: kdfParams,
            kdfSaltB64: toBase64(kdfSalt),
            wrappedMasterKeyB64: toBase64(wrappedMk),
            wrapIvB64: toBase64(wrapIv)
        )
    }

    // MARK: - File Keys & Encrypted Metadata

    public static func wrapFileKey(masterKey: Data, fileKey: Data) throws -> (String, String) {
        let iv = randomBytes(12)
        let wrapped = try aesGcmEncrypt(
            keyBytes: masterKey,
            nonce: iv,
            plaintext: fileKey,
            aad: Data("piks-fek-wrap-v1".utf8)
        )
        return (toBase64(wrapped), toBase64(iv))
    }

    public static func unwrapFileKey(
        masterKey: Data,
        encryptedFileKeyB64: String,
        fileKeyIvB64: String
    ) throws -> Data {
        try aesGcmDecrypt(
            keyBytes: masterKey,
            nonce: try fromBase64(fileKeyIvB64),
            ciphertextAndTag: try fromBase64(encryptedFileKeyB64),
            aad: Data("piks-fek-wrap-v1".utf8)
        )
    }

    public static func encryptMetadata(
        fileKey: Data,
        metadata: EncryptedMediaMetadata
    ) throws -> (String, String) {
        let iv = randomBytes(12)
        let encoded = try JSONEncoder().encode(metadata)
        let encrypted = try aesGcmEncrypt(
            keyBytes: fileKey,
            nonce: iv,
            plaintext: encoded,
            aad: Data("piks-meta-v1".utf8)
        )
        return (toBase64(encrypted), toBase64(iv))
    }

    public static func decryptMetadata(
        fileKey: Data,
        encryptedMetadataB64: String,
        metadataIvB64: String
    ) throws -> EncryptedMediaMetadata {
        let decrypted = try aesGcmDecrypt(
            keyBytes: fileKey,
            nonce: try fromBase64(metadataIvB64),
            ciphertextAndTag: try fromBase64(encryptedMetadataB64),
            aad: Data("piks-meta-v1".utf8)
        )
        return try JSONDecoder().decode(EncryptedMediaMetadata.self, from: decrypted)
    }

    // MARK: - PIKS1 Buffer, Stream & Range Encryption / Decryption

    public static func encryptBufferPiks1(
        plaintext: Data,
        fileKey: Data,
        chunkSize: Int = Piks1Format.defaultChunkSize,
        noncePrefix: Data? = nil
    ) throws -> Data {
        let np = noncePrefix ?? randomBytes(Piks1Format.noncePrefixSize)
        let header = Piks1Format.Header(
            cipherId: Piks1Format.cipherAes256Gcm,
            chunkSize: chunkSize,
            noncePrefix: np,
            plaintextSize: Int64(plaintext.count)
        )
        let headerBytes = try Piks1Format.encodeHeader(header)
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: Int64(plaintext.count), chunkSize: chunkSize)
        let totalEncSize = Int(Piks1Format.getEncryptedTotalSize(plaintextSize: Int64(plaintext.count), chunkSize: chunkSize))

        var output = Data(capacity: totalEncSize)
        output.append(headerBytes)

        for i in 0..<totalChunks {
            let start = plaintext.startIndex + i * chunkSize
            let end = min(start + chunkSize, plaintext.endIndex)
            let slice = plaintext.isEmpty ? Data() : Data(plaintext[start..<end])
            let isFinal = (i == totalChunks - 1)
            let nonce = try Piks1Format.buildChunkNonce(noncePrefix: np, chunkIndex: i)
            let aad = Piks1Format.buildChunkAad(cipherId: Piks1Format.cipherAes256Gcm, chunkIndex: i, isFinal: isFinal)
            let encChunk = try aesGcmEncrypt(keyBytes: fileKey, nonce: nonce, plaintext: slice, aad: aad)
            output.append(encChunk)
        }
        return output
    }

    public static func encryptStreamPiks1(
        fileURL: URL,
        plaintextSize: Int64,
        fileKey: Data,
        chunkSize: Int = Piks1Format.defaultChunkSize,
        noncePrefix: Data? = nil,
        onSegment: (Data) async throws -> Void
    ) async throws {
        let np = noncePrefix ?? randomBytes(Piks1Format.noncePrefixSize)
        let header = Piks1Format.Header(
            cipherId: Piks1Format.cipherAes256Gcm,
            chunkSize: chunkSize,
            noncePrefix: np,
            plaintextSize: plaintextSize
        )
        try await onSegment(try Piks1Format.encodeHeader(header))

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: plaintextSize, chunkSize: chunkSize)
        for i in 0..<totalChunks {
            let expectedLen = try Piks1Format.getChunkPlaintextLength(
                plaintextSize: plaintextSize,
                chunkSize: chunkSize,
                chunkIndex: i
            )
            var plain = Data()
            plain.reserveCapacity(expectedLen)
            while plain.count < expectedLen {
                let piece = try handle.read(upToCount: expectedLen - plain.count) ?? Data()
                if piece.isEmpty {
                    throw PiksCryptoError.unexpectedEOF(expected: expectedLen, actual: plain.count)
                }
                plain.append(piece)
            }
            let isFinal = (i == totalChunks - 1)
            let nonce = try Piks1Format.buildChunkNonce(noncePrefix: np, chunkIndex: i)
            let aad = Piks1Format.buildChunkAad(cipherId: Piks1Format.cipherAes256Gcm, chunkIndex: i, isFinal: isFinal)
            let encChunk = try aesGcmEncrypt(keyBytes: fileKey, nonce: nonce, plaintext: plain, aad: aad)
            try await onSegment(encChunk)
        }
    }

    public static func decryptBufferPiks1(ciphertext: Data, fileKey: Data) throws -> Data {
        let header = try Piks1Format.decodeHeader(ciphertext)
        let expectedTotal = Piks1Format.getEncryptedTotalSize(
            plaintextSize: header.plaintextSize,
            chunkSize: header.chunkSize
        )
        guard Int64(ciphertext.count) == expectedTotal else {
            throw PiksCryptoError.encryptedSizeMismatch(expected: expectedTotal, actual: ciphertext.count)
        }
        let totalChunks = Piks1Format.getTotalChunks(
            plaintextSize: header.plaintextSize,
            chunkSize: header.chunkSize
        )
        let key = SymmetricKey(data: fileKey)

        if totalChunks == 1 {
            let plainLen = try Piks1Format.getChunkPlaintextLength(
                plaintextSize: header.plaintextSize,
                chunkSize: header.chunkSize,
                chunkIndex: 0
            )
            let encLen = plainLen + Piks1Format.authTagSize
            let start = ciphertext.startIndex + Piks1Format.headerSize
            let slice = ciphertext[start..<(start + encLen)]
            let nonce = try Piks1Format.buildChunkNonce(noncePrefix: header.noncePrefix, chunkIndex: 0)
            let aad = Piks1Format.buildChunkAad(cipherId: header.cipherId, chunkIndex: 0, isFinal: true)
            return try aesGcmDecrypt(key: key, nonce: nonce, ciphertextAndTag: Data(slice), aad: aad)
        }

        // Parallel chunk decryption across CPU cores
        let encStride = header.chunkSize + Piks1Format.authTagSize
        var chunks = Array<Data?>(repeating: nil, count: totalChunks)
        var firstError: Error?
        let lock = NSLock()

        DispatchQueue.concurrentPerform(iterations: totalChunks) { i in
            do {
                let plainLen = try Piks1Format.getChunkPlaintextLength(
                    plaintextSize: header.plaintextSize,
                    chunkSize: header.chunkSize,
                    chunkIndex: i
                )
                let encLen = plainLen + Piks1Format.authTagSize
                let start = ciphertext.startIndex + Piks1Format.headerSize + i * encStride
                let slice = Data(ciphertext[start..<(start + encLen)])
                let isFinal = (i == totalChunks - 1)
                let nonce = try Piks1Format.buildChunkNonce(noncePrefix: header.noncePrefix, chunkIndex: i)
                let aad = Piks1Format.buildChunkAad(cipherId: header.cipherId, chunkIndex: i, isFinal: isFinal)
                let decrypted = try aesGcmDecrypt(key: key, nonce: nonce, ciphertextAndTag: slice, aad: aad)
                lock.lock()
                chunks[i] = decrypted
                lock.unlock()
            } catch {
                lock.lock()
                if firstError == nil { firstError = error }
                lock.unlock()
            }
        }

        if let firstError { throw firstError }
        var output = Data(capacity: Int(header.plaintextSize))
        for chunk in chunks {
            if let chunk { output.append(chunk) }
        }
        return output
    }

    public static func decryptStreamPiks1(
        inputURL: URL,
        outputURL: URL,
        fileKey: Data,
        onProgress: ((Int64, Int64) -> Void)? = nil
    ) throws -> Piks1Format.Header {
        let inHandle = try FileHandle(forReadingFrom: inputURL)
        defer { try? inHandle.close() }
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: outputURL)
        defer { try? outHandle.close() }

        let headerBytes = try readExactly(from: inHandle, count: Piks1Format.headerSize)
        let header = try Piks1Format.decodeHeader(headerBytes)
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        let key = SymmetricKey(data: fileKey)

        var totalWritten: Int64 = 0
        for i in 0..<totalChunks {
            let plainLen = try Piks1Format.getChunkPlaintextLength(
                plaintextSize: header.plaintextSize,
                chunkSize: header.chunkSize,
                chunkIndex: i
            )
            let encLen = plainLen + Piks1Format.authTagSize
            let encChunk = try readExactly(from: inHandle, count: encLen)
            let isFinal = (i == totalChunks - 1)
            let nonce = try Piks1Format.buildChunkNonce(noncePrefix: header.noncePrefix, chunkIndex: i)
            let aad = Piks1Format.buildChunkAad(cipherId: header.cipherId, chunkIndex: i, isFinal: isFinal)
            let plain = try aesGcmDecrypt(key: key, nonce: nonce, ciphertextAndTag: encChunk, aad: aad)
            if !plain.isEmpty {
                try outHandle.write(contentsOf: plain)
                totalWritten += Int64(plain.count)
            }
            onProgress?(totalWritten, header.plaintextSize)
        }
        try outHandle.synchronize()
        return header
    }

    private static func readExactly(from handle: FileHandle, count: Int) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let chunk = try handle.read(upToCount: count - result.count) ?? Data()
            if chunk.isEmpty {
                throw PiksCryptoError.unexpectedEOF(expected: count, actual: result.count)
            }
            result.append(chunk)
        }
        return result
    }

    /// Random-access plaintext byte range decryption [start, end] (inclusive).
    public static func decryptRangePiks1(
        header: Piks1Format.Header,
        fileKey: Data,
        start: Int64,
        end: Int64,
        fetchEncryptedRange: (_ encStart: Int64, _ encEnd: Int64) throws -> Data
    ) throws -> Data {
        let rangeInfo = try Piks1Format.computeEncryptedRangeForPlaintextRange(
            header: header,
            start: start,
            end: end
        )
        let encBytes = try fetchEncryptedRange(rangeInfo.encStart, rangeInfo.encEnd)
        let totalChunks = Piks1Format.getTotalChunks(plaintextSize: header.plaintextSize, chunkSize: header.chunkSize)
        let key = SymmetricKey(data: fileKey)

        var out = Data(capacity: Int(rangeInfo.totalPlaintextLength))
        var readOffset = encBytes.startIndex

        for c in rangeInfo.firstChunk...rangeInfo.lastChunk {
            let plainLen = try Piks1Format.getChunkPlaintextLength(
                plaintextSize: header.plaintextSize,
                chunkSize: header.chunkSize,
                chunkIndex: c
            )
            let encLen = plainLen + Piks1Format.authTagSize
            let encChunk = Data(encBytes[readOffset..<(readOffset + encLen)])
            readOffset += encLen

            let isFinal = (c == totalChunks - 1)
            let nonce = try Piks1Format.buildChunkNonce(noncePrefix: header.noncePrefix, chunkIndex: c)
            let aad = Piks1Format.buildChunkAad(cipherId: header.cipherId, chunkIndex: c, isFinal: isFinal)
            let plainChunk = try aesGcmDecrypt(key: key, nonce: nonce, ciphertextAndTag: encChunk, aad: aad)

            let localStart = (c == rangeInfo.firstChunk) ? rangeInfo.sliceStart : 0
            let remaining = Int(rangeInfo.totalPlaintextLength) - out.count
            let take = min(plainChunk.count - localStart, remaining)
            if take > 0 {
                let sIdx = plainChunk.startIndex + localStart
                out.append(plainChunk[sIdx..<(sIdx + take)])
            }
        }
        return out
    }

    // MARK: - Album Sharing Zero-Knowledge Crypto (X25519 + ASK)

    public struct ShareKeypair: Sendable {
        public let publicKey: Data
        public var privateKey: Data

        public init(publicKey: Data, privateKey: Data) {
            self.publicKey = publicKey
            self.privateKey = privateKey
        }
    }

    public struct RecipientWrappedAsk: Equatable, Sendable {
        public let wrappedAskB64: String
        public let askIvB64: String
        public let ephemeralPubB64: String

        public init(wrappedAskB64: String, askIvB64: String, ephemeralPubB64: String) {
            self.wrappedAskB64 = wrappedAskB64
            self.askIvB64 = askIvB64
            self.ephemeralPubB64 = ephemeralPubB64
        }
    }

    public static func generateShareKeypair() -> ShareKeypair {
        let priv = Curve25519.KeyAgreement.PrivateKey()
        return ShareKeypair(
            publicKey: priv.publicKey.rawRepresentation,
            privateKey: priv.rawRepresentation
        )
    }

    public static func wrapSharePrivateKey(masterKey: Data, privateKey: Data) throws -> (String, String) {
        let iv = randomBytes(12)
        let wrapped = try aesGcmEncrypt(
            keyBytes: masterKey,
            nonce: iv,
            plaintext: privateKey,
            aad: Data("piks-share-priv-v1".utf8)
        )
        return (toBase64(wrapped), toBase64(iv))
    }

    public static func unwrapSharePrivateKey(
        masterKey: Data,
        wrappedSharePrivateKeyB64: String,
        sharePrivateKeyIvB64: String
    ) throws -> Data {
        try aesGcmDecrypt(
            keyBytes: masterKey,
            nonce: try fromBase64(sharePrivateKeyIvB64),
            ciphertextAndTag: try fromBase64(wrappedSharePrivateKeyB64),
            aad: Data("piks-share-priv-v1".utf8)
        )
    }

    public static func generateAlbumShareKey() -> Data {
        randomBytes(32)
    }

    public static func wrapAlbumShareKeyForOwner(
        masterKey: Data,
        albumShareKey: Data
    ) throws -> (String, String) {
        let iv = randomBytes(12)
        let wrapped = try aesGcmEncrypt(
            keyBytes: masterKey,
            nonce: iv,
            plaintext: albumShareKey,
            aad: Data("piks-owner-ask-v1".utf8)
        )
        return (toBase64(wrapped), toBase64(iv))
    }

    public static func unwrapAlbumShareKeyForOwner(
        masterKey: Data,
        ownerWrappedAskB64: String,
        ownerAskIvB64: String
    ) throws -> Data {
        try aesGcmDecrypt(
            keyBytes: masterKey,
            nonce: try fromBase64(ownerAskIvB64),
            ciphertextAndTag: try fromBase64(ownerWrappedAskB64),
            aad: Data("piks-owner-ask-v1".utf8)
        )
    }

    public static func wrapAlbumShareKeyForRecipient(
        recipientPublicKeyB64: String,
        albumShareKey: Data
    ) throws -> RecipientWrappedAsk {
        let recipientPubBytes = try fromBase64(recipientPublicKeyB64)
        guard recipientPubBytes.count == 32 else {
            throw PiksCryptoError.invalidPublicKeyLength
        }
        let recipientPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipientPubBytes)
        let eph = Curve25519.KeyAgreement.PrivateKey()
        let ephPubBytes = eph.publicKey.rawRepresentation

        let shared = try eph.sharedSecretFromKeyAgreement(with: recipientPub)
        var sharedBytes = shared.withUnsafeBytes { Data($0) }
        defer { sharedBytes.zeroOut() }

        var salt = Data(capacity: ephPubBytes.count + recipientPubBytes.count)
        salt.append(ephPubBytes)
        salt.append(recipientPubBytes)

        let aad = Data("piks-ask-recipient-v1".utf8)
        var wrapKey = hkdfSha256(ikm: sharedBytes, salt: salt, info: aad)
        defer { wrapKey.zeroOut() }

        let iv = randomBytes(12)
        let wrapped = try aesGcmEncrypt(
            keyBytes: wrapKey,
            nonce: iv,
            plaintext: albumShareKey,
            aad: aad
        )
        return RecipientWrappedAsk(
            wrappedAskB64: toBase64(wrapped),
            askIvB64: toBase64(iv),
            ephemeralPubB64: toBase64(ephPubBytes)
        )
    }

    public static func unwrapAlbumShareKeyForRecipient(
        myPrivateKey: Data,
        myPublicKey: Data,
        wrappedAskB64: String,
        askIvB64: String,
        ephemeralPubB64: String
    ) throws -> Data {
        let ephPubBytes = try fromBase64(ephemeralPubB64)
        guard ephPubBytes.count == 32 else {
            throw PiksCryptoError.invalidPublicKeyLength
        }
        let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: myPrivateKey)
        let ephPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephPubBytes)

        let shared = try priv.sharedSecretFromKeyAgreement(with: ephPub)
        var sharedBytes = shared.withUnsafeBytes { Data($0) }
        defer { sharedBytes.zeroOut() }

        var salt = Data(capacity: ephPubBytes.count + myPublicKey.count)
        salt.append(ephPubBytes)
        salt.append(myPublicKey)

        let aad = Data("piks-ask-recipient-v1".utf8)
        var wrapKey = hkdfSha256(ikm: sharedBytes, salt: salt, info: aad)
        defer { wrapKey.zeroOut() }

        return try aesGcmDecrypt(
            keyBytes: wrapKey,
            nonce: try fromBase64(askIvB64),
            ciphertextAndTag: try fromBase64(wrappedAskB64),
            aad: aad
        )
    }

    public static func wrapFileKeyForAlbum(
        albumShareKey: Data,
        fileKey: Data
    ) throws -> (String, String) {
        let iv = randomBytes(12)
        let wrapped = try aesGcmEncrypt(
            keyBytes: albumShareKey,
            nonce: iv,
            plaintext: fileKey,
            aad: Data("piks-album-fek-v1".utf8)
        )
        return (toBase64(wrapped), toBase64(iv))
    }

    public static func unwrapFileKeyForAlbum(
        albumShareKey: Data,
        wrappedFekB64: String,
        fekIvB64: String
    ) throws -> Data {
        try aesGcmDecrypt(
            keyBytes: albumShareKey,
            nonce: try fromBase64(fekIvB64),
            ciphertextAndTag: try fromBase64(wrappedFekB64),
            aad: Data("piks-album-fek-v1".utf8)
        )
    }
}

public extension Data {
    mutating func zeroOut() {
        withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress {
                memset(base, 0, ptr.count)
            }
        }
    }
}
