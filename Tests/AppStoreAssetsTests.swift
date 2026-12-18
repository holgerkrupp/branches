import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ReleaseServices

private final class AssetTransport: HTTPTransport, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let respond: @Sendable (URLRequest) -> (String, Int)

    init(_ respond: @escaping @Sendable (URLRequest) -> (String, Int)) { self.respond = respond }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { recorded.append(request) }
        let (body, status) = respond(request)
        return (Data(body.utf8), status)
    }
}

final class AppStoreAssetsTests: XCTestCase {
    private func client(_ transport: AssetTransport) -> AppStoreConnectClient {
        let key = P256.Signing.PrivateKey().pemRepresentation
        return AppStoreConnectClient(credentials: .init(issuerID: "issuer", keyID: "key", privateKey: key), transport: transport)
    }

    func testSizesFillTheirRequirement() {
        XCTAssertTrue(StoreAssetKind.iPhone.accepts(PixelSize(2868, 1320)))
        XCTAssertFalse(StoreAssetKind.iPhone.accepts(PixelSize(1179, 2556)))
        XCTAssertTrue(StoreAssetKind.iPad.accepts(PixelSize(2048, 2732)))
        XCTAssertFalse(StoreAssetKind.mac.accepts(PixelSize(1800, 2880)))
        XCTAssertTrue(StoreAssetKind.search.accepts(PixelSize(1920, 1280)))
        XCTAssertFalse(StoreAssetKind.search.accepts(PixelSize(1800, 1200)))
    }

    func testPlacementsFillBySizeOrGroup() {
        XCTAssertTrue(PlacedAsset(placementType: "APP_SCREENSHOT", group: "MAC_PROFILE").fills(.mac))
        XCTAssertTrue(PlacedAsset(placementType: "APP_SCREENSHOT", group: "APP_IPAD_PRO_3GEN_129").fills(.iPad))
        XCTAssertFalse(PlacedAsset(placementType: "APP_SCREENSHOT", group: "IPHONE_DYNAMIC_ISLAND_MEDIUM_PROFILE").fills(.iPhone))
        XCTAssertFalse(PlacedAsset(placementType: "IMESSAGE_APP_SCREENSHOT", group: "", size: PixelSize(1290, 2796)).fills(.iPhone))
        XCTAssertTrue(PlacedAsset(placementType: "PRODUCT_PAGE_HEADER_ASSET", group: "").fills(.header))
        XCTAssertFalse(PlacedAsset(placementType: "PRODUCT_PAGE_HEADER_ASSET", group: "").fills(.search))
    }

    func testMissingLanguagesIgnoreRegionsButNotChineseScripts() {
        let missing = StoreLanguages.missing(project: ["en", "de", "fr", "zh-Hans", "zh-Hant", "Base"], store: ["en-US", "de-DE", "zh-Hans"])
        XCTAssertEqual(missing, ["fr", "zh-Hant"])
    }

    func testXcodeTraits() {
        let traits = XcodeAppTraits(projectFiles: ["""
        knownRegions = (
            en,
            Base,
            "pt-BR",
        );
        TARGETED_DEVICE_FAMILY = "1,2";
        """])
        XCTAssertEqual(traits.languages, ["en", "pt-BR"])
        XCTAssertEqual(traits.runsOnIPad, true)
        XCTAssertEqual(XcodeAppTraits(projectFiles: ["TARGETED_DEVICE_FAMILY = 1;"]).runsOnIPad, false)
        XCTAssertNil(XcodeAppTraits(projectFiles: []).runsOnIPad)
    }

    func testReadsPlacementsWithTheirImages() async throws {
        let transport = AssetTransport { _ in ("""
        {"data":[
          {"type":"appAssetLibraryPlacements","id":"p1","attributes":{"placementType":"APP_SCREENSHOT","placementGroup":"X"},
           "relationships":{"image":{"data":{"type":"appAssetLibraryImages","id":"i1"}}}},
          {"type":"appAssetLibraryPlacements","id":"p2","attributes":{"placementType":"APP_STORE_SEARCH_RESULTS_ASSET","placementGroup":"Y"}},
          {"type":"appAssetLibraryPlacements","id":"p3","attributes":{"placementType":"PRODUCT_PAGE_HEADER_ASSET","state":"FAILED"}}],
         "included":[{"type":"appAssetLibraryImages","id":"i1","attributes":{"imageAsset":{"width":1290,"height":2796,"templateUrl":"https://example.com/a/{w}x{h}bb.{f}"}}}]}
        """, 200) }
        let placed = try await client(transport).placedAssets(localizationID: "loc")
        XCTAssertEqual(placed, [
            PlacedAsset(placementType: "APP_SCREENSHOT", group: "X", size: PixelSize(1290, 2796), templateURL: "https://example.com/a/{w}x{h}bb.{f}"),
            PlacedAsset(placementType: "APP_STORE_SEARCH_RESULTS_ASSET", group: "Y")
        ])
    }

