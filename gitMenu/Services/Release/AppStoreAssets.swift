import Foundation

nonisolated public struct PixelSize: Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }

    public var flipped: PixelSize { PixelSize(height, width) }
}

/// The images an App Store product page asks for, at the sizes Apple documents:
/// developer.apple.com/help/app-store-connect/reference/app-information/
/// (screenshot-specifications and creative-assets-specifications).
nonisolated public enum StoreAssetKind: String, CaseIterable, Sendable, Identifiable {
    case iPhone, iPhoneDuoOuter, iPhoneDuoInner, iPad, mac, appleTV, visionPro
    case header, search, universal

    public var id: String { rawValue }

    public enum Need: Sendable { case required, upcoming, optional }

    public var title: String {
        switch self {
        case .iPhone: "iPhone screenshots"
        case .iPhoneDuoOuter: "iPhone Duo outer screenshots"
        case .iPhoneDuoInner: "iPhone Duo inner screenshots"
        case .iPad: "iPad 13″ screenshots"
        case .mac: "Mac screenshots"
        case .appleTV: "Apple TV screenshots"
        case .visionPro: "Vision Pro screenshots"
        case .header: "Product page header"
        case .search: "Search results image"
        case .universal: "Universal image (header and search)"
        }
    }

    public var need: Need {
        switch self {
        case .iPhone, .iPad, .mac, .appleTV, .visionPro: .required
        case .iPhoneDuoOuter, .iPhoneDuoInner: .upcoming
        case .header, .search, .universal: .optional
        }
    }

    public var isScreenshot: Bool {
        switch self {
        case .header, .search, .universal: false
        default: true
        }
    }

    public var canRotate: Bool {
        switch self {
        case .iPhone, .iPhoneDuoOuter, .iPhoneDuoInner, .iPad: true
        default: false
        }
    }

    public var templateSize: PixelSize {
        switch self {
        case .iPhone: PixelSize(1320, 2868)
        case .iPhoneDuoOuter: PixelSize(1398, 2034)
        case .iPhoneDuoInner: PixelSize(2007, 2853)
        case .iPad: PixelSize(2064, 2752)
        case .mac: PixelSize(2880, 1800)
        case .appleTV, .visionPro: PixelSize(3840, 2160)
        case .header: PixelSize(3840, 1646)
        case .search: PixelSize(3840, 2560)
        case .universal: PixelSize(5244, 2950)
        }
    }

    /// Where the important artwork belongs, from the top left.
    public var safeArea: (x: Int, y: Int, size: PixelSize)? {
        switch self {
        case .header: (1097, 493, PixelSize(1646, 661))
        case .search: (836, 765, PixelSize(2168, 1030))
        case .universal: (1921, 660, PixelSize(1402, 962))
        default: nil
        }
    }

    /// Whether an image of this size fills the requirement. Smaller iPhone and iPad
    /// displays are scaled from the large one, so only the large sizes count.
    public func accepts(_ size: PixelSize) -> Bool {
        func either(_ sizes: [PixelSize]) -> Bool { sizes.contains(size) || sizes.contains(size.flipped) }
        switch self {
        case .iPhone:
            return either([PixelSize(1260, 2736), PixelSize(1290, 2796), PixelSize(1320, 2868), PixelSize(1284, 2778), PixelSize(1242, 2688)])
        case .iPhoneDuoOuter: return either([PixelSize(1398, 2034)])
        case .iPhoneDuoInner: return either([PixelSize(2007, 2853)])
        case .iPad: return either([PixelSize(2064, 2752), PixelSize(2048, 2732)])
        case .mac: return [PixelSize(1280, 800), PixelSize(1440, 900), PixelSize(2560, 1600), PixelSize(2880, 1800)].contains(size)
        case .appleTV: return size == PixelSize(1920, 1080) || size == PixelSize(3840, 2160)
        case .visionPro: return size == PixelSize(3840, 2160)
        case .header, .universal: return size == templateSize
        case .search: return size.width * 2 == size.height * 3 && (1920...3840).contains(size.width)
        }
    }

    public var allowsJPEG: Bool {
        self != .header && self != .universal
    }

    /// Screenshots of the smaller displays, which can be uploaded but fill no requirement.
    static let smallerScreenshotSizes: Set<PixelSize> = Set([
        PixelSize(1179, 2556), PixelSize(1206, 2622), PixelSize(1170, 2532), PixelSize(1125, 2436), PixelSize(1080, 2340),
        PixelSize(1242, 2208), PixelSize(750, 1334), PixelSize(640, 1096), PixelSize(640, 1136), PixelSize(640, 920), PixelSize(640, 960),
        PixelSize(1488, 2266), PixelSize(1512, 2316), PixelSize(1668, 2420), PixelSize(1668, 2388), PixelSize(1640, 2360),
        PixelSize(1668, 2224), PixelSize(1536, 2008), PixelSize(1536, 2048), PixelSize(768, 1004), PixelSize(768, 1024),
        PixelSize(422, 514), PixelSize(410, 502), PixelSize(416, 496), PixelSize(396, 484), PixelSize(368, 448), PixelSize(312, 390)
    ].flatMap { [$0, $0.flipped] })

    public static func kinds(for platform: AppStorePlatform, includesIPad: Bool) -> [StoreAssetKind] {
        switch platform {
        case .iOS:
            [.iPhone] + (includesIPad ? [.iPad] : []) + [.iPhoneDuoOuter, .iPhoneDuoInner, .header, .search]
        case .macOS: [.mac]
        case .tvOS: [.appleTV]
        case .visionOS: [.visionPro]
        }
    }
}

