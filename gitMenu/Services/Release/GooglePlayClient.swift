import Foundation
import Security

/// The parts of a Google Cloud service account key that the app needs.
nonisolated public struct GooglePlayCredentials: Codable, Equatable, Sendable {
    public var clientEmail: String
    /// PEM. Only ever stored in the Keychain.
    public var privateKey: String

    public init(clientEmail: String, privateKey: String) {
        self.clientEmail = clientEmail
        self.privateKey = privateKey
    }

    /// Reads the JSON key file as Google Cloud offers it for download. Everything else in
    /// the file, including its token address, is ignored.
    public init(keyFile: Data) throws {
        struct File: Decodable {
            let type: String
            let client_email: String
            let private_key: String
        }
        guard let file = try? JSONDecoder().decode(File.self, from: keyFile),
              file.type == "service_account", !file.client_email.isEmpty, !file.private_key.isEmpty else {
            throw GooglePlayError.invalidKeyFile
        }
        self.init(clientEmail: file.client_email, privateKey: file.private_key)
    }
}

nonisolated public enum GooglePlayError: LocalizedError, Equatable {
    case invalidKeyFile
    case unauthorized
    case forbidden(String)
    case appNotFound(String)
    case server(status: Int, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidKeyFile: return String(localized: "This is not a valid JSON key of a Google Cloud service account.")
        case .unauthorized: return String(localized: "Google rejected the key. Check that it still exists in Google Cloud.")
        case let .forbidden(message): return String(localized: "Google Play denied access. Invite the service account in Play Console under Users and permissions. (\(message))")
        case let .appNotFound(package): return String(localized: "Google Play has no app “\(package)” that this service account can see.")
        case let .server(status, message): return String(localized: "Google Play error \(status): \(message)")
        case .invalidResponse: return String(localized: "Google Play sent an unexpected response.")
        }
    }
}

/// What the production track of one app says.
nonisolated public struct PlayReleaseStatus: Codable, Equatable, Sendable {
    public var liveVersion: String?
    public var nextVersion: String?
    /// Raw `releaseLifecycleState` of the next version.
    public var nextState: String?

    nonisolated struct Release: Decodable {
        struct Artifact: Decodable { let versionCode: Int? }
        let releaseName: String?
        let activeArtifacts: [Artifact]?
        let releaseLifecycleState: String?

        var versionCode: Int? { activeArtifacts?.compactMap(\.versionCode).max() }
        var isPublished: Bool { releaseLifecycleState == "RELEASE_LIFECYCLE_STATE_PUBLISHED" }

        var version: String? {
            guard let name = releaseName, !name.isEmpty else { return versionCode.map(String.init) }
            // Play Console names a release "42 (1.4)" unless told otherwise.
            if let match = name.wholeMatch(of: #/\d+ \((.+)\)/#) { return String(match.1) }
            return name
        }
    }

    init(releases: [Release]) {
        func newest(_ candidates: [Release]) -> Release? {
            candidates.max { ($0.versionCode ?? 0) < ($1.versionCode ?? 0) }
        }
        let live = newest(releases.filter(\.isPublished))
        let next = newest(releases.filter { release in
            guard !release.isPublished else { return false }
            guard let code = release.versionCode, let liveCode = live?.versionCode else { return true }
            return code > liveCode
        })
        liveVersion = live?.version
        nextVersion = next.map { $0.version ?? String(localized: "New release") }
        nextState = next?.releaseLifecycleState
    }

    public var nextStateTitle: String? {
        switch nextState {
        case "RELEASE_LIFECYCLE_STATE_DRAFT": return String(localized: "Draft")
        case "RELEASE_LIFECYCLE_STATE_NOT_SENT_FOR_REVIEW": return String(localized: "Not Sent for Review")
        case "RELEASE_LIFECYCLE_STATE_IN_REVIEW": return String(localized: "In Review")
        case "RELEASE_LIFECYCLE_STATE_APPROVED_NOT_PUBLISHED": return String(localized: "Ready to Publish")
        case "RELEASE_LIFECYCLE_STATE_NOT_APPROVED": return String(localized: "Rejected")
        default: return nil
        }
    }
}

/// RS256 assertion with which a service account asks Google for an access token.
nonisolated public enum GooglePlayToken {
    /// Fixed, so that a key file cannot send the signed assertion elsewhere.
    static let endpoint = URL(string: "https://oauth2.googleapis.com/token")!

    public static func assertion(_ credentials: GooglePlayCredentials, now: Date = Date()) throws -> String {
        let key = try signingKey(pem: credentials.privateKey)
        let issued = Int(now.timeIntervalSince1970)
        let header = try encode(["alg": "RS256", "typ": "JWT"])
        let payload = try encode([
            "iss": credentials.clientEmail,
            "scope": "https://www.googleapis.com/auth/androidpublisher",
            "aud": endpoint.absoluteString,
            "iat": issued,
            "exp": issued + 600
        ])
        let signed = "\(header).\(payload)"
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(signed.utf8) as CFData, nil) else {
            throw GooglePlayError.invalidKeyFile
        }
        return "\(signed).\(base64URL(signature as Data))"
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
    }

    private static func encode(_ object: [String: Any]) throws -> String {
        base64URL(try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
    }

    private static func signingKey(pem: String) throws -> SecKey {
        let body = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body), let pkcs1 = unwrapPKCS8(der) else { throw GooglePlayError.invalidKeyFile }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, nil) else { throw GooglePlayError.invalidKeyFile }
        return key
    }

    /// Google hands out PKCS#8, Security wants the PKCS#1 key inside it:
    /// SEQUENCE { INTEGER version, SEQUENCE algorithm, OCTET STRING key }.
    private static func unwrapPKCS8(_ der: Data) -> Data? {
        let bytes = [UInt8](der)
        var index = 0
        func element(_ tag: UInt8) -> Range<Int>? {
            guard index + 2 <= bytes.count, bytes[index] == tag else { return nil }
            var length = Int(bytes[index + 1])
            index += 2
            if length > 0x7f {
                let count = length & 0x7f
                guard count > 0, count <= 4, index + count <= bytes.count else { return nil }
                length = bytes[index..<index + count].reduce(0) { $0 << 8 | Int($1) }
                index += count
            }
            guard index + length <= bytes.count else { return nil }
            return index..<index + length
        }
        guard element(0x30) != nil, let version = element(0x02) else { return nil }
        index = version.upperBound
        guard let algorithm = element(0x30) else { return nil }
        index = algorithm.upperBound
        guard let key = element(0x04) else { return nil }
        return Data(bytes[key])
    }
}

