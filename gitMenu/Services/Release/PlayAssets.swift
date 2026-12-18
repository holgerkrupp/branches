import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The kinds of graphics a Google Play store listing holds, with Google's rules for them.
nonisolated public enum PlayImageType: String, CaseIterable, Sendable, Identifiable {
    case icon, featureGraphic, phoneScreenshots, sevenInchScreenshots, tenInchScreenshots

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .icon: String(localized: "App icon")
        case .featureGraphic: String(localized: "Feature graphic")
        case .phoneScreenshots: String(localized: "Phone screenshots")
        case .sevenInchScreenshots: String(localized: "7-inch tablet screenshots")
        case .tenInchScreenshots: String(localized: "10-inch tablet screenshots")
        }
    }

    /// Google Play will not publish a listing without these.
    public var isRequired: Bool { self == .icon || self == .featureGraphic || self == .phoneScreenshots }

    public var requirement: String {
        switch self {
        case .icon: String(localized: "512 × 512 px, PNG, up to 1 MB. Transparency is allowed.")
        case .featureGraphic: String(localized: "1024 × 500 px, JPEG or PNG without transparency.")
        case .phoneScreenshots: String(localized: "2 to 8 images, JPEG or PNG without transparency, 320 to 3840 px per side, the long side at most twice the short one.")
        case .sevenInchScreenshots, .tenInchScreenshots: String(localized: "Up to 8 images, JPEG or PNG without transparency, 320 to 3840 px per side. Optional, but tablets rank better with them.")
        }
    }

    /// The size of a template, for the types that have exactly one.
    public var templateSize: PixelSize? {
        switch self {
        case .icon: PixelSize(512, 512)
        case .featureGraphic: PixelSize(1024, 500)
        default: nil
        }
    }
}

/// An image the user picked for a Google Play listing, checked against Google's rules.
nonisolated public struct PlayUploadFile: Sendable, Identifiable {
    public let id = UUID()
    public let fileName: String
    public let size: PixelSize
    public let contents: Data
    public let mimeType: String
    public let filledTransparency: Bool

    public struct Rejection: LocalizedError, Sendable {
        public let errorDescription: String?
    }

    public init(fileName: String, contents: Data, type: PlayImageType) throws {
        func reject(_ reason: String) -> Rejection { Rejection(errorDescription: "\(fileName): \(reason)") }
        guard let source = CGImageSourceCreateWithData(contents as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let kind = UTType(identifier),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw reject(String(localized: "This file is not an image."))
        }
        let isPNG = kind.conforms(to: .png)
        guard isPNG || kind.conforms(to: .jpeg) else {
            throw reject(String(localized: "Google Play takes PNG or JPEG. Export the image from your editor first."))
        }
        let size = PixelSize(image.width, image.height)
        if let required = type.templateSize {
            guard size == required else {
                throw reject(String(localized: "\(type.title) must be \(required.width) × \(required.height) pixels, not \(size.width) × \(size.height)."))
            }
        } else {
            let short = min(size.width, size.height), long = max(size.width, size.height)
            guard short >= 320, long <= 3840, long <= short * 2 else {
                throw reject(String(localized: "Screenshots need 320 to 3840 pixels per side, the long side at most twice the short one. This one is \(size.width) × \(size.height)."))
            }
        }
        var data = contents
        var filled = false
        var png = isPNG
        // Only the icon may keep transparency.
        if type != .icon, ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
            guard let flattened = AssetUploadFile.withoutAlpha(image) else {
                throw reject(String(localized: "The transparency could not be removed."))
            }
            (data, filled) = flattened
            png = true
        }
        if type == .icon {
            guard png else { throw reject(String(localized: "The app icon must be a PNG.")) }
            guard data.count <= 1_000_000 else { throw reject(String(localized: "The app icon may be at most 1 MB.")) }
        }
        self.fileName = fileName
        self.size = size
        self.contents = data
        self.mimeType = png ? "image/png" : "image/jpeg"
        self.filledTransparency = filled
    }
}

nonisolated public struct PlayImage: Sendable, Equatable, Identifiable {
    public let id: String
    public let url: URL

    /// Google's image servers resize when asked in the address.
    public func thumbnail(width: Int) -> URL { URL(string: url.absoluteString + "=w\(width)") ?? url }
}

