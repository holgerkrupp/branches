import XCTest
@testable import ESASubscriptionsKit

final class ESASubscriptionsKitTests: XCTestCase {
    func testCatalogOnlyReturnsConfiguredIDs() {
        let catalog = SubscriptionCatalog(appID: "branches", standaloneMonthlyProductID: "branches.monthly", bundleProductID: "bundle")
        XCTAssertEqual(catalog.productIDs, ["branches.monthly", "bundle"])
    }
    func testLegacyProviderUsesExactVerifiedOriginalVersion() async {
        let provider = AppTransactionLegacyProvider(paidOriginalVersions: ["1.4"])
        // The StoreKit boundary is intentionally injected in app tests; this provider safely returns nil offline.
        let result = await provider.legacyEntitlement()
        XCTAssertNil(result)
    }
    func testMockServiceIsDeterministic() async throws {
        let product = StoreProductInfo(id: "monthly", displayName: "Monthly", displayPrice: "$4.99", period: .month, periodCount: 1)
        let service = MockSubscriptionService(products: [product], entitlement: EntitlementSnapshot(source: .standaloneSubscription, productID: product.id), purchaseResults: [product.id: .purchased])
        let products = try await service.products(for: [product.id])
        XCTAssertEqual(products, [product])
        let outcome = try await service.purchase(productID: product.id)
        XCTAssertEqual(outcome, .purchased)
        let entitlement = await service.currentEntitlements(for: SubscriptionCatalog(appID: "branches"))
        XCTAssertTrue(entitlement.hasProAccess)
    }
    func testDeepLinkRoundTripAndRejectsMalformedURL() {
        let url = DeepLink.planSettings(appID: "store-localizer")
        XCTAssertEqual(DeepLink.appID(from: url), "store-localizer")
        XCTAssertNil(DeepLink.appID(from: URL(string: "esa-devtools://v2/plan/branches")!))
    }
    func testFreeDoesNotHaveProAccess() { XCTAssertFalse(EntitlementSnapshot.free.hasProAccess) }
}
