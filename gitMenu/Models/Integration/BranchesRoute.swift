import Foundation
import CryptoKit

nonisolated struct BranchesRoute: Equatable, Sendable {
    enum Kind: String, Sendable { case repository, app, plan, issue }
    let kind: Kind
    let id: String

    init(kind: Kind, stableKey: String) {
        self.kind = kind
        id = SHA256.hash(data: Data(stableKey.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var url: URL { URL(string: "branches://\(kind.rawValue)/\(id)")! }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host, let kind = Kind(rawValue: host) else { return nil }
        let id = String(parts.percentEncodedPath.dropFirst())
        guard id.utf8.count == 64,
              id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              url.absoluteString == "branches://\(kind.rawValue)/\(id)" else { return nil }
        self.id = id
        self.kind = kind
    }
}
