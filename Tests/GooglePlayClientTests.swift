import Foundation
import ImageIO
import Security
import XCTest
@testable import ReleaseServices

final class GooglePlayClientTests: XCTestCase {
    private func openssl(_ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// A throwaway key in the PKCS#8 form that Google's key files use.
    private func makeKey() throws -> String {
        try openssl(["genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"])
    }

    private func decode(_ part: Substring) throws -> Data {
        var text = String(part).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return try XCTUnwrap(Data(base64Encoded: text))
    }

    func testAssertionIsSignedWithTheKey() throws {
        let pem = try makeKey()
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".pem")
        try Data(pem.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let publicPEM = try openssl(["pkey", "-in", file.path, "-pubout"])
        let body = publicPEM.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        let spki = try XCTUnwrap(Data(base64Encoded: body))
        // A 2048-bit SubjectPublicKeyInfo has a 24-byte header before the PKCS#1 key.
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        let publicKey = try XCTUnwrap(SecKeyCreateWithData(spki.dropFirst(24) as CFData, attributes as CFDictionary, nil))

        let jwt = try GooglePlayToken.assertion(GooglePlayCredentials(clientEmail: "bot@example.iam.gserviceaccount.com", privateKey: pem))
        let parts = jwt.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        let claims = try XCTUnwrap(JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any])
        XCTAssertEqual(claims["iss"] as? String, "bot@example.iam.gserviceaccount.com")
        XCTAssertEqual(claims["aud"] as? String, "https://oauth2.googleapis.com/token")
        XCTAssertTrue(SecKeyVerifySignature(
            publicKey, .rsaSignatureMessagePKCS1v15SHA256,
            Data("\(parts[0]).\(parts[1])".utf8) as CFData, try decode(parts[2]) as CFData, nil
        ))
    }

