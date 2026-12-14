import CryptoKit
import Foundation

nonisolated public struct HTTPReply: Sendable {
    public let data: Data
    public let status: Int
    /// Names in lowercase.
    public let headers: [String: String]

    public init(data: Data, status: Int, headers: [String: String] = [:]) {
        self.data = data
        self.status = status
        self.headers = headers
    }
}

nonisolated public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
    /// Like `send`, with the response headers.
    func reply(_ request: URLRequest) async throws -> HTTPReply
}

extension HTTPTransport {
    nonisolated public func reply(_ request: URLRequest) async throws -> HTTPReply {
        let (data, status) = try await send(request)
        return HTTPReply(data: data, status: status)
    }
}

nonisolated public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public func reply(_ request: URLRequest) async throws -> HTTPReply {
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let headers = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { result, field in
            if let name = field.key as? String, let value = field.value as? String { result[name.lowercased()] = value }
        }
        return HTTPReply(data: data, status: http?.statusCode ?? 0, headers: headers)
    }
}

nonisolated public enum AppStoreConnectError: LocalizedError, Equatable {
    case invalidPrivateKey
    case unauthorized
    case server(status: Int, message: String)
    case invalidResponse
    case staleState

    public var errorDescription: String? {
        switch self {
        case .invalidPrivateKey: return "The private key is not a valid App Store Connect .p8 key."
        case .unauthorized: return "App Store Connect rejected the key. Check the Issuer ID, Key ID and .p8 file."
        case let .server(status, message): return "App Store Connect error \(status): \(message)"
        case .invalidResponse: return "App Store Connect sent an unexpected response."
        case .staleState: return "App Store Connect changed since it was reviewed. Refresh before writing."
        }
    }
}

