import Foundation

public enum Piks1Error: Error, LocalizedError, Equatable {
    case invalidNoncePrefixLength(Int)
    case invalidChunkSize(Int)
    case invalidPlaintextSize(Int64)
    case truncatedHeader(Int)
    case invalidMagic
    case unsupportedCipher(UInt8)
    case chunkIndexOutOfBounds(Int, total: Int)
    case emptyFileRangeRequest
    case invalidPlaintextRange(start: Int64, end: Int64, size: Int64)

    public var errorDescription: String? {
        switch self {
        case .invalidNoncePrefixLength(let n): return "Invalid nonce prefix length: \(n)"
        case .invalidChunkSize(let s): return "Invalid chunk size: \(s)"
        case .invalidPlaintextSize(let s): return "Invalid plaintext size: \(s)"
        case .truncatedHeader(let n): return "Truncated PIKS header: got \(n) bytes"
        case .invalidMagic: return "Invalid PIKS1 magic bytes"
        case .unsupportedCipher(let c): return "Unsupported PIKS cipher ID: \(c)"
        case .chunkIndexOutOfBounds(let idx, let total): return "Chunk index \(idx) out of bounds (total \(total))"
        case .emptyFileRangeRequest: return "Cannot request byte range on empty file"
        case .invalidPlaintextRange(let s, let e, let sz): return "Invalid plaintext range [\(s), \(e)] for size \(sz)"
        }
    }
}

/// PIKS1 chunked AES-256-GCM binary container specification.
/// Byte-for-byte compatible with @piks/shared/src/cryptoFormat.ts and Piks Android.
public enum Piks1Format {
    public static let magic: [UInt8] = [0x50, 0x49, 0x4B, 0x53, 0x01] // "PIKS\x01"
    public static let cryptoVersion: Int = 1
    public static let cipherAes256Gcm: UInt8 = 0x01
    public static let headerSize: Int = 32
    public static let authTagSize: Int = 16
    public static let noncePrefixSize: Int = 8
    public static let nonceSize: Int = 12
    public static let defaultChunkSize: Int = 1024 * 1024 // 1 MiB
    public static let minChunkSize: Int = 4 * 1024 // 4 KiB
    public static let maxChunkSize: Int = 16 * 1024 * 1024 // 16 MiB

    public struct Header: Equatable, Sendable {
        public let cipherId: UInt8
        public let chunkSize: Int
        public let noncePrefix: Data
        public let plaintextSize: Int64

        public init(cipherId: UInt8, chunkSize: Int, noncePrefix: Data, plaintextSize: Int64) {
            self.cipherId = cipherId
            self.chunkSize = chunkSize
            self.noncePrefix = noncePrefix
            self.plaintextSize = plaintextSize
        }
    }

    public struct EncryptedChunkRange: Equatable, Sendable {
        public let firstChunk: Int
        public let lastChunk: Int
        public let encStart: Int64
        public let encEnd: Int64 // inclusive
        public let sliceStart: Int
        public let totalPlaintextLength: Int64
    }

    public static func encodeHeader(_ header: Header) throws -> Data {
        guard header.noncePrefix.count == noncePrefixSize else {
            throw Piks1Error.invalidNoncePrefixLength(header.noncePrefix.count)
        }
        guard header.chunkSize >= minChunkSize && header.chunkSize <= maxChunkSize else {
            throw Piks1Error.invalidChunkSize(header.chunkSize)
        }
        guard header.plaintextSize >= 0 else {
            throw Piks1Error.invalidPlaintextSize(header.plaintextSize)
        }

        var out = Data(count: headerSize)
        out.withUnsafeMutableBytes { raw in
            let ptr = raw.bindMemory(to: UInt8.self)
            for i in 0..<magic.count {
                ptr[i] = magic[i]
            }
            ptr[5] = header.cipherId
            let csBE = UInt32(header.chunkSize).bigEndian
            withUnsafeBytes(of: csBE) { src in
                for i in 0..<4 { ptr[6 + i] = src[i] }
            }
            header.noncePrefix.withUnsafeBytes { np in
                for i in 0..<noncePrefixSize { ptr[10 + i] = np[i] }
            }
            let szBE = UInt64(header.plaintextSize).bigEndian
            withUnsafeBytes(of: szBE) { src in
                for i in 0..<8 { ptr[18 + i] = src[i] }
            }
            // Remaining 6 bytes stay 0
        }
        return out
    }