nonisolated public struct PlayListingAssets: Sendable, Equatable, Identifiable {
    public let language: String
    public let images: [PlayImageType: [PlayImage]]
    public var id: String { language }

    public func count(_ type: PlayImageType) -> Int { images[type]?.count ?? 0 }

    /// What the listing still lacks to be publishable.
    public var missing: [PlayImageType] {
        PlayImageType.allCases.filter { type in
            type.isRequired && count(type) < (type == .phoneScreenshots ? 2 : 1)
        }
    }
}

extension GooglePlayClient {
    /// Reads the graphics of every language of the store listing. Google only allows
    /// that inside an "edit", so a temporary one is opened and deleted again without
    /// committing; it changes nothing on the store.
    public func listingAssets(_ package: String, token: String) async throws -> [PlayListingAssets] {
        guard Self.isPackageName(package) else { throw GooglePlayError.appNotFound(package) }
        let root = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/\(package)/edits"

        func send(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
            guard let url = URL(string: root + path) else { throw GooglePlayError.invalidResponse }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, status) = try await transport.send(request)
            switch status {
            case 200, 204: return data
            case 401: throw GooglePlayError.unauthorized
            case 403: throw GooglePlayError.forbidden(Self.message(data))
            case 404: throw GooglePlayError.appNotFound(package)
            default: throw GooglePlayError.server(status: status, message: Self.message(data))
            }
        }

        struct Edit: Decodable { let id: String }
        guard let edit = try? JSONDecoder().decode(Edit.self, from: await send("", method: "POST", body: Data("{}".utf8))) else {
            throw GooglePlayError.invalidResponse
        }
        do {
            struct Listings: Decodable {
                struct Listing: Decodable { let language: String }
                let listings: [Listing]?
            }
            struct Images: Decodable {
                struct Image: Decodable { let id: String; let url: String }
                let images: [Image]?
            }
            let languages = try JSONDecoder().decode(Listings.self, from: await send("/\(edit.id)/listings")).listings ?? []
            var result: [PlayListingAssets] = []
            for listing in languages {
                var images: [PlayImageType: [PlayImage]] = [:]
                for type in PlayImageType.allCases {
                    let reply = try JSONDecoder().decode(Images.self, from: await send("/\(edit.id)/listings/\(listing.language)/\(type.rawValue)"))
                    images[type] = (reply.images ?? []).compactMap { image in URL(string: image.url).map { PlayImage(id: image.id, url: $0) } }
                }
                result.append(PlayListingAssets(language: listing.language, images: images))
            }
            _ = try? await send("/\(edit.id)", method: "DELETE")
            return result
        } catch {
            _ = try? await send("/\(edit.id)", method: "DELETE")
            throw error
        }
    }

    /// Puts images into one language of the store listing and publishes the change.
    /// `replacing` removes the images of that type first. The commit is what makes the
    /// change live, so the caller must have asked the user. A failure before it
    /// discards the edit, leaving the listing as it was.
    public func uploadListingImages(
        _ package: String, token: String, language: String, type: PlayImageType, files: [PlayUploadFile], replacing: Bool
    ) async throws {
        guard Self.isPackageName(package), !files.isEmpty,
              language.wholeMatch(of: #/[A-Za-z0-9-]+/#) != nil else { throw GooglePlayError.appNotFound(package) }
        let host = "https://androidpublisher.googleapis.com"
        let edits = "/androidpublisher/v3/applications/\(package)/edits"

        func send(_ address: String, method: String, body: Data? = nil, contentType: String = "application/json") async throws -> Data {
            guard let url = URL(string: host + address) else { throw GooglePlayError.invalidResponse }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                request.httpBody = body
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
            let (data, status) = try await transport.send(request)
            switch status {
            case 200, 204: return data
            case 401: throw GooglePlayError.unauthorized
            case 403: throw GooglePlayError.forbidden(Self.message(data))
            case 404: throw GooglePlayError.appNotFound(package)
            default: throw GooglePlayError.server(status: status, message: Self.message(data))
            }
        }

        struct Edit: Decodable { let id: String }
        guard let edit = try? JSONDecoder().decode(Edit.self, from: await send(edits, method: "POST", body: Data("{}".utf8))) else {
            throw GooglePlayError.invalidResponse
        }
        do {
            let listing = "/\(edit.id)/listings/\(language)/\(type.rawValue)"
            if replacing { _ = try await send(edits + listing, method: "DELETE") }
            for file in files {
                _ = try await send("/upload" + edits + listing + "?uploadType=media", method: "POST", body: file.contents, contentType: file.mimeType)
            }
            _ = try await send(edits + "/\(edit.id):commit", method: "POST")
        } catch {
            _ = try? await send(edits + "/\(edit.id)", method: "DELETE")
            throw error
        }
    }
}