/// An image in an app's Asset Library, placed on a product page or not.
nonisolated public struct LibraryAsset: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// Raw `AppAssetLibraryAssetState`, for example `PREPARE_FOR_SUBMISSION`.
    public let state: String
    public let size: PixelSize?
    public let templateURL: String?

    public var picture: PlacedAsset {
        PlacedAsset(placementType: "", group: "", size: size, templateURL: templateURL)
    }

    /// Not through App Review, and still something the user may care about.
    public var isUnreviewed: Bool { !["ACCEPTED", "APPROVED", "ARCHIVED", "AWAITING_UPLOAD"].contains(state) }
    public var canSubmit: Bool { state == "PREPARE_FOR_SUBMISSION" }
    public var isUsable: Bool { !["FAILED", "ARCHIVED", "AWAITING_UPLOAD", "REJECTED"].contains(state) }

    public var stateTitle: String {
        switch state {
        case "UPLOAD_COMPLETE", "COMPLETE": "Processing"
        case "PREPARE_FOR_SUBMISSION": "Not submitted"
        case "READY_FOR_REVIEW": "In a draft submission"
        case "WAITING_FOR_REVIEW": "Waiting for review"
        case "IN_REVIEW": "In review"
        case "REJECTED": "Rejected"
        case "FAILED": "Processing failed"
        default: state.split(separator: "_").map { $0.capitalized }.joined(separator: " ")
        }
    }
}

/// One image or video shown on a localized product page.
nonisolated public struct PlacedAsset: Sendable, Equatable {
    /// `APP_SCREENSHOT`, `PRODUCT_PAGE_HEADER_ASSET`, …
    public var placementType: String
    /// The placement group, or the display type of a screenshot set from the older API.
    public var group: String
    public var size: PixelSize?
    /// Address of the picture with `{w}`, `{h}` and `{f}` for width, height and format.
    public var templateURL: String?

    public init(placementType: String, group: String, size: PixelSize? = nil, templateURL: String? = nil) {
        self.placementType = placementType
        self.group = group
        self.size = size
        self.templateURL = templateURL
    }

    /// The picture scaled to fit into a square of `maxPixels`, never larger than the original.
    public func imageURL(maxPixels: Int) -> URL? {
        guard let templateURL, let size, size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, Double(maxPixels) / Double(max(size.width, size.height)))
        let address = templateURL
            .replacing("{w}", with: String(Int((Double(size.width) * scale).rounded())))
            .replacing("{h}", with: String(Int((Double(size.height) * scale).rounded())))
            .replacing("{f}", with: "png")
        return address.hasPrefix("https://") ? URL(string: address) : nil
    }

    public func fills(_ kind: StoreAssetKind) -> Bool {
        switch kind {
        case .header: return placementType == "PRODUCT_PAGE_HEADER_ASSET"
        case .search: return placementType == "APP_STORE_SEARCH_RESULTS_ASSET"
        case .universal: return false
        default: break
        }
        guard placementType == "APP_SCREENSHOT" else { return false }
        if let size { return kind.accepts(size) }
        let group = group.uppercased()
        switch kind {
        case .iPhone:
            return ["DYNAMIC_ISLAND_LARGE", "FACE_ID_LARGE", "APP_IPHONE_69", "APP_IPHONE_67", "APP_IPHONE_65"].contains(where: group.contains)
        case .iPad:
            return ["IPAD_13", "IPAD_129", "IPAD_PRO_3GEN_129", "IPAD_PRO_129"].contains(where: group.contains)
        case .mac: return group == "APP_DESKTOP" || group.hasPrefix("MAC")
        case .appleTV: return group.contains("APPLE_TV") || group.hasPrefix("TV")
        case .visionPro: return group.contains("VISION")
        default: return false
        }
    }
}

