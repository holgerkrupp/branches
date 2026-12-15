#if os(macOS)
import Foundation
import Observation
import Security

/// Runs the server that lets agents on this Mac use the app's data.
@MainActor
@Observable
final class MCPController {
    private enum Key {
        static let enabled = "mcpEnabled"
        static let editsPlans = "mcpEditsPlans"
        static let writesIssues = "mcpWritesIssues"
        static let port = "mcpPort"
        static let token = "mcp-token"
    }

    enum Status: Equatable {
        case off
        case starting
        case running
        case failed(String)
    }

    private(set) var status = Status.off

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Key.enabled)
            if isEnabled { start() } else { stop() }
        }
    }

    var editsPlans: Bool {
        didSet { defaults.set(editsPlans, forKey: Key.editsPlans) }
    }

    var writesIssues: Bool {
        didSet { defaults.set(writesIssues, forKey: Key.writesIssues) }
    }

    let port: UInt16
    @ObservationIgnored private let store: GitMenuStore
    @ObservationIgnored private let subscriptionManager: SubscriptionManager
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var server: MCPHTTPServer?
    @ObservationIgnored private lazy var workspace = StoreMCPWorkspace(store: store, subscriptionManager: subscriptionManager)

    init(store: GitMenuStore, subscriptionManager: SubscriptionManager, secrets: any SecretStore = KeychainStore()) {
        self.store = store
        self.subscriptionManager = subscriptionManager
        self.secrets = secrets
        isEnabled = defaults.bool(forKey: Key.enabled)
        editsPlans = defaults.bool(forKey: Key.editsPlans)
        writesIssues = defaults.bool(forKey: Key.writesIssues)
        port = UInt16(exactly: defaults.integer(forKey: Key.port)).flatMap { $0 > 1023 ? $0 : nil } ?? 47_247
    }

    var address: String { "http://127.0.0.1:\(port)\(MCPEndpoint.path)" }

    /// Contains the access token, so it is only ever copied on request.
    var claudeCommand: String? {
        secrets.read(Key.token).map { "claude mcp add --transport http branches \(address) --header \"Authorization: Bearer \($0)\"" }
    }

    var token: String? { secrets.read(Key.token) }

    /// Clients using the old token lose access.
    func replaceToken() {
        do {
            try secrets.write(nil, to: Key.token)
            if isEnabled { start() }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func start() {
        stop()
        guard isEnabled else { return }
        // Locks depend on it, and no window may have been opened yet.
        subscriptionManager.start()

        do {
            let token = try token ?? makeToken()
            let workspace = workspace
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            let handler = MCPProtocol(serverVersion: version, instructions: BranchesTools.instructions) { [weak self] in
                await BranchesTools.all(workspace, permissions: self?.permissions ?? MCPPermissions())
            }
            let server = MCPHTTPServer(endpoint: MCPEndpoint(port: port, token: token, handler: handler))
            self.server = server
            status = .starting
            try server.start { [weak self, weak server] error in
                Task { @MainActor [weak self, weak server] in
                    guard let self, let server, self.server === server else { return }
                    self.status = error.map { .failed($0.localizedDescription) } ?? .running
                }
            }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private var permissions: MCPPermissions {
        MCPPermissions(editsPlans: editsPlans, writesIssues: writesIssues)
    }

    private func stop() {
        server?.stop()
        server = nil
        status = .off
    }

    private func makeToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw MCPToolError("No access token could be made.")
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try secrets.write(token, to: Key.token)
        return token
    }
}
#endif
