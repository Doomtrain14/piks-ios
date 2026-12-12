import XCTest
@testable import PiksCore

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class PiksApiClientTests: XCTestCase {
    private func makeClient() -> (PiksApiClient, SessionCookieStore) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        let directSession = URLSession(configuration: cfg)
        let kc = KeychainHelper(service: "com.piks.tests.\(UUID().uuidString)", allowMemoryFallback: true)
        let jar = SessionCookieStore(keychain: kc)
        let client = PiksApiClient(
            cookieStore: jar,
            session: session,
            directSession: directSession,
            baseUrlProvider: { "https://piks.example.test" }
        )
        return (client, jar)
    }

    func testLoginPersistsSessionCookieAndAttachesToMe() async throws {
        let (client, jar) = makeClient()
        var capturedMeCookie: String?

        MockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/auth/login" {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": "application/json",
                        "Set-Cookie": "piks_session=abc123; Path=/; HttpOnly; Max-Age=3600",
                    ]
                )!
                let body = #"{"user":{"id":"u1","username":"alice","displayName":"Alice","role":"admin"}}"#
                return (resp, Data(body.utf8))
            }
            if url.path == "/api/auth/me" {
                capturedMeCookie = req.value(forHTTPHeaderField: "Cookie")
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let body = #"{"user":{"id":"u1","username":"alice","displayName":"Alice","role":"admin"}}"#
                return (resp, Data(body.utf8))
            }
            XCTFail("Unexpected path: \(url.path)")
            throw URLError(.unsupportedURL)
        }

        let loggedIn = try await client.login(username: "alice", password: "pw")
        XCTAssertEqual(loggedIn.username, "alice")
        XCTAssertTrue(jar.hasSessionCookie())

        let me = try await client.me()
        XCTAssertEqual(me.id, "u1")
        XCTAssertTrue(capturedMeCookie?.contains("piks_session=abc123") == true)
    }

    func testDirectMediaUrlDoesNotLeakSessionCookies() async throws {
        let (client, _) = makeClient()
        var directRequestCookie: String?

        MockURLProtocol.handler = { req in
            let url = req.url!
            if url.path == "/api/auth/login" {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Set-Cookie": "piks_session=secret; Path=/; HttpOnly"]
                )!
                return (resp, Data(#"{"user":{"id":"u1","username":"a","displayName":"A","role":"user"}}"#.utf8))
            }
            if url.path == "/api/media/m1/direct-url" {
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"url":"https://r2.example.test/obj/m1?sig=1","sizeBytes":100}"#.utf8))
            }
            if url.host == "r2.example.test" {
                directRequestCookie = req.value(forHTTPHeaderField: "Cookie")
                let resp = HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: nil)!
                return (resp, Data([1, 2, 3, 4]))
            }
            throw URLError(.badURL)
        }

        _ = try await client.login(username: "a", password: "pw")
        let bytes = try await client.fetchByteRangeWithDirectFallback(
            mediaId: "m1",
            fallbackUrl: client.mediaBlobUrl(mediaId: "m1"),
            start: 0,
            end: 3
        )
        XCTAssertEqual(bytes, Data([1, 2, 3, 4]))
        XCTAssertNil(directRequestCookie)
    }

    func testApiErrorParsesMessageCodeAndExpectedOffset() async {
        let (client, _) = makeClient()
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!
            let body = #"{"error":"Chunk offset mismatch","code":"OFFSET_MISMATCH","expectedOffset":1048576}"#
            return (resp, Data(body.utf8))
        }
        do {
            _ = try await client.uploadChunk(uploadId: "up1", offset: 0, data: Data([1, 2]))
            XCTFail("Expected ApiException")
        } catch let err as ApiException {
            XCTAssertEqual(err.status, 409)
            XCTAssertEqual(err.code, "OFFSET_MISMATCH")
            XCTAssertEqual(err.expectedOffset, 1_048_576)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