    func testKeyFileIgnoresItsTokenAddress() throws {
        let json = #"{"type":"service_account","client_email":"a@b.c","private_key":"k","token_uri":"https://evil.example"}"#
        XCTAssertEqual(try GooglePlayCredentials(keyFile: Data(json.utf8)), GooglePlayCredentials(clientEmail: "a@b.c", privateKey: "k"))
        XCTAssertThrowsError(try GooglePlayCredentials(keyFile: Data(#"{"type":"authorized_user"}"#.utf8)))
    }

    func testBrokenKeyIsRejected() {
        XCTAssertThrowsError(try GooglePlayToken.assertion(GooglePlayCredentials(clientEmail: "a", privateKey: "not a key")))
    }

    private struct Stub: HTTPTransport {
        let status: Int
        let body: String

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/com.example.app/tracks/production/releases")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t")
            return (Data(body.utf8), status)
        }
    }

    private func production(_ body: String, status: Int = 200) async throws -> PlayReleaseStatus {
        let client = GooglePlayClient(credentials: GooglePlayCredentials(clientEmail: "a", privateKey: "b"), transport: Stub(status: status, body: body))
        return try await client.production("com.example.app", token: "t")
    }

    func testLiveAndInReview() async throws {
        let status = try await production(#"""
        {"releases":[
          {"releaseName":"14 (1.4)","activeArtifacts":[{"versionCode":14}],"releaseLifecycleState":"RELEASE_LIFECYCLE_STATE_IN_REVIEW"},
          {"releaseName":"13 (1.3)","activeArtifacts":[{"versionCode":13}],"releaseLifecycleState":"RELEASE_LIFECYCLE_STATE_PUBLISHED"}
        ]}
        """#)
        XCTAssertEqual(status.liveVersion, "1.3")
        XCTAssertEqual(status.nextVersion, "1.4")
        XCTAssertEqual(status.nextStateTitle, "In Review")
    }

    func testOlderRejectedReleaseIsNotTheNextVersion() async throws {
        let status = try await production(#"""
        {"releases":[
          {"releaseName":"Winter update","activeArtifacts":[{"versionCode":13}],"releaseLifecycleState":"RELEASE_LIFECYCLE_STATE_PUBLISHED"},
          {"releaseName":"1.2","activeArtifacts":[{"versionCode":12}],"releaseLifecycleState":"RELEASE_LIFECYCLE_STATE_NOT_APPROVED"}
        ]}
        """#)
        XCTAssertEqual(status.liveVersion, "Winter update")
        XCTAssertNil(status.nextVersion)
    }

    func testNoReleases() async throws {
        let status = try await production("{}")
        XCTAssertNil(status.liveVersion)
        XCTAssertNil(status.nextVersion)
    }

    func testMissingPermission() async {
        do {
            _ = try await production(#"{"error":{"message":"The caller does not have permission"}}"#, status: 403)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? GooglePlayError, .forbidden("The caller does not have permission"))
        }
    }

    func testPackageNames() {
        XCTAssertTrue(GooglePlayClient.isPackageName("de.example.my_app2"))
        XCTAssertFalse(GooglePlayClient.isPackageName("de.example/../edits"))
        XCTAssertFalse(GooglePlayClient.isPackageName("noDots"))
    }

    private final class EditRecorder: HTTPTransport, @unchecked Sendable {
        // Only touched from the one test task, one request at a time.
        var calls: [String] = []

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let path = request.url!.path().replacingOccurrences(of: "/androidpublisher/v3/applications/com.example.app/edits", with: "")
            calls.append("\(request.httpMethod!) \(path)")
            switch (request.httpMethod!, path) {
            case ("POST", ""): return (Data(#"{"id":"e1"}"#.utf8), 200)
            case ("GET", "/e1/listings"): return (Data(#"{"listings":[{"language":"en-US"}]}"#.utf8), 200)
            case ("GET", "/e1/listings/en-US/icon"): return (Data(#"{"images":[{"id":"i","url":"https://x.test/a"}]}"#.utf8), 200)
            case ("GET", "/e1/listings/en-US/phoneScreenshots"): return (Data(#"{"images":[{"id":"p","url":"https://x.test/p"}]}"#.utf8), 200)
            case ("GET", _): return (Data("{}".utf8), 200)
            default: return (Data(), 204)
            }
        }
    }

    func testListingAssetsReadsAndDiscardsItsEdit() async throws {
        let transport = EditRecorder()
        let client = GooglePlayClient(credentials: GooglePlayCredentials(clientEmail: "a", privateKey: "b"), transport: transport)
        let listings = try await client.listingAssets("com.example.app", token: "t")
        XCTAssertEqual(listings.first?.count(.icon), 1)
        XCTAssertEqual(listings.first?.missing, [.featureGraphic, .phoneScreenshots])
        XCTAssertEqual(transport.calls.last, "DELETE /e1")
        XCTAssertFalse(transport.calls.contains { $0.hasPrefix("PUT") || $0.hasSuffix("commit") })
    }

    func testUploadCommitsOnceAndFailureDiscardsTheEdit() async throws {
        let png = Data([0x89]) // contents are never decoded by the client
        let file = try XCTUnwrap(makeFile(png))
        let ok = UploadRecorder(failUpload: false)
        let client = GooglePlayClient(credentials: GooglePlayCredentials(clientEmail: "a", privateKey: "b"), transport: ok)
        try await client.uploadListingImages("com.example.app", token: "t", language: "en-US", type: .featureGraphic, files: [file], replacing: true)
        XCTAssertEqual(ok.calls.map { $0.replacing("/androidpublisher/v3/applications/com.example.app/edits", with: "") }, [
            "POST ", "DELETE /e1/listings/en-US/featureGraphic", "POST /e1/listings/en-US/featureGraphic", "POST /e1:commit"
        ])

        let bad = UploadRecorder(failUpload: true)
        let failing = GooglePlayClient(credentials: GooglePlayCredentials(clientEmail: "a", privateKey: "b"), transport: bad)
        do {
            try await failing.uploadListingImages("com.example.app", token: "t", language: "en-US", type: .featureGraphic, files: [file], replacing: false)
            XCTFail("Expected an error")
        } catch {}
        XCTAssertFalse(bad.calls.contains { $0.hasSuffix(":commit") })
        XCTAssertTrue(bad.calls.last?.hasPrefix("DELETE") == true)
    }

    private func makeFile(_ data: Data) -> PlayUploadFile? {
        // A real 1024 x 500 PNG, so that the size rule is checked too.
        guard let context = CGContext(data: nil, width: 1024, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return try? PlayUploadFile(fileName: "f.png", contents: output as Data, type: .featureGraphic)
    }

    func testPlayFilesAreCheckedBySize() throws {
        let small = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, small, nil)
        CGImageDestinationFinalize(destination)
        XCTAssertThrowsError(try PlayUploadFile(fileName: "s.png", contents: output as Data, type: .phoneScreenshots))
        XCTAssertThrowsError(try PlayUploadFile(fileName: "s.png", contents: output as Data, type: .icon))
    }

    private final class UploadRecorder: HTTPTransport, @unchecked Sendable {
        // Only touched from the one test task, one request at a time.
        var calls: [String] = []
        let failUpload: Bool
        init(failUpload: Bool) { self.failUpload = failUpload }

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let path = request.url!.path().replacingOccurrences(of: "/upload", with: "")
            calls.append("\(request.httpMethod!) \(path)")
            if request.httpMethod == "POST", path.hasSuffix("/edits") { return (Data(#"{"id":"e1"}"#.utf8), 200) }
            if failUpload, request.url!.path().hasPrefix("/upload") { return (Data("{}".utf8), 500) }
            return (Data("{}".utf8), 200)
        }
    }
}
