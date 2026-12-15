import Foundation
import XCTest
@testable import ReleaseServices

private final class Server: HTTPTransport, @unchecked Sendable {
    var replies: [HTTPReply] = []
    var requests: [URLRequest] = []

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let reply = try await reply(request)
        return (reply.data, reply.status)
    }

    func reply(_ request: URLRequest) async throws -> HTTPReply {
        requests.append(request)
        return replies.removeFirst()
    }
}

private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_000_000)
}

final class CachingTransportTests: XCTestCase {
    private let server = Server()
    private let clock = Clock()
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func transport() -> CachingTransport {
        let clock = clock
        return CachingTransport(base: server, directory: directory, now: { clock.now })
    }

    private func request(_ path: String = "/repos/a/b/issues", token: String = "one", method: String = "GET") -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com" + path)!)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    private func reply(_ body: String, _ status: Int = 200, _ headers: [String: String] = [:]) -> HTTPReply {
        HTTPReply(data: Data(body.utf8), status: status, headers: headers)
    }

    private func body(_ cache: CachingTransport, _ request: URLRequest) async throws -> String {
        String(decoding: try await cache.send(request).0, as: UTF8.self)
    }

    func testRecentAnswerIsReusedAlsoAfterARestart() async throws {
        server.replies = [reply("a")]
        let first = try await body(transport(), request())
        let second = try await body(transport(), request())
        XCTAssertEqual([first, second], ["a", "a"])
        XCTAssertEqual(server.requests.count, 1)
    }

    func testOlderAnswerIsOnlyConfirmed() async throws {
        server.replies = [reply("a", 200, ["etag": "\"1\""]), reply("", 304)]
        let cache = transport()
        _ = try await cache.send(request())
        clock.now += CachingTransport.freshness + 1
        let second = try await body(cache, request())
        XCTAssertEqual(second, "a")
        XCTAssertEqual(server.requests[1].value(forHTTPHeaderField: "If-None-Match"), "\"1\"")
    }

    func testRefreshAndChangesAskTheServer() async throws {
        server.replies = [reply("a"), reply("b"), reply("", 201), reply("c")]
        let cache = transport()
        _ = try await cache.send(request())
        let refreshed = try await CachingTransport.$asksServer.withValue(true) { try await body(cache, request()) }
        XCTAssertEqual(refreshed, "b")
        clock.now += 1
        _ = try await cache.send(request(method: "POST"))
        let afterChange = try await body(cache, request())
        XCTAssertEqual(afterChange, "c")
    }

    func testEachTokenHasItsOwnAnswers() async throws {
        server.replies = [reply("mine"), reply("theirs")]
        let cache = transport()
        _ = try await cache.send(request())
        let other = try await body(cache, request(token: "two"))
        XCTAssertEqual(other, "theirs")
    }

    func testForgetRemovesTheHost() async throws {
        server.replies = [reply("a"), reply("b")]
        let cache = transport()
        _ = try await cache.send(request())
        await cache.forget(host: "api.github.com")
        let again = try await body(transport(), request())
        XCTAssertEqual(again, "b")
    }

    func testRateLimitStopsRequestsAndServesOlderData() async throws {
        let reset = clock.now.timeIntervalSince1970 + 3600
        server.replies = [
            reply("a"),
            reply("{}", 403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": String(Int(reset))])
        ]
        let cache = transport()
        _ = try await cache.send(request())
        clock.now += CachingTransport.freshness + 1
        let stale = try await body(cache, request())
        XCTAssertEqual(stale, "a")
        do {
            _ = try await cache.send(request("/repos/a/c/issues"))
            XCTFail("Expected the limit")
        } catch let error as GitProviderError {
            XCTAssertEqual(error, .rateLimited(host: "api.github.com", until: Date(timeIntervalSince1970: reset)))
        }
        XCTAssertEqual(server.requests.count, 2)
    }

    func testMissingPermissionIsNotARateLimit() async throws {
        server.replies = [
            reply(#"{"message":"Resource not accessible by personal access token"}"#, 403, ["x-ratelimit-remaining": "4000"]),
            reply("b")
        ]
        let cache = transport()
        let status = try await cache.send(request()).1
        XCTAssertEqual(status, 403)
        let next = try await body(cache, request("/repos/a/c/issues"))
        XCTAssertEqual(next, "b")
    }
}
