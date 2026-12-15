import XCTest
@testable import ReleaseServices

final class XcodeProjectScannerTests: XCTestCase {
    func testReadsIdentifiersFromProjectFiles() {
        let project = """
            PRODUCT_BUNDLE_IDENTIFIER = de.example.Moves;
            "PRODUCT_BUNDLE_IDENTIFIER[sdk=iphoneos*]" = "de.example.moves-ios";
            PRODUCT_BUNDLE_IDENTIFIER = "de.example.$(PRODUCT_NAME:rfc1034identifier)";
            """
        XCTAssertEqual(XcodeProjectScanner.identifiers(in: project), ["de.example.Moves", "de.example.moves-ios"])
        XCTAssertEqual(XcodeProjectScanner.identifiers(in: "PRODUCT_BUNDLE_IDENTIFIER = de.example.config // app\n"), ["de.example.config"])
        let plist = "<key>CFBundleIdentifier</key>\n\t<string>de.example.plist</string>"
        XCTAssertEqual(XcodeProjectScanner.identifiers(in: plist), ["de.example.plist"])
    }

    func testPicksProjectFilesAndSkipsDependencies() {
        XCTAssertEqual(
            XcodeProjectScanner.choose(["App/Info.plist", "Pods/Pods.xcodeproj/project.pbxproj", "README.md", "App.xcodeproj/project.pbxproj"]),
            ["App.xcodeproj/project.pbxproj", "App/Info.plist"]
        )
    }

    func testMatchesAppsIgnoringCaseAndUnknownTargets() {
        let apps = [AppStoreApp(id: "1", name: "Moves", bundleID: "de.example.moves")]
        XCTAssertEqual(XcodeProjectScanner.matches(["de.example.Moves", "de.example.MovesTests"], in: apps).map(\.id), ["1"])
        XCTAssertTrue(XcodeProjectScanner.matches(["de.other"], in: apps).isEmpty)
    }
}
