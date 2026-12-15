import Foundation

nonisolated public struct MCPTool: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue
    public let isReadOnly: Bool
    public let isDestructive: Bool
    public let run: @Sendable ([String: JSONValue]) async throws -> JSONValue

    public init(name: String, description: String, inputSchema: JSONValue, isReadOnly: Bool = true, isDestructive: Bool = false,
                run: @escaping @Sendable ([String: JSONValue]) async throws -> JSONValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.isReadOnly = isReadOnly
        self.isDestructive = isDestructive
        self.run = run
    }

    var listing: JSONValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": .object(["readOnlyHint": .bool(isReadOnly), "destructiveHint": .bool(isDestructive)])
        ])
    }
}

/// The tools-only part of the Model Context Protocol over HTTP. Answers the stateless
/// revision (2026-07-28) and, for older clients, the ones that start with `initialize`.
nonisolated public struct MCPProtocol: Sendable {
    public static let modernVersion = "2026-07-28"
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]

    let serverVersion: String
    let instructions: String
    /// Asked for on every request, so a changed permission applies at once.
    let tools: @Sendable () async -> [MCPTool]

    public init(serverVersion: String, instructions: String, tools: @escaping @Sendable () async -> [MCPTool]) {
        self.serverVersion = serverVersion
        self.instructions = instructions
        self.tools = tools
    }

    private struct Failure: Error {
        var status = 200
        let code: Int
        let message: String
        var data: JSONValue?
    }

    private var serverInfo: JSONValue {
        .object(["name": .string("branches"), "title": .string("Branches"), "version": .string(serverVersion)])
    }

    /// Takes one POSTed message; headers are keyed in lower case.
    public func respond(to body: Data, headers: [String: String]) async -> HTTPResponse {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: body) else {
            return Self.error(Failure(status: 400, code: -32700, message: "Parse error"), id: .null)
        }
        guard case let .object(fields) = message else {
            return Self.error(Failure(status: 400, code: -32600, message: "Send one JSON-RPC message per request"), id: .null)
        }
        // Notifications and responses need no answer.
        guard let id = fields["id"], let method = fields["method"]?.stringValue else { return HTTPResponse(status: 202) }

        let params = fields["params"] ?? .object([:])
        let metaVersion = params["_meta"]?["io.modelcontextprotocol/protocolVersion"]?.stringValue
        let isModern = metaVersion != nil || headers["mcp-protocol-version"] == Self.modernVersion
        do {
            if isModern {
                try validate(method: method, params: params, metaVersion: metaVersion, headers: headers)
            } else if let version = headers["mcp-protocol-version"], !Self.legacyVersions.contains(version) {
                throw Failure(status: 400, code: -32600, message: "Unsupported protocol version \(version)")
            }
            var result = try await result(method: method, params: params, isModern: isModern)
            if isModern { result["resultType"] = .string("complete") }
            return HTTPResponse(json: .object(["jsonrpc": .string("2.0"), "id": id, "result": .object(result)]))
        } catch let failure as Failure {
            return Self.error(failure, id: id)
        } catch {
            return Self.error(Failure(code: -32603, message: error.localizedDescription), id: id)
        }
    }

    private func validate(method: String, params: JSONValue, metaVersion: String?, headers: [String: String]) throws {
        guard let metaVersion, params["_meta"]?["io.modelcontextprotocol/clientCapabilities"] != nil else {
            throw Failure(status: 400, code: -32602, message: "Missing protocol version or client capabilities in _meta")
        }
        guard metaVersion == Self.modernVersion else {
            throw Failure(status: 400, code: -32022, message: "Unsupported protocol version", data: .object([
                "supported": .array(([Self.modernVersion] + Self.legacyVersions).map(JSONValue.string)),
                "requested": .string(metaVersion)
            ]))
        }
        let mismatch = Failure(status: 400, code: -32020, message: "Header does not match the request body")
        guard headers["mcp-protocol-version"] == metaVersion, headers["mcp-method"] == method else { throw mismatch }
        if method == "tools/call" {
            guard Self.decodedHeader(headers["mcp-name"]) == params["name"]?.stringValue else { throw mismatch }
        }
    }

    private static func decodedHeader(_ value: String?) -> String? {
        guard let value, value.hasPrefix("=?base64?"), value.hasSuffix("?=") else { return value }
        return Data(base64Encoded: String(value.dropFirst(9).dropLast(2))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func result(method: String, params: JSONValue, isModern: Bool) async throws -> [String: JSONValue] {
        // Every list depends on this user's permissions, so nothing may cache it for others.
        let caching: [String: JSONValue] = isModern ? ["ttlMs": .int(0), "cacheScope": .string("private")] : [:]
        let capabilities: JSONValue = .object(["tools": .object([:])])

        switch method {
        case "initialize" where !isModern:
            let requested = params["protocolVersion"]?.stringValue ?? ""
            return [
                "protocolVersion": .string(Self.legacyVersions.contains(requested) ? requested : Self.legacyVersions[0]),
                "capabilities": capabilities,
                "serverInfo": serverInfo,
                "instructions": .string(instructions)
            ]
        case "ping" where !isModern:
            return [:]
        case "server/discover" where isModern:
            return caching.merging([
                "supportedVersions": .array([.string(Self.modernVersion)]),
                "capabilities": capabilities,
                "instructions": .string(instructions),
                "_meta": .object(["io.modelcontextprotocol/serverInfo": serverInfo])
            ]) { _, new in new }
        case "tools/list":
            return caching.merging(["tools": .array(await tools().map(\.listing))]) { _, new in new }
        case "tools/call":
            let name = params["name"]?.stringValue ?? ""
            guard let tool = await tools().first(where: { $0.name == name }) else {
                throw Failure(code: -32602, message: "Unknown tool: \(name)")
            }
            var arguments: [String: JSONValue] = [:]
            if case let .object(values) = params["arguments"] { arguments = values }
            do {
                let value = try await tool.run(arguments)
                return [
                    "content": .array([.object(["type": .string("text"), "text": .string(String(decoding: value.data, as: UTF8.self))])]),
                    "structuredContent": value,
                    "isError": .bool(false)
                ]
            } catch {
                return [
                    "content": .array([.object(["type": .string("text"), "text": .string(error.localizedDescription)])]),
                    "isError": .bool(true)
                ]
            }
        default:
            throw Failure(status: isModern ? 404 : 200, code: -32601, message: "Method not found: \(method)")
        }
    }

    private static func error(_ failure: Failure, id: JSONValue) -> HTTPResponse {
        var error: [String: JSONValue] = ["code": .int(failure.code), "message": .string(failure.message)]
        if let data = failure.data { error["data"] = data }
        return HTTPResponse(status: failure.status, json: .object(["jsonrpc": .string("2.0"), "id": id, "error": .object(error)]))
    }
}
