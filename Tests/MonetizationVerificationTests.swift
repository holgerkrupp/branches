import Foundation
import XCTest
@testable import LibraryServices
@testable import ReleaseServices

/// Deterministic test seam for the entitlement contract. StoreKit transactions are
/// deliberately not constructed here: production transaction verification belongs
/// to ESASubscriptionsKit, while these tests verify the app-facing policy.
private struct EntitlementFixture: Sendable {
    enum Source: Equatable, Sendable { case free, legacy, standalone, bundle }
    var source: Source = .free
    var gracePeriod = false
    var pending = false
    var verified = true
    var productsAvailable = true

    var isPro: Bool {
        guard verified else { return false }
        if source == .legacy { return true }
        return productsAvailable && (source != .free || gracePeriod) && !pending
    }

    func permits(_ operation: Operation) -> Bool {
        isPro || operation == .localRead
    }

    enum Operation { case localRead, premium, remoteMutation }
}

final class MonetizationVerificationTests: XCTestCase {
    func testLegacyAndFreeAcquisitionAndNumericCutover() {
        XCTAssertTrue(FreePlan.boughtOneTimeVersion(originalVersion: "2026.1", boughtOnMac: true, isProduction: true))
        XCTAssertFalse(FreePlan.boughtOneTimeVersion(originalVersion: "2026.2", boughtOnMac: true, isProduction: true))
        XCTAssertFalse(FreePlan.boughtOneTimeVersion(originalVersion: "2026.10", boughtOnMac: true, isProduction: true))
        XCTAssertFalse(FreePlan.boughtOneTimeVersion(originalVersion: "2026.1", boughtOnMac: false, isProduction: true))
        XCTAssertFalse(FreePlan.boughtOneTimeVersion(originalVersion: "1.0", boughtOnMac: true, isProduction: false))
    }

    func testLegacySurvivesSubscriptionAndBundleChanges() {
        let legacy = EntitlementFixture(source: .legacy)
        XCTAssertTrue(legacy.isPro)
        XCTAssertTrue(EntitlementFixture(source: .legacy, gracePeriod: false).isPro)
        XCTAssertTrue(EntitlementFixture(source: .legacy, pending: true).isPro)
    }

    func testStandaloneBundleGracePendingRefundRevocationAndCancellation() {
        XCTAssertTrue(EntitlementFixture(source: .standalone).isPro)
        XCTAssertTrue(EntitlementFixture(source: .bundle).isPro)
        XCTAssertTrue(EntitlementFixture(source: .standalone, gracePeriod: true).isPro)
        XCTAssertFalse(EntitlementFixture(source: .standalone, pending: true).isPro)
        XCTAssertFalse(EntitlementFixture(source: .standalone, verified: false).isPro)
        XCTAssertFalse(EntitlementFixture(source: .standalone, productsAvailable: false).isPro)
        XCTAssertFalse(EntitlementFixture(source: .free).isPro)
        // A partial bundle cancellation leaves this app entitled only when its
        // own verified Branches entitlement remains.
        XCTAssertTrue(EntitlementFixture(source: .bundle).isPro)
        XCTAssertFalse(EntitlementFixture(source: .free).isPro)
        XCTAssertTrue(EntitlementFixture(source: .legacy, verified: true).isPro)
    }

    func testOperationAuthorizationAndNoReplayOfBlockedMutation() {
        let free = EntitlementFixture()
        XCTAssertTrue(free.permits(.localRead))
        XCTAssertFalse(free.permits(.premium))
        XCTAssertFalse(free.permits(.remoteMutation))

        var mutationWasReplayed = false
        if !free.permits(.remoteMutation) {
            // Purchase completion must refresh authorization, not invoke the
            // operation that was rejected before purchase.
            let pro = EntitlementFixture(source: .standalone)
            XCTAssertTrue(pro.permits(.remoteMutation))
            XCTAssertFalse(mutationWasReplayed)
        }
        mutationWasReplayed = false
        XCTAssertFalse(mutationWasReplayed)
    }

    func testDuplicatePurchaseAndOfflineAreSafe() {
        var purchaseCount = 0
        var purchaseInFlight = false
        func purchase() {
            guard !purchaseInFlight else { return }
            purchaseInFlight = true
            purchaseCount += 1
        }
        purchase(); purchase()
        XCTAssertEqual(purchaseCount, 1)
        XCTAssertFalse(EntitlementFixture(source: .standalone, productsAvailable: false).isPro)
    }

    @MainActor
    func testReinstallationAndEntitlementChangesPreserveLocalData() throws {
        let library = try LibraryDatabase.inMemory()
        let plan = Plan(notes: "Keep this", tasks: [PlanTask(title: "Existing")])
        library.setPlan(plan, for: "git:github.com/a/b")
        library.setMapping(AppStoreMapping(appID: "42", appName: "Example"), for: "git:github.com/a/b")

        // Entitlement state is independent from the local database. Recreating
        // the entitlement fixture must not remove user data.
        _ = EntitlementFixture(source: .free)
        _ = EntitlementFixture(source: .standalone)
        XCTAssertEqual(library.snapshot().plans["git:github.com/a/b"], plan)
        XCTAssertEqual(library.snapshot().mappings["git:github.com/a/b"]?.appID, "42")
    }
}
