import XCTest
@testable import LibraryServices
@testable import MCPServices

@MainActor
private final class FakeWorkspace: MCPWorkspace {
    var stored = Plan()

    func repositories() async throws -> [MCPRepository] {
        [MCPRepository(id: "git:example.com/a/b", name: "b", path: "~/b", source: "local")]
    }
    func repository(_ id: String) async throws -> MCPRepository {
        guard let found = try await repositories().first(where: { $0.id == id }) else { throw MCPToolError("No repository") }
        return found
    }
    func commits(_ id: String, branch: String?, limit: Int) async throws -> [MCPCommit] {
        [MCPCommit(hash: "abc", author: "A", date: "2026-01-01", message: "limit \(limit)")]
    }
    func unshipped(_ id: String) async throws -> [MCPUnshipped] { [] }
    func plan(_ target: MCPPlanTarget) async throws -> Plan { stored }
    func editPlan(_ target: MCPPlanTarget, _ change: @Sendable (inout Plan) throws -> Void) async throws -> Plan {
        var plan = stored
        try change(&plan)
        stored = plan
        return plan
    }
    func apps() async throws -> [MCPApp] { [] }
    func reviews(appID: String) async throws -> [MCPReview] { [] }
    func issues(_ id: String, open: Bool) async throws -> [MCPIssue] { [] }
    func issue(_ id: String, number: Int) async throws -> MCPIssue { throw MCPToolError("none") }
    func createIssue(_ id: String, title: String, body: String) async throws -> MCPIssue { throw MCPToolError("none") }
    func comment(_ id: String, number: Int, body: String) async throws {}
    func setIssue(_ id: String, number: Int, open: Bool) async throws -> MCPIssue { throw MCPToolError("none") }
}

@MainActor
final class MCPTests: XCTestCase {
    private let workspace = FakeWorkspace()

    private func endpoint(_ permissions: MCPPermissions = MCPPermissions()) -> MCPEndpoint {
        let workspace = workspace
        let handler = MCPProtocol(serverVersion: "1", instructions: "hi") { await BranchesTools.all(workspace, permissions: permissions) }
        return MCPEndpoint(port: 5000, token: "secret", handler: handler)
    }

    private func request(_ body: String, method: String = "POST", path: String = "/mcp", headers: [String: String] = [:]) -> HTTPRequest {
        let standard = ["host": "127.0.0.1:5000", "authorization": "Bearer secret"]
        return HTTPRequest(method: method, path: path, headers: standard.merging(headers) { $1 }, body: Data(body.utf8))
    }