    func testThumbnailAddressKeepsTheAspectRatio() {
        var asset = PlacedAsset(placementType: "APP_SCREENSHOT", group: "", size: PixelSize(1320, 2868), templateURL: "https://example.com/{w}x{h}bb.{f}")
        XCTAssertEqual(asset.imageURL(maxPixels: 478)?.absoluteString, "https://example.com/220x478bb.png")
        XCTAssertEqual(asset.imageURL(maxPixels: 10_000)?.absoluteString, "https://example.com/1320x2868bb.png")
        asset.templateURL = "http://example.com/{w}x{h}.{f}"
        XCTAssertNil(asset.imageURL(maxPixels: 478))
    }

    func testFallsBackToScreenshotSets() async throws {
        let transport = AssetTransport { request in
            if request.url!.path().hasSuffix("/placements") { return (#"{"errors":[]}"#, 404) }
            return ("""
            {"data":[{"type":"appScreenshotSets","id":"s1","attributes":{"screenshotDisplayType":"APP_DESKTOP"},
              "relationships":{"appScreenshots":{"data":[{"type":"appScreenshots","id":"a1"}]}}},
              {"type":"appScreenshotSets","id":"s2","attributes":{"screenshotDisplayType":"APP_IPHONE_67"},
              "relationships":{"appScreenshots":{"data":[]}}}]}
            """, 200)
        }
        let placed = try await client(transport).placedAssets(localizationID: "loc")
        XCTAssertEqual(placed, [PlacedAsset(placementType: "APP_SCREENSHOT", group: "APP_DESKTOP")])
    }

    func testUnreadableLocalizationThrowsInsteadOfLookingEmpty() async {
        let transport = AssetTransport { _ in (#"{"errors":[]}"#, 500) }
        do {
            _ = try await client(transport).placedAssets(localizationID: "loc")
            XCTFail("Expected an error")
        } catch {}
    }

    func testUploadReservesTransfersAndCommits() async throws {
        let transport = AssetTransport { request in
            let path = request.url!.path()
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/v1/apps/42/assetLibrary"): return (#"{"data":{"type":"appAssetLibraries","id":"lib"}}"#, 200)
            case ("POST", "/v1/appAssetLibraryImages"):
                return (#"{"data":{"type":"appAssetLibraryImages","id":"img","attributes":{"state":"AWAITING_UPLOAD","uploadOperations":[{"method":"PUT","url":"https://blob.example/a","length":4,"offset":0,"requestHeaders":[{"name":"Content-Type","value":"image/png"}]},{"method":"PUT","url":"https://blob.example/b","length":2,"offset":4}]}}}"#, 201)
            case ("PUT", _): return ("", 200)
            case ("PATCH", _), ("GET", _): return (#"{"data":{"type":"appAssetLibraryImages","id":"img","attributes":{"state":"PREPARE_FOR_SUBMISSION"}}}"#, 200)
            default: return ("", 500)
            }
        }
        let state = try await client(transport).uploadAssetLibraryImage(appID: "42", fileName: "a.png", contents: Data("abcdef".utf8), isScreenshot: false, pollInterval: .zero)
        XCTAssertEqual(state, "PREPARE_FOR_SUBMISSION")

        let requests = transport.requests
        XCTAssertEqual(requests.map { $0.httpMethod ?? "GET" }, ["GET", "POST", "PUT", "PUT", "PATCH", "GET"])
        XCTAssertTrue(String(decoding: requests[1].httpBody!, as: UTF8.self).contains("CREATIVE_ASSETS"))
        XCTAssertEqual(requests[2].httpBody, Data("abcd".utf8))
        XCTAssertEqual(requests[3].httpBody, Data("ef".utf8))
        // The API token stays with App Store Connect.
        XCTAssertNil(requests[2].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(requests[3].value(forHTTPHeaderField: "Authorization"))
    }

    func testFailedTransferRemovesTheReservation() async {
        let transport = AssetTransport { request in
            switch request.httpMethod ?? "GET" {
            case "GET": return (#"{"data":{"type":"appAssetLibraries","id":"lib"}}"#, 200)
            case "POST": return (#"{"data":{"type":"appAssetLibraryImages","id":"img","attributes":{"uploadOperations":[{"method":"PUT","url":"https://blob.example/a","length":1,"offset":0}]}}}"#, 201)
            case "DELETE": return ("", 204)
            default: return ("", 403)
            }
        }
        do {
            _ = try await client(transport).uploadAssetLibraryImage(appID: "42", fileName: "a.png", contents: Data("a".utf8), isScreenshot: true, pollInterval: .zero)
            XCTFail("Expected an error")
        } catch {}
        XCTAssertEqual(transport.requests.last?.httpMethod, "DELETE")
    }

    private func reviewTransport(draftItems: String?, failsSubmit: Bool = false) -> AssetTransport {
        AssetTransport { request in
            let path = request.url!.path()
            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/v1/reviewSubmissions"):
                return (draftItems == nil ? #"{"data":[]}"# : #"{"data":[{"type":"reviewSubmissions","id":"draft"}]}"#, 200)
            case ("GET", "/v1/reviewSubmissions/draft/items"): return (#"{"data":[\#(draftItems ?? "")]}"#, 200)
            case ("POST", "/v1/reviewSubmissions"): return (#"{"data":{"type":"reviewSubmissions","id":"new"}}"#, 201)
            case ("POST", "/v1/reviewSubmissionItems"): return (#"{"data":{"type":"reviewSubmissionItems","id":"item"}}"#, 201)
            case ("PATCH", _): return failsSubmit ? (#"{"errors":[]}"#, 409) : (#"{}"#, 200)
            case ("DELETE", _): return ("", 204)
            default: return ("", 500)
            }
        }
    }

    func testSubmitsImagesInANewSubmission() async throws {
        let transport = reviewTransport(draftItems: nil)
        try await client(transport).submitAssetLibraryImagesForReview(appID: "42", platform: .iOS, imageIDs: ["a", "b"])
        let writes = transport.requests.filter { $0.httpMethod != "GET" }
        XCTAssertEqual(writes.map { "\($0.httpMethod!) \($0.url!.path())" }, [
            "POST /v1/reviewSubmissions", "POST /v1/reviewSubmissionItems", "POST /v1/reviewSubmissionItems", "PATCH /v1/reviewSubmissions/new"
        ])
        XCTAssertTrue(String(decoding: writes[3].httpBody!, as: UTF8.self).contains(#""submitted":true"#))
    }

    func testDoesNotSubmitADraftThatHoldsOtherItems() async {
        let transport = reviewTransport(draftItems: #"{"type":"reviewSubmissionItems","id":"version"}"#)
        do {
            try await client(transport).submitAssetLibraryImagesForReview(appID: "42", platform: .iOS, imageIDs: ["a"])
            XCTFail("Expected an error")
        } catch {}
        XCTAssertTrue(transport.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    func testFailedSubmissionTakesItsItemsBackOut() async {
        let transport = reviewTransport(draftItems: "", failsSubmit: true)
        do {
            try await client(transport).submitAssetLibraryImagesForReview(appID: "42", platform: .iOS, imageIDs: ["a"])
            XCTFail("Expected an error")
        } catch {}
        XCTAssertFalse(transport.requests.contains { $0.httpMethod == "POST" && $0.url!.path() == "/v1/reviewSubmissions" })
        XCTAssertEqual(transport.requests.last?.httpMethod, "DELETE")
        XCTAssertEqual(transport.requests.last?.url?.path(), "/v1/reviewSubmissionItems/item")
    }

    func testTemplatesAreReadableAtTheRightSize() throws {
        for kind in StoreAssetKind.allCases {
            let data = AssetTemplate.photoshopData(for: kind)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), kind.rawValue)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), kind.rawValue)
            XCTAssertEqual(PixelSize(image.width, image.height), kind.templateSize, kind.rawValue)
        }
    }

    private func png(width: Int, height: Int, alpha: CGFloat?) throws -> Data {
        let info: CGImageAlphaInfo = alpha == nil ? .noneSkipLast : .premultipliedLast
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: alpha ?? 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testUploadFilesAreRecognizedAndChecked() throws {
        let opaque = try AssetUploadFile(fileName: "a.png", contents: png(width: 1280, height: 800, alpha: 1))
        XCTAssertEqual(opaque.kind, .mac)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(opaque.contents as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertNotEqual(properties?[kCGImagePropertyHasAlpha] as? Bool, true)

        XCTAssertFalse(opaque.filledTransparency)

        let seeThrough = try AssetUploadFile(fileName: "b.png", contents: png(width: 1280, height: 800, alpha: 0.5))
        XCTAssertTrue(seeThrough.filledTransparency)
        let flattened = try XCTUnwrap(CGImageSourceCreateWithData(seeThrough.contents as CFData, nil))
        let flatProperties = CGImageSourceCopyPropertiesAtIndex(flattened, 0, nil) as? [CFString: Any]
        XCTAssertNotEqual(flatProperties?[kCGImagePropertyHasAlpha] as? Bool, true)
        XCTAssertThrowsError(try AssetUploadFile(fileName: "c.png", contents: png(width: 1000, height: 1000, alpha: nil)))
        XCTAssertThrowsError(try AssetUploadFile(fileName: "d.png", contents: Data("nope".utf8)))
        XCTAssertNil(try AssetUploadFile(fileName: "e.png", contents: png(width: 750, height: 1334, alpha: nil)).kind)
    }
}