    public static func decodeHeader(_ bytes: Data) throws -> Header {
        guard bytes.count >= headerSize else {
            throw Piks1Error.truncatedHeader(bytes.count)
        }
        let arr = Array(bytes.prefix(headerSize))
        for i in 0..<magic.count {
            guard arr[i] == magic[i] else { throw Piks1Error.invalidMagic }
        }
        let cipherId = arr[5]
        guard cipherId == cipherAes256Gcm else {
            throw Piks1Error.unsupportedCipher(cipherId)
        }
        let chunkSizeU32 = (UInt32(arr[6]) << 24)
            | (UInt32(arr[7]) << 16)
            | (UInt32(arr[8]) << 8)
            | UInt32(arr[9])
        let chunkSize = Int(chunkSizeU32)
        guard chunkSize >= minChunkSize && chunkSize <= maxChunkSize else {
            throw Piks1Error.invalidChunkSize(chunkSize)
        }
        let noncePrefix = Data(arr[10..<18])
        var sizeU64: UInt64 = 0
        for i in 0..<8 {
            sizeU64 = (sizeU64 << 8) | UInt64(arr[18 + i])
        }
        guard sizeU64 <= UInt64(Int64.max) else {
            throw Piks1Error.invalidPlaintextSize(-1)
        }
        return Header(
            cipherId: cipherId,
            chunkSize: chunkSize,
            noncePrefix: noncePrefix,
            plaintextSize: Int64(sizeU64)
        )
    }

    public static func getTotalChunks(plaintextSize: Int64, chunkSize: Int = defaultChunkSize) -> Int {
        if plaintextSize == 0 { return 1 }
        return Int((plaintextSize + Int64(chunkSize) - 1) / Int64(chunkSize))
    }

    public static func getEncryptedTotalSize(plaintextSize: Int64, chunkSize: Int = defaultChunkSize) -> Int64 {
        let totalChunks = Int64(getTotalChunks(plaintextSize: plaintextSize, chunkSize: chunkSize))
        return Int64(headerSize) + plaintextSize + totalChunks * Int64(authTagSize)
    }

    public static func getChunkPlaintextLength(
        plaintextSize: Int64,
        chunkSize: Int,
        chunkIndex: Int
    ) throws -> Int {
        let totalChunks = getTotalChunks(plaintextSize: plaintextSize, chunkSize: chunkSize)
        guard chunkIndex >= 0 && chunkIndex < totalChunks else {
            throw Piks1Error.chunkIndexOutOfBounds(chunkIndex, total: totalChunks)
        }
        if plaintextSize == 0 { return 0 }
        if chunkIndex < totalChunks - 1 { return chunkSize }
        let rem = Int(plaintextSize % Int64(chunkSize))
        return rem == 0 ? chunkSize : rem
    }

    public static func getChunkEncryptedOffset(chunkIndex: Int, chunkSize: Int) -> Int64 {
        Int64(headerSize) + Int64(chunkIndex) * Int64(chunkSize + authTagSize)
    }

    public static func buildChunkNonce(noncePrefix: Data, chunkIndex: Int) throws -> Data {
        guard noncePrefix.count == noncePrefixSize else {
            throw Piks1Error.invalidNoncePrefixLength(noncePrefix.count)
        }
        var nonce = Data(capacity: nonceSize)
        nonce.append(noncePrefix)
        var idxBE = UInt32(chunkIndex).bigEndian
        withUnsafeBytes(of: &idxBE) { nonce.append(contentsOf: $0) }
        return nonce
    }

    public static func buildChunkAad(cipherId: UInt8, chunkIndex: Int, isFinal: Bool) -> Data {
        var aad = Data(capacity: 11)
        aad.append(contentsOf: magic)
        aad.append(cipherId)
        var idxBE = UInt32(chunkIndex).bigEndian
        withUnsafeBytes(of: &idxBE) { aad.append(contentsOf: $0) }
        aad.append(isFinal ? 0x01 : 0x00)
        return aad
    }

    public static func computeEncryptedRangeForPlaintextRange(
        header: Header,
        start: Int64,
        end: Int64
    ) throws -> EncryptedChunkRange {
        guard header.plaintextSize > 0 else {
            throw Piks1Error.emptyFileRangeRequest
        }
        guard start >= 0 && end >= start && end < header.plaintextSize else {
            throw Piks1Error.invalidPlaintextRange(start: start, end: end, size: header.plaintextSize)
        }
        let cs = Int64(header.chunkSize)
        let firstChunk = Int(start / cs)
        let lastChunk = Int(end / cs)
        let encStart = getChunkEncryptedOffset(chunkIndex: firstChunk, chunkSize: header.chunkSize)
        let lastPlainLen = try getChunkPlaintextLength(
            plaintextSize: header.plaintextSize,
            chunkSize: header.chunkSize,
            chunkIndex: lastChunk
        )
        let lastEncStart = getChunkEncryptedOffset(chunkIndex: lastChunk, chunkSize: header.chunkSize)
        let encEnd = lastEncStart + Int64(lastPlainLen) + Int64(authTagSize) - 1
        let sliceStart = Int(start - Int64(firstChunk) * cs)
        return EncryptedChunkRange(
            firstChunk: firstChunk,
            lastChunk: lastChunk,
            encStart: encStart,
            encEnd: encEnd,
            sliceStart: sliceStart,
            totalPlaintextLength: end - start + 1
        )
    }
}