nonisolated public enum StoreLanguages {
    /// Languages the app is translated into that the App Store page is not.
    public static func missing(project: Set<String>, store: [String]) -> [String] {
        let listed = Set(store.map(key))
        var seen: Set<String> = []
        return project.sorted().filter { $0 != "Base" && !listed.contains(key($0)) && seen.insert(key($0)).inserted }
    }

    /// Regions share screenshots' language; the two Chinese scripts do not.
    static func key(_ identifier: String) -> String {
        let language = Locale.Language(identifier: identifier.replacing("_", with: "-"))
        let code = language.languageCode?.identifier ?? identifier
        guard code == "zh" else { return code }
        return code + "-" + (language.maximalIdentifier.contains("Hant") ? "Hant" : "Hans")
    }
}

/// What the Xcode projects of a repository say about the app.
nonisolated public struct XcodeAppTraits: Sendable, Equatable {
    public var languages: Set<String> = []
    /// `nil` when no project names its device families.
    public var runsOnIPad: Bool?

    public init(projectFiles: [String]) {
        for text in projectFiles {
            for match in text.matches(of: #/knownRegions\s*=\s*\(([^)]*)\)/#) {
                for region in match.1.split(separator: ",") {
                    let name = region.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
                    if !name.isEmpty, name != "Base" { languages.insert(name) }
                }
            }
            for match in text.matches(of: #/TARGETED_DEVICE_FAMILY\s*=\s*"?([0-9, ]+)"?/#) {
                let families = match.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                runsOnIPad = (runsOnIPad ?? false) || families.contains("2")
            }
        }
    }
}

// MARK: - App Store Connect

extension AppStoreConnectClient {
    nonisolated private struct AssetResource: Decodable {
        struct Image: Decodable { let width: Int?; let height: Int?; let templateUrl: String? }
        struct Operation: Decodable {
            struct Header: Decodable { let name: String; let value: String }
            let method: String
            let url: String
            let length: Int
            let offset: Int
            let requestHeaders: [Header]?
        }
        struct Attributes: Decodable {
            let placementType: String?
            let state: String?
            let fileName: String?
            let referenceName: String?
            let imageAsset: Image?
            let screenshotDisplayType: String?
            let placementGroup: String?
            let uploadOperations: [Operation]?
        }
        struct Identifier: Decodable { let id: String }
        struct One: Decodable { let data: Identifier? }
        struct Many: Decodable { let data: [Identifier]? }
        struct Relationships: Decodable {
            let image: One?
            let video: One?
            let appScreenshots: Many?
        }
        let id: String
        let type: String
        let attributes: Attributes?
        let relationships: Relationships?

        var size: PixelSize? {
            guard let width = attributes?.imageAsset?.width, let height = attributes?.imageAsset?.height else { return nil }
            return PixelSize(width, height)
        }
    }

    nonisolated private struct AssetPage: Decodable {
        struct Links: Decodable { let next: String? }
        let data: [AssetResource]
        let included: [AssetResource]?
        let links: Links?
    }

    nonisolated private struct AssetDocument: Decodable {
        let data: AssetResource
    }

    private func assetPages(_ first: URL) async throws -> [AssetPage] {
        var pages: [AssetPage] = []
        var next: URL? = first
        while let current = next, pages.count < 50 {
            let page = try JSONDecoder().decode(AssetPage.self, from: try await data(current))
            pages.append(page)
            next = page.links?.next.flatMap(URL.init(string:))
        }
        return pages
    }