/// Read-only client for the Google Play Developer API. It never opens an "edit", which
/// would invalidate an upload that fastlane or a CI job has in progress.
nonisolated public struct GooglePlayClient: Sendable {
    private let credentials: GooglePlayCredentials
    private let transport: any HTTPTransport

    public init(credentials: GooglePlayCredentials, transport: any HTTPTransport = URLSessionTransport()) {
        self.credentials = credentials
        self.transport = transport
    }

    /// Exchanges the key for a token valid for about an hour. Also how a new key is checked.
    public func accessToken() async throws -> String {
        var request = URLRequest(url: GooglePlayToken.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let assertion = try GooglePlayToken.assertion(credentials)
        request.httpBody = Data("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=\(assertion)".utf8)
        let (data, status) = try await transport.send(request)
        if status == 400 || status == 401 { throw GooglePlayError.unauthorized }
        guard status == 200 else { throw GooglePlayError.server(status: status, message: Self.message(data)) }
        struct Reply: Decodable { let access_token: String }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw GooglePlayError.invalidResponse }
        return reply.access_token
    }

    public func production(_ package: String, token: String) async throws -> PlayReleaseStatus {
        guard Self.isPackageName(package),
              let url = URL(string: "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/\(package)/tracks/production/releases") else {
            throw GooglePlayError.appNotFound(package)
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await transport.send(request)
        switch status {
        case 200: break
        case 401: throw GooglePlayError.unauthorized
        case 403: throw GooglePlayError.forbidden(Self.message(data))
        case 404: throw GooglePlayError.appNotFound(package)
        default: throw GooglePlayError.server(status: status, message: Self.message(data))
        }
        struct Reply: Decodable { let releases: [PlayReleaseStatus.Release]? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw GooglePlayError.invalidResponse }
        return PlayReleaseStatus(releases: reply.releases ?? [])
    }

    /// An Android application ID such as `com.example.app`. It becomes part of a URL.
    public static func isPackageName(_ value: String) -> Bool {
        value.wholeMatch(of: #/[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+/#) != nil
    }

    private static func message(_ data: Data) -> String {
        struct Reply: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
        }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.error?.message ?? String(localized: "No details")
    }
}
