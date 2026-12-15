import XCTest
@testable import LaunchRouting

final class MacLaunchTests: XCTestCase {
    private var suite = ""
    private var launch = MacLaunch()

    override func setUp() {
        suite = "MacLaunchTests.\(UUID().uuidString)"
        launch = MacLaunch(defaults: UserDefaults(suiteName: suite)!)
    }

    override func tearDown() {
        launch.defaults.removePersistentDomain(forName: suite)
    }

    func testFreshInstallOpensOnlyTheWelcomeWindow() {
        launch.prepare(storedKeys: [])
        XCTAssertTrue(launch.opensAtLaunch(.welcome))
        XCTAssertFalse(launch.opensAtLaunch(.main))
    }

    func testFullAppChoiceWaitsForCompletionBeforeOpeningTheMainWindow() {
        launch.prepare(storedKeys: [])
        launch.choice = .fullApp
        XCTAssertFalse(launch.opensAtLaunch(.main))
        XCTAssertEqual(launch.completeSetup(), .main)
        XCTAssertTrue(launch.opensAtLaunch(.main))
        XCTAssertFalse(launch.opensAtLaunch(.welcome))
    }

    func testMenuBarFirstCompletesWithoutAWindow() {
        launch.prepare(storedKeys: [])
        XCTAssertNil(launch.completeSetup())
        XCTAssertFalse(launch.opensAtLaunch(.welcome))
        XCTAssertFalse(launch.opensAtLaunch(.main))
        XCTAssertEqual(launch.defaults.string(forKey: MacLaunch.choiceKey), "menuBarFirst")
    }

    func testAnUnfinishedGuideReturnsEvenAfterTheAppWrotePreferences() {
        launch.prepare(storedKeys: [])
        launch.prepare(storedKeys: ["menuPanelWidth", "NSStatusItem Preferred Position Item-0"])
        XCTAssertTrue(launch.opensAtLaunch(.welcome))
    }

    func testExistingInstallsKeepTheirBehavior() {
        for key in ["recentRepositoriesV2", "menuPanelWidth", "branches.onboarding.completed", "NSStatusItem Preferred Position Item-0"] {
            launch.defaults.removeObject(forKey: MacLaunch.setupCompletedKey)
            launch.prepare(storedKeys: [key])
            XCTAssertFalse(launch.opensAtLaunch(.welcome), key)
            XCTAssertFalse(launch.opensAtLaunch(.main), key)
        }
    }

    func testASavedChoiceSurvivesMigration() {
        launch.choice = .fullApp
        launch.prepare(storedKeys: [MacLaunch.choiceKey])
        XCTAssertTrue(launch.opensAtLaunch(.main))
    }

    func testUnknownChoiceFallsBackToMenuBarFirst() {
        launch.defaults.set("somethingElse", forKey: MacLaunch.choiceKey)
        XCTAssertEqual(launch.choice, .menuBarFirst)
    }

    func testReopenRouting() {
        launch.prepare(storedKeys: [])
        XCTAssertEqual(launch.windowToReopen(hasVisibleWindows: false), .welcome)
        XCTAssertNil(launch.windowToReopen(hasVisibleWindows: true))
        _ = launch.completeSetup()
        XCTAssertEqual(launch.windowToReopen(hasVisibleWindows: false), .main)
        XCTAssertEqual(launch.choice, .menuBarFirst, "Reopening must not change the startup choice")
    }

    func testRevisitingTheGuideOpensNothingAndKeepsTheChoice() {
        launch.prepare(storedKeys: ["menuPanelWidth"])
        launch.choice = .fullApp
        XCTAssertNil(launch.completeSetup())
        XCTAssertEqual(launch.choice, .fullApp)
    }
}