    /// Screenshots, header and search images of one localized product page.
    public func placedAssets(localizationID: String) async throws -> [PlacedAsset] {
        var placed: [PlacedAsset] = []
        var placementError: (any Error)?
        do {
            let pages = try await assetPages(url("/v1/appStoreVersionLocalizations/\(localizationID)/placements", [
                "include": "image", "limit": "200"
            ]))
            for page in pages {
                let images = Dictionary((page.included ?? []).filter { $0.type == "appAssetLibraryImages" }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for resource in page.data {
                    guard let type = resource.attributes?.placementType, resource.attributes?.state != "FAILED" else { continue }
                    let image = resource.relationships?.image?.data.flatMap { images[$0.id] }
                    placed.append(PlacedAsset(placementType: type, group: resource.attributes?.placementGroup ?? "", size: image?.size, templateURL: image?.attributes?.imageAsset?.templateUrl))
                }
            }
        } catch let error as AppStoreConnectError where error != .unauthorized {
            placementError = error
        }
        if placed.contains(where: { $0.placementType == "APP_SCREENSHOT" }) { return placed }

        // Screenshots uploaded before the Asset Library may only show up in their sets.
        do {
            let pages = try await assetPages(url("/v1/appStoreVersionLocalizations/\(localizationID)/appScreenshotSets", [
                "include": "appScreenshots", "limit": "50", "limit[appScreenshots]": "10"
            ]))
            for page in pages {
                let images = Dictionary((page.included ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for set in page.data {
                    guard let group = set.attributes?.screenshotDisplayType, !group.hasPrefix("IMESSAGE") else { continue }
                    for screenshot in set.relationships?.appScreenshots?.data ?? [] {
                        placed.append(PlacedAsset(placementType: "APP_SCREENSHOT", group: group, size: images[screenshot.id]?.size, templateURL: images[screenshot.id]?.attributes?.imageAsset?.templateUrl))
                    }
                }
            }
        } catch {
            // One working answer is enough; with none, "missing" would be a guess.
            if let placementError { throw placementError }
        }
        return placed
    }

    public func assetLibraryID(appID: String) async throws -> String {
        try JSONDecoder().decode(AssetDocument.self, from: try await data(url("/v1/apps/\(appID)/assetLibrary"))).data.id
    }

    public func assetLibraryImages(appID: String) async throws -> [LibraryAsset] {
        let id = try await assetLibraryID(appID: appID)
        return try await assetPages(url("/v1/appAssetLibraries/\(id)/images", ["limit": "200"]))
            .flatMap(\.data)
            .map { resource in
                let attributes = resource.attributes
                return LibraryAsset(
                    id: resource.id,
                    name: attributes?.referenceName ?? attributes?.fileName ?? resource.id,
                    state: attributes?.state ?? "",
                    size: resource.size,
                    templateURL: attributes?.imageAsset?.templateUrl
                )
            }
    }

    /// Sends Asset Library images to App Review, without an app version. They are
    /// reviewed with the latest version of `platform`. The caller must have asked the user.
    public func submitAssetLibraryImagesForReview(appID: String, platform: AppStorePlatform, imageIDs: [String]) async throws {
        guard !imageIDs.isEmpty else { return }
        let drafts = try await assetPages(url("/v1/reviewSubmissions", [
            "filter[app]": appID, "filter[platform]": platform.rawValue, "filter[state]": "READY_FOR_REVIEW"
        ])).flatMap(\.data)

        let submission: String
        if let draft = drafts.first {
            // Submitting a draft sends everything in it, so only an empty one is used.
            let items = try await assetPages(url("/v1/reviewSubmissions/\(draft.id)/items")).flatMap(\.data)
            guard items.isEmpty else {
                throw AppStoreConnectError.server(status: 409, message: "App Store Connect already has a draft submission for \(platform.title) with other items in it. Submitting from here would send those to review too. Submit or clear that draft in App Store Connect first.")
            }
            submission = draft.id
        } else {
            let body: [String: Any] = ["data": [
                "type": "reviewSubmissions",
                "attributes": ["platform": platform.rawValue],
                "relationships": ["app": ["data": ["type": "apps", "id": appID]]]
            ]]
            let response = try await data(url("/v1/reviewSubmissions"), method: "POST", body: try JSONSerialization.data(withJSONObject: body), accepted: [201])
            submission = try JSONDecoder().decode(AssetDocument.self, from: response).data.id
        }

        var added: [String] = []
        do {
            for image in imageIDs {
                let body: [String: Any] = ["data": [
                    "type": "reviewSubmissionItems",
                    "relationships": [
                        "reviewSubmission": ["data": ["type": "reviewSubmissions", "id": submission]],
                        "appAssetLibraryImage": ["data": ["type": "appAssetLibraryImages", "id": image]]
                    ]
                ]]
                let response = try await data(url("/v1/reviewSubmissionItems"), method: "POST", body: try JSONSerialization.data(withJSONObject: body), accepted: [201])
                added.append(try JSONDecoder().decode(AssetDocument.self, from: response).data.id)
            }
            let body: [String: Any] = ["data": ["type": "reviewSubmissions", "id": submission, "attributes": ["submitted": true]]]
            _ = try await data(url("/v1/reviewSubmissions/\(submission)"), method: "PATCH", body: try JSONSerialization.data(withJSONObject: body))
        } catch {
            // Leave the draft empty, so nothing half-finished is submitted later.
            for item in added {
                _ = try? await data(url("/v1/reviewSubmissionItems/\(item)"), method: "DELETE", accepted: [204])
            }
            throw error
        }
    }

    /// Reserves, transfers and commits one image in the app's Asset Library. Returns the
    /// state App Store Connect reported last. The caller must have asked the user.
    public func uploadAssetLibraryImage(
        appID: String,
        fileName: String,
        contents: Data,
        isScreenshot: Bool,
        pollInterval: Duration = .seconds(2)
    ) async throws -> String {
        let library = try await assetLibraryID(appID: appID)
        let body: [String: Any] = ["data": [
            "type": "appAssetLibraryImages",
            "attributes": [
                "fileName": fileName,
                "fileSize": contents.count,
                "category": isScreenshot ? "APP_SCREENSHOTS_AND_PREVIEWS" : "CREATIVE_ASSETS",
                "referenceName": (fileName as NSString).deletingPathExtension
            ],
            "relationships": ["assetLibrary": ["data": ["type": "appAssetLibraries", "id": library]]]
        ]]
        let response = try await data(url("/v1/appAssetLibraryImages"), method: "POST", body: try JSONSerialization.data(withJSONObject: body), accepted: [201])
        let reserved = try JSONDecoder().decode(AssetDocument.self, from: response).data
        let imageURL = url("/v1/appAssetLibraryImages/\(reserved.id)")

        do {
            guard let operations = reserved.attributes?.uploadOperations, !operations.isEmpty else { throw AppStoreConnectError.invalidResponse }
            for operation in operations {
                guard let target = URL(string: operation.url), target.scheme == "https",
                      operation.offset >= 0, operation.length >= 0, operation.offset + operation.length <= contents.count else {
                    throw AppStoreConnectError.invalidResponse
                }
                // Upload addresses are signed already and must not receive the API token.
                var request = URLRequest(url: target)
                request.httpMethod = operation.method
                for header in operation.requestHeaders ?? [] { request.setValue(header.value, forHTTPHeaderField: header.name) }
                request.httpBody = contents.subdata(in: operation.offset..<operation.offset + operation.length)
                let (_, status) = try await transport.send(request)
                guard 200..<300 ~= status else { throw AppStoreConnectError.server(status: status, message: "The file could not be transferred.") }
            }
            let commit: [String: Any] = ["data": ["type": "appAssetLibraryImages", "id": reserved.id, "attributes": ["uploaded": true]]]
            _ = try await data(imageURL, method: "PATCH", body: try JSONSerialization.data(withJSONObject: commit))
        } catch {
            // Don't leave an empty entry in the user's library.
            _ = try? await data(imageURL, method: "DELETE", accepted: [204])
            throw error
        }

        var state = "UPLOAD_COMPLETE"
        for _ in 0..<15 {
            try await Task.sleep(for: pollInterval)
            // The file is committed; a failing status read is not a failed upload.
            guard let response = try? await data(imageURL),
                  let current = try? JSONDecoder().decode(AssetDocument.self, from: response).data.attributes?.state else { continue }
            state = current
            if state == "FAILED" {
                throw AppStoreConnectError.server(status: 422, message: "App Store Connect could not process the image.")
            }
            if state != "UPLOAD_COMPLETE" && state != "AWAITING_UPLOAD" { break }
        }
        return state
    }
}
