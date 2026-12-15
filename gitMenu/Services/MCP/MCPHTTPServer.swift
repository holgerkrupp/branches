import Foundation
import Network

nonisolated public struct HTTPRequest: Sendable, Equatable {
    public static let maximumSize = 1_000_000

    public let method: String
    public let path: String
    /// Names in lower case.
    public let headers: [String: String]
    public let body: Data

    public init(method: String, path: String, headers: [String: String], body: Data = Data()) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    public enum ParseResult: Equatable {
        case incomplete
        case invalid
        case complete(HTTPRequest)
    }

    public static func parse(_ data: Data) -> ParseResult {
        guard data.count <= maximumSize else { return .invalid }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 16_384 ? .invalid : .incomplete }
        var lines = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].lowercased()
            // Two different values for one of these would be ambiguous.
            guard headers[name] == nil || !["content-length", "host", "authorization", "origin"].contains(name) else { return .invalid }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return .invalid }

        var length = 0
        if let value = headers["content-length"] {
            guard let number = Int(value), number >= 0, number <= maximumSize else { return .invalid }
            length = number
        }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        return .complete(HTTPRequest(method: String(start[0]), path: String(start[1]), headers: headers, body: Data(body.prefix(length))))
    }
}

nonisolated public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public init(status: Int = 200, json: JSONValue) {
        self.init(status: status, headers: ["Content-Type": "application/json"], body: json.data)
    }

    var serialized: Data {
        let reasons = [200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed"]
        var head = "HTTP/1.1 \(status) \(reasons[status] ?? "Error")\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}

/// Decides who may talk to the server before any message is read.
nonisolated public struct MCPEndpoint: Sendable {
    public static let path = "/mcp"

    let port: UInt16
    let token: String
    let handler: MCPProtocol

    public init(port: UInt16, token: String, handler: MCPProtocol) {
        self.port = port
        self.token = token
        self.handler = handler
    }

    public func respond(to request: HTTPRequest) async -> HTTPResponse {
        // A web page must not reach the server, not even through a rebound host name.
        let hosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = request.headers["host"], hosts.contains(host.lowercased()) else { return HTTPResponse(status: 403) }
        if let origin = request.headers["origin"], !hosts.contains(where: { origin.lowercased() == "http://" + $0 }) {
            return HTTPResponse(status: 403)
        }
        guard !token.isEmpty, Self.matches(request.headers["authorization"] ?? "", "Bearer " + token) else {
            return HTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer"])
        }
        guard request.path == Self.path else { return HTTPResponse(status: 404) }
        guard request.method == "POST" else { return HTTPResponse(status: 405, headers: ["Allow": "POST"]) }
        return await handler.respond(to: request.body, headers: request.headers)
    }

    /// Takes the same time wherever the first difference is.
    private static func matches(_ first: String, _ second: String) -> Bool {
        let a = Array(first.utf8), b = Array(second.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Listens on this computer's loopback address only.
nonisolated public final class MCPHTTPServer: @unchecked Sendable {
    private static let maximumConnections = 32

    private let endpoint: MCPEndpoint
    private let queue = DispatchQueue(label: "de.holgerkrupp.gitMenu.mcp")
    private var listener: NWListener?
    private var openConnections = 0

    public init(endpoint: MCPEndpoint) {
        self.endpoint = endpoint
    }

    /// `onState` receives `nil` once listening, or why it cannot.
    public func start(onState: @escaping @Sendable (Error?) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: endpoint.port)!)
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: onState(nil)
            case let .failed(error), let .waiting(error): onState(error)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        guard openConnections < Self.maximumConnections else { return connection.cancel() }
        openConnections += 1
        // A client that never finishes its request is dropped.
        let deadline = Task {
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { connection.cancel() }
        }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed: connection?.cancel()
            case .cancelled:
                self?.openConnections -= 1
                connection?.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        receive(connection, Data(), deadline)
    }

    private func receive(_ connection: NWConnection, _ buffer: Data, _ deadline: Task<Void, Never>) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let buffer = buffer + (data ?? Data())
            switch HTTPRequest.parse(buffer) {
            case .incomplete:
                if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer, deadline) }
            case .invalid:
                deadline.cancel()
                self.send(HTTPResponse(status: 400), on: connection)
            case let .complete(request):
                deadline.cancel()
                Task { self.send(await self.endpoint.respond(to: request), on: connection) }
            }
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
