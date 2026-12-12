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
}
