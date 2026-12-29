import Foundation

/// Pure-Swift OpenAI CLIP Byte-Level BPE tokenizer compatible with HuggingFace `tokenizer.json`
/// (49,408 vocab, context length 77, BOS = 49406, EOS = 49407, PAD = 0).
public final class ClipBpeTokenizer: @unchecked Sendable {
    public static let contextLength = 77
    public static let bosTokenId: Int32 = 49406
    public static let eosTokenId: Int32 = 49407
    public static let padTokenId: Int32 = 0

    private let encoder: [String: Int32]
    private let bpeRanks: [String: Int]
    private let byteEncoder: [UInt8: Character]
    private let tokenRegex: NSRegularExpression
    private let cacheLock = NSLock()
    private var bpeCache: [String: [String]] = [:]

    public init(tokenizerJsonURL: URL) throws {
        let data = try Data(contentsOf: tokenizerJsonURL)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = root["model"] as? [String: Any],
              let rawVocab = model["vocab"] as? [String: Any],
              let rawMerges = model["merges"] as? [Any] else {
            throw NSError(domain: "ClipBpeTokenizer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid tokenizer.json format"])
        }

        var enc: [String: Int32] = [:]
        enc.reserveCapacity(rawVocab.count)
        for (k, v) in rawVocab {
            if let num = v as? NSNumber {
                enc[k] = num.int32Value
            }
        }
        self.encoder = enc

        var ranks: [String: Int] = [:]
        ranks.reserveCapacity(rawMerges.count)
        for (idx, item) in rawMerges.enumerated() {
            if let s = item as? String {
                ranks[s] = idx
            } else if let pair = item as? [String], pair.count == 2 {
                ranks["\(pair[0]) \(pair[1])"] = idx
            }
        }
        self.bpeRanks = ranks
        self.byteEncoder = Self.buildByteEncoder()
        self.tokenRegex = try NSRegularExpression(
            pattern: #"'s|'t|'re|'ve|'m|'ll|'d|[\p{L}]+|[\p{N}]|[^\s\p{L}\p{N}]+"#,
            options: [.caseInsensitive]
        )
    }

    /// Tokenizes a free-form query string into a fixed `[Int32]` of length 77 for MobileCLIP-S0.
    public func tokenize(_ text: String) -> [Int32] {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        var tokens: [Int32] = [Self.bosTokenId]
        let nsStr = normalized as NSString
        let matches = tokenRegex.matches(in: normalized, range: NSRange(location: 0, length: nsStr.length))

        for m in matches {
            let rawWord = nsStr.substring(with: m.range)
            var encodedWord = ""
            for byte in rawWord.utf8 {
                if let ch = byteEncoder[byte] {
                    encodedWord.append(ch)
                }
            }
            for piece in bpe(encodedWord) {
                if let id = encoder[piece] {
                    tokens.append(id)
                }
                if tokens.count >= Self.contextLength - 1 { break }
            }
            if tokens.count >= Self.contextLength - 1 { break }
        }

        tokens.append(Self.eosTokenId)
        if tokens.count < Self.contextLength {
            tokens.append(contentsOf: repeatElement(Self.padTokenId, count: Self.contextLength - tokens.count))
        } else if tokens.count > Self.contextLength {
            tokens = Array(tokens.prefix(Self.contextLength))
            tokens[Self.contextLength - 1] = Self.eosTokenId
        }
        return tokens
    }

    private func bpe(_ token: String) -> [String] {
        if let cached = cacheLock.withLock({ bpeCache[token] }) {
            return cached
        }
        guard !token.isEmpty else { return [] }
        let chars = Array(token).map(String.init)
        var word: [String]
        if chars.count == 1 {
            word = [chars[0] + "</w>"]
        } else {
            word = Array(chars.dropLast()) + [chars.last! + "</w>"]
        }

        while word.count > 1 {
            var bestPairIdx = -1
            var bestRank = Int.max
            for i in 0..<(word.count - 1) {
                let key = "\(word[i]) \(word[i + 1])"
                if let r = bpeRanks[key], r < bestRank {
                    bestRank = r
                    bestPairIdx = i
                }
            }
            if bestPairIdx == -1 { break }

            let first = word[bestPairIdx]
            let second = word[bestPairIdx + 1]
            let merged = first + second
            var nextWord: [String] = []
            nextWord.reserveCapacity(word.count)
            var i = 0
            while i < word.count {
                if i < word.count - 1 && word[i] == first && word[i + 1] == second {
                    nextWord.append(merged)
                    i += 2
                } else {
                    nextWord.append(word[i])
                    i += 1
                }
            }
            word = nextWord
        }

        cacheLock.withLock {
            if bpeCache.count > 4096 { bpeCache.removeAll() }
            bpeCache[token] = word
        }
        return word
    }

    private static func buildByteEncoder() -> [UInt8: Character] {
        var bs: [Int] = []
        bs.append(contentsOf: 33...126)   // '!'...'~'
        bs.append(contentsOf: 161...172)  // '¡'...'¬'
        bs.append(contentsOf: 174...255)  // '®'...'ÿ'
        var cs = bs
        var n = 0
        for b in 0..<256 {
            if !bs.contains(b) {
                bs.append(b)
                cs.append(256 + n)
                n += 1
            }
        }
        var map: [UInt8: Character] = [:]
        for (b, c) in zip(bs, cs) {
            if let scalar = UnicodeScalar(c) {
                map[UInt8(b)] = Character(scalar)
            }
        }
        return map
    }
}