    private func json(_ response: HTTPResponse) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: response.body)
    }

    private func call(_ tool: String, _ arguments: String = "{}", permissions: MCPPermissions = MCPPermissions()) async throws -> JSONValue {
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#
        return try json(await endpoint(permissions).respond(to: request(body)))
    }

    private func toolNames(_ permissions: MCPPermissions) async throws -> [String] {
        let response = await endpoint(permissions).respond(to: request(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        guard case let .array(tools) = try json(response)["result"]?["tools"] else { return [] }
        return tools.compactMap { $0["name"]?.stringValue }
    }

    func testOnlyTheUsersOwnClientGetsIn() async {
        let ping = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        func status(_ headers: [String: String], method: String = "POST", path: String = "/mcp") async -> Int {
            await endpoint().respond(to: request(ping, method: method, path: path, headers: headers)).status
        }
        let ok = await status([:])
        let noToken = await status(["authorization": ""])
        let wrongToken = await status(["authorization": "Bearer secreT"])
        let reboundHost = await status(["host": "evil.example:5000"])
        let webPage = await status(["origin": "https://evil.example"])
        let get = await status([:], method: "GET")
        let elsewhere = await status([:], path: "/other")
        XCTAssertEqual([ok, noToken, wrongToken, reboundHost, webPage, get, elsewhere], [200, 401, 401, 403, 403, 405, 404])
    }

    func testOlderClientsStartWithInitialize() async throws {
        let response = await endpoint().respond(to: request(#"{"jsonrpc":"2.0","id":"x","method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
        let result = try json(response)["result"]
        XCTAssertEqual(result?["protocolVersion"]?.stringValue, "2025-06-18")
        XCTAssertNil(result?["resultType"])
        let notification = await endpoint().respond(to: request(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertEqual(notification.status, 202)
        XCTAssertTrue(notification.body.isEmpty)
    }

    func testStatelessClientsAreChecked() async throws {
        let body = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#
        let headers = ["mcp-protocol-version": "2026-07-28", "mcp-method": "tools/list"]
        let good = await endpoint().respond(to: request(body, headers: headers))
        let result = try json(good)["result"]
        XCTAssertEqual(result?["resultType"]?.stringValue, "complete")
        XCTAssertEqual(result?["cacheScope"]?.stringValue, "private")

        let mismatch = await endpoint().respond(to: request(body, headers: ["mcp-protocol-version": "2026-07-28"]))
        XCTAssertEqual(mismatch.status, 400)
        XCTAssertEqual(try json(mismatch)["error"]?["code"]?.intValue, -32020)

        let future = await endpoint().respond(to: request(body.replacingOccurrences(of: "2026-07-28", with: "2099-01-01"), headers: headers))
        XCTAssertEqual(try json(future)["error"]?["code"]?.intValue, -32022)
    }

    func testChangingToolsNeedPermission() async throws {
        let reading = try await toolNames(MCPPermissions())
        XCTAssertTrue(reading.contains("list_repositories"))
        XCTAssertFalse(reading.contains("add_task"))
        XCTAssertFalse(reading.contains("create_issue"))

        let plans = try await toolNames(MCPPermissions(editsPlans: true))
        XCTAssertTrue(plans.contains("add_task"))
        XCTAssertFalse(plans.contains("create_issue"))

        let refused = try await call("add_task", #"{"repository":"git:example.com/a/b","title":"x"}"#)
        XCTAssertEqual(refused["error"]?["code"]?.intValue, -32602)
        XCTAssertTrue(workspace.stored.isEmpty)
    }

    func testEditingAPlan() async throws {
        let allowed = MCPPermissions(editsPlans: true)
        _ = try await call("add_task", #"{"repository":"r","title":" Ship it "}"#, permissions: allowed)
        let id = try XCTUnwrap(workspace.stored.tasks.first?.id.uuidString)
        XCTAssertEqual(workspace.stored.tasks.first?.title, "Ship it")
        _ = try await call("update_task", #"{"repository":"r","task":"\#(id)","done":true}"#, permissions: allowed)
        XCTAssertEqual(workspace.stored.openCount, 0)
        _ = try await call("append_to_notes", #"{"repository":"r","text":"one"}"#, permissions: allowed)
        _ = try await call("append_to_notes", #"{"repository":"r","text":"two"}"#, permissions: allowed)
        XCTAssertEqual(workspace.stored.notes, "one\n\ntwo")
        _ = try await call("remove_task", #"{"repository":"r","task":"\#(id)"}"#, permissions: allowed)
        XCTAssertTrue(workspace.stored.tasks.isEmpty)

        let both = try await call("add_task", #"{"repository":"r","app":"1","title":"x"}"#, permissions: allowed)
        XCTAssertEqual(both["result"]?["isError"]?.boolValue, true)
    }

    func testResultsAndArguments() async throws {
        let commits = try await call("list_commits", #"{"repository":"r","limit":5000}"#)
        XCTAssertEqual(commits["result"]?["isError"]?.boolValue, false)
        guard case let .array(list) = commits["result"]?["structuredContent"]?["commits"] else { return XCTFail() }
        XCTAssertEqual(list.first?["message"]?.stringValue, "limit 200")
        let missing = try await call("get_repository")
        XCTAssertEqual(missing["result"]?["isError"]?.boolValue, true)
    }

    func testReadingRequests() {
        let request = "POST /mcp HTTP/1.1\r\nHost: localhost:5000\r\nContent-Length: 2\r\n\r\n{}"
        XCTAssertEqual(HTTPRequest.parse(Data(request.dropLast().utf8)), .incomplete)
        guard case let .complete(parsed) = HTTPRequest.parse(Data(request.utf8)) else { return XCTFail() }
        XCTAssertEqual(parsed.body, Data("{}".utf8))
        XCTAssertEqual(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)), .invalid)
    }
}