/// ES256 token for the App Store Connect API.
nonisolated public enum AppStoreConnectToken {
    public static func make(_ credentials: AppStoreCredentials, now: Date = Date(), lifetime: TimeInterval = 15 * 60) throws -> String {
        guard let key = try? P256.Signing.PrivateKey(pemRepresentation: credentials.privateKey) else {
            throw AppStoreConnectError.invalidPrivateKey
        }
        let issued = Int(now.timeIntervalSince1970)
        let header = try encode(["alg": "ES256", "kid": credentials.keyID, "typ": "JWT"])
        // Apple rejects lifetimes above 20 minutes.
        let payload = try encode([
            "iss": credentials.issuerID,
            "iat": issued,
            "exp": issued + Int(min(lifetime, 20 * 60)),
            "aud": "appstoreconnect-v1"
        ])
        let signed = "\(header).\(payload)"
        let signature = try key.signature(for: Data(signed.utf8))
        return "\(signed).\(base64URL(signature.rawRepresentation))"
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func encode(_ object: [String: Any]) throws -> String {
        base64URL(try JSONSerialization.data(withJSONObject: object, options: .sortedKeys))
    }
}

/// App Store Connect client. Mutating methods are intentionally explicit and are
/// only called by reviewed UI flows; reads remain safe to use for previews.
nonisolated public struct AppStoreConnectClient: Sendable {
    static let host = "api.appstoreconnect.apple.com"

    private let credentials: AppStoreCredentials
    private let transport: any HTTPTransport

    public init(credentials: AppStoreCredentials, transport: any HTTPTransport = URLSessionTransport()) {
        self.credentials = credentials
        self.transport = transport
    }

    /// Cheapest authenticated request, used to check a new key.
    public func validate() async throws {
        _ = try await page(url("/v1/apps", ["limit": "1"]))
    }

    public func apps() async throws -> [AppStoreApp] {
        var next: URL? = url("/v1/apps", ["limit": "200", "fields[apps]": "name,bundleId,sku", "sort": "name"])
        var apps: [AppStoreApp] = []
        while let current = next, apps.count < 1_000 {
            let page = try await page(current)
            apps += page.data.map {
                AppStoreApp(id: $0.id, name: $0.attributes?.name ?? $0.id, bundleID: $0.attributes?.bundleId ?? "", sku: $0.attributes?.sku)
            }
            next = page.links?.next.flatMap(URL.init(string:))
        }
        return apps
    }

    /// Icons of the apps with recent builds, found with a single request.
    public func appIcons() async throws -> [String: URL] {
        try await icons(["include": "app", "sort": "-uploadedDate", "limit": "200"])
    }

    /// For an app whose builds are too old to be among everyone's most recent ones.
    public func appIcon(appID: String) async throws -> URL? {
        try await icons(["filter[app]": appID, "include": "app", "sort": "-uploadedDate", "limit": "10"])[appID]
    }

    /// Whether no country or region sells the app. Its versions keep saying
    /// "Ready for Distribution" then, so only the availability tells.
    public func isRemovedFromSale(appID: String) async throws -> Bool {
        struct Availability: Decodable {
            struct Resource: Decodable { let id: String }
            let data: Resource
        }
        struct Territories: Decodable {
            struct Resource: Decodable {
                struct Attributes: Decodable { let available: Bool? }
                let attributes: Attributes?
            }
            struct Links: Decodable { let next: String? }
            let data: [Resource]
            let links: Links?
        }
        let availability: Availability
        do {
            availability = try JSONDecoder().decode(Availability.self, from: try await data(url("/v1/apps/\(appID)/appAvailabilityV2")))
        } catch AppStoreConnectError.server(404, _) {
            return false // Never set up for sale.
        }
        var next: URL? = url("/v2/appAvailabilities/\(availability.data.id)/territoryAvailabilities", ["limit": "200"])
        var found = false
        while let current = next {
            let page = try JSONDecoder().decode(Territories.self, from: try await data(current))
            if page.data.contains(where: { $0.attributes?.available != false }) { return false }
            found = found || !page.data.isEmpty
            next = page.links?.next.flatMap(URL.init(string:))
        }
        return found
    }

    private func icons(_ query: [String: String]) async throws -> [String: URL] {
        let page = try await page(url("/v1/builds", query))
        var result: [String: URL] = [:]
        for resource in page.data {
            guard let appID = resource.relationships?.app?.data?.id, result[appID] == nil,
                  let template = resource.attributes?.iconAssetToken?.templateUrl else { continue }
            let address = template
                .replacingOccurrences(of: "{w}", with: "128")
                .replacingOccurrences(of: "{h}", with: "128")
                .replacingOccurrences(of: "{f}", with: "png")
            if address.hasPrefix("https://") { result[appID] = URL(string: address) }
        }
        return result
    }

    /// Versions of every platform the app has, newest first.
    public func versions(appID: String) async throws -> [AppStorePlatform: [AppStoreVersion]] {
        var next: URL? = url("/v1/apps/\(appID)/appStoreVersions", ["include": "build", "limit": "200"])
        var result: [AppStorePlatform: [AppStoreVersion]] = [:]
        var count = 0
        while let current = next, count < 1_000 {
            let page = try await page(current)
            let builds = Dictionary((page.included ?? []).filter { $0.type == "builds" }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for resource in page.data {
                guard let attributes = resource.attributes, let version = attributes.versionString,
                      let platform = attributes.platform.flatMap(AppStorePlatform.init(rawValue:)),
                      let state = attributes.appVersionState ?? attributes.appStoreState else { continue }
                let build = resource.relationships?.build?.data.flatMap { builds[$0.id] }
                result[platform, default: []].append(AppStoreVersion(
                    id: resource.id,
                    versionString: version,
                    state: state,
                    createdDate: Self.date(attributes.createdDate),
                    buildNumber: build?.attributes?.version,
                    uploadedDate: Self.date(build?.attributes?.uploadedDate)
                ))
            }
            count += page.data.count
            next = page.links?.next.flatMap(URL.init(string:))
        }
        return result.mapValues { versions in
            versions.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        }
    }

    public func localizations(versionID: String) async throws -> [AppStoreVersionLocalization] {
        let response = try await data(url("/v1/appStoreVersions/\(versionID)/appStoreVersionLocalizations", [
            "fields[appStoreVersionLocalizations]": "locale,description,keywords,marketingUrl,promotionalText,supportUrl,whatsNew",
            "limit": "50"
        ]))
        return try decodeResources(response).map(Self.localization)
    }

    /// Creates an empty editable version. The caller must obtain explicit user
    /// confirmation before invoking this method.
    public func createVersion(appID: String, platform: AppStorePlatform, versionString: String, copyright: String? = nil, releaseType: String = "MANUAL") async throws -> AppStoreVersion {
        var attributes: [String: Any] = ["platform": platform.rawValue, "versionString": versionString, "releaseType": releaseType]
        if let copyright { attributes["copyright"] = copyright }
        let body: [String: Any] = ["data": [
            "type": "appStoreVersions",
            "attributes": attributes,
            "relationships": ["app": ["data": ["type": "apps", "id": appID]]]
        ]]
        let response = try await data(url("/v1/appStoreVersions"), method: "POST", body: try JSONSerialization.data(withJSONObject: body), accepted: [201])
        guard let resource = try decodeResource(response), let attributes = resource.attributes,
              let version = attributes.versionString, let state = attributes.appVersionState ?? attributes.appStoreState else { throw AppStoreConnectError.invalidResponse }
        return AppStoreVersion(id: resource.id, versionString: version, state: state, createdDate: Self.date(attributes.createdDate))
    }

    /// Updates exactly one field after the caller has re-fetched and compared the
    /// displayed localization. No truncation or merge is performed here.
    public func updateLocalization(id: String, field: AppStoreMetadataField, value: String?) async throws -> AppStoreVersionLocalization {
        if let value, let error = AppStoreMetadataValidation.error(for: field, value: value) { throw AppStoreConnectError.server(status: 422, message: error) }
        let key: String = field == .marketingURL ? "marketingUrl" : field == .supportURL ? "supportUrl" : field.rawValue
        let replacement: Any = value.map { $0 as Any } ?? NSNull()
        let body: [String: Any] = ["data": ["type": "appStoreVersionLocalizations", "id": id, "attributes": [key: replacement]]]
        let response = try await data(url("/v1/appStoreVersionLocalizations/\(id)"), method: "PATCH", body: try JSONSerialization.data(withJSONObject: body), accepted: [200])
        guard let resource = try decodeResource(response) else { throw AppStoreConnectError.invalidResponse }
        return Self.localization(resource)
    }

    public func updateLocalizationIfUnchanged(versionID: String, localizationID: String, expected: AppStoreVersionLocalization, field: AppStoreMetadataField, value: String?) async throws -> AppStoreVersionLocalization {
        guard let current = try await localizations(versionID: versionID).first(where: { $0.id == localizationID }) else { throw AppStoreConnectError.staleState }
        guard current.value(for: field) == expected.value(for: field) else { throw AppStoreConnectError.staleState }
        return try await updateLocalization(id: localizationID, field: field, value: value)
    }

    /// Associates an already processed build with an editable version.
    public func associateBuild(versionID: String, buildID: String) async throws {
        let body: [String: Any] = ["data": ["type": "builds", "id": buildID]]
        _ = try await data(url("/v1/appStoreVersions/\(versionID)/relationships/build"), method: "PATCH", body: try JSONSerialization.data(withJSONObject: body), accepted: [204])
    }

    /// Submits one version to App Review. Apple performs the completeness checks.
    public func submitVersion(versionID: String) async throws {
        let body: [String: Any] = ["data": ["type": "appStoreVersionSubmissions", "relationships": ["appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionID]]]]]
        _ = try await data(url("/v1/appStoreVersionSubmissions"), method: "POST", body: try JSONSerialization.data(withJSONObject: body), accepted: [201])
    }

    /// The newest TestFlight build of every platform. `expected` platforms missing from
    /// the app's most recent builds are asked for one by one.
    public func latestBuilds(appID: String, expected: Set<AppStorePlatform>) async throws -> [AppStorePlatform: AppStoreBuild] {
        var result = try await builds(appID: appID, platform: nil)
        for platform in AppStorePlatform.allCases where expected.contains(platform) && result[platform] == nil {
            result[platform] = try await builds(appID: appID, platform: platform)[platform]
        }
        return result
    }

    private func builds(appID: String, platform: AppStorePlatform?) async throws -> [AppStorePlatform: AppStoreBuild] {
        var query = [
            "filter[app]": appID,
            "include": "preReleaseVersion",
            "sort": "-uploadedDate",
            "limit": platform == nil ? "200" : "1"
        ]
        query["filter[preReleaseVersion.platform]"] = platform?.rawValue
        let page = try await page(url("/v1/builds", query))
        let releases = Dictionary((page.included ?? []).filter { $0.type == "preReleaseVersions" }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var result: [AppStorePlatform: AppStoreBuild] = [:]
        for resource in page.data {
            let release = resource.relationships?.preReleaseVersion?.data.flatMap { releases[$0.id] }
            guard let number = resource.attributes?.version,
                  let found = platform ?? release?.attributes?.platform.flatMap(AppStorePlatform.init(rawValue:)),
                  result[found] == nil else { continue }
            result[found] = AppStoreBuild(
                id: resource.id,
                version: release?.attributes?.version,
                buildNumber: number,
                uploadedDate: Self.date(resource.attributes?.uploadedDate),
                processingState: resource.attributes?.processingState
            )
        }
        return result
    }

    // MARK: - Transport

    private struct Page: Decodable {
        struct Identifier: Decodable { let id: String }
        struct Relationship: Decodable { let data: Identifier? }
        struct Relationships: Decodable {
            let build: Relationship?
            let preReleaseVersion: Relationship?
            let app: Relationship?
        }
        struct Icon: Decodable { let templateUrl: String? }
        struct Attributes: Decodable {
            let name: String?
            let bundleId: String?
            let sku: String?
            let versionString: String?
            let appVersionState: String?
            let appStoreState: String?
            let createdDate: String?
            let uploadedDate: String?
            let version: String?
            let platform: String?
            let iconAssetToken: Icon?
            let locale: String?
            let description: String?
            let keywords: String?
            let marketingUrl: String?
            let promotionalText: String?
            let supportUrl: String?
            let whatsNew: String?
            let processingState: String?
        }
        struct Resource: Decodable {
            let type: String
            let id: String
            let attributes: Attributes?
            let relationships: Relationships?
        }
        struct Links: Decodable { let next: String? }

        let data: [Resource]
        let included: [Resource]?
        let links: Links?
    }

    private struct Failure: Decodable {
        struct Item: Decodable { let detail: String?; let title: String? }
        let errors: [Item]
    }

    private func decodeResources(_ data: Data) throws -> [Page.Resource] {
        try JSONDecoder().decode(Page.self, from: data).data
    }

    private func decodeResource(_ data: Data) throws -> Page.Resource? {
        try JSONDecoder().decode(Page.self, from: data).data.first
    }

    private static func localization(_ resource: Page.Resource) -> AppStoreVersionLocalization {
        let a = resource.attributes!
        return AppStoreVersionLocalization(id: resource.id, locale: a.locale ?? "", description: a.description, keywords: a.keywords,
                                           marketingURL: a.marketingUrl.flatMap(URL.init(string:)), promotionalText: a.promotionalText,
                                           supportURL: a.supportUrl.flatMap(URL.init(string:)), whatsNew: a.whatsNew)
    }

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        components.path = path
        components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.url!
    }

    /// An authenticated request to App Store Connect.
    func data(
        _ url: URL,
        method: String = "GET",
        body: Data? = nil,
        accept: String? = nil,
        accepted: Set<Int> = [200]
    ) async throws -> Data {
        // The token must never follow a pagination link elsewhere.
        guard url.scheme == "https", url.host() == Self.host else { throw AppStoreConnectError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(try AppStoreConnectToken.make(credentials))", forHTTPHeaderField: "Authorization")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await transport.send(request)

        guard accepted.contains(status) else {
            if status == 401 { throw AppStoreConnectError.unauthorized }
            let first = (try? JSONDecoder().decode(Failure.self, from: data))?.errors.first
            throw AppStoreConnectError.server(status: status, message: first?.detail ?? first?.title ?? "Request failed")
        }
        return data
    }

    private func page(_ url: URL) async throws -> Page {
        let response = try await data(url)
        guard let page = try? JSONDecoder().decode(Page.self, from: response) else {
            throw AppStoreConnectError.invalidResponse
        }
        return page
    }

    private static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let date = try? Date(value, strategy: .iso8601) { return date }
        return try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
