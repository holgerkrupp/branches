import Foundation
import StoreKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

public struct SubscriptionCatalog: Sendable, Equatable {
    public let appID: String
    public let standaloneMonthlyProductID: String?
    public let standaloneAnnualProductID: String?
    public let bundleProductID: String?
    public let planSettingsURL: URL

    public init(appID: String, standaloneMonthlyProductID: String? = nil, standaloneAnnualProductID: String? = nil, bundleProductID: String? = nil, planSettingsURL: URL? = nil) {
        self.appID = appID
        self.standaloneMonthlyProductID = standaloneMonthlyProductID
        self.standaloneAnnualProductID = standaloneAnnualProductID
        self.bundleProductID = bundleProductID
        self.planSettingsURL = planSettingsURL ?? DeepLink.planSettings(appID: appID)
    }

    public var productIDs: Set<String> { Set([standaloneMonthlyProductID, standaloneAnnualProductID, bundleProductID].compactMap { $0 }) }
}

public enum EntitlementSource: String, Sendable, Equatable { case free, standaloneSubscription, bundleSubscription, legacyPurchase, gracePeriod, pending, unavailable, unknown }

public struct EntitlementSnapshot: Sendable, Equatable {
    public let source: EntitlementSource
    public let productID: String?
    public let expirationDate: Date?
    public let isRevoked: Bool
    public init(source: EntitlementSource, productID: String? = nil, expirationDate: Date? = nil, isRevoked: Bool = false) { self.source = source; self.productID = productID; self.expirationDate = expirationDate; self.isRevoked = isRevoked }
    public var hasProAccess: Bool { [.standaloneSubscription, .bundleSubscription, .legacyPurchase, .gracePeriod].contains(source) && !isRevoked }
    public static let free = EntitlementSnapshot(source: .free)
}

public struct StoreProductInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let displayPrice: String
    public let period: Product.SubscriptionPeriod.Unit?
    public let periodCount: Int?
    public let introductoryOfferEligible: Bool
    public init(id: String, displayName: String, displayPrice: String, period: Product.SubscriptionPeriod.Unit? = nil, periodCount: Int? = nil, introductoryOfferEligible: Bool = false) { self.id = id; self.displayName = displayName; self.displayPrice = displayPrice; self.period = period; self.periodCount = periodCount; self.introductoryOfferEligible = introductoryOfferEligible }
}

public protocol LegacyEntitlementProvider: Sendable {
    func legacyEntitlement() async -> EntitlementSnapshot?
}

public struct NoLegacyEntitlementProvider: LegacyEntitlementProvider {
    public init() {}
    public func legacyEntitlement() async -> EntitlementSnapshot? { nil }
}

/// Reads the signed App Store app transaction. Apps decide which original versions were paid.
public struct AppTransactionLegacyProvider: LegacyEntitlementProvider {
    public let paidOriginalVersions: Set<String>
    public init(paidOriginalVersions: Set<String>) { self.paidOriginalVersions = paidOriginalVersions }
    public func legacyEntitlement() async -> EntitlementSnapshot? {
        guard case .verified(let transaction) = try? await AppTransaction.shared,
              paidOriginalVersions.contains(transaction.originalAppVersion) else { return nil }
        return EntitlementSnapshot(source: .legacyPurchase)
    }
}

public enum PurchaseOutcome: Sendable, Equatable { case purchased, pending, userCancelled }
public enum SubscriptionServiceError: Error, Sendable, Equatable { case unavailable, failed(String) }

public protocol SubscriptionService: Sendable {
    func products(for ids: Set<String>) async throws -> [StoreProductInfo]
    func purchase(productID: String) async throws -> PurchaseOutcome
    func restorePurchases() async throws
    func manageSubscriptions() async throws
    func currentEntitlements(for catalog: SubscriptionCatalog) async -> EntitlementSnapshot
    func transactionUpdates() -> AsyncStream<EntitlementSnapshot>
}

public actor StoreKitSubscriptionService: SubscriptionService {
    private let legacyProvider: any LegacyEntitlementProvider
    private var updatesTask: Task<Void, Never>?
    private var continuation: AsyncStream<EntitlementSnapshot>.Continuation?
    public init(legacyProvider: any LegacyEntitlementProvider = NoLegacyEntitlementProvider()) { self.legacyProvider = legacyProvider }
    deinit { updatesTask?.cancel() }

    public func products(for ids: Set<String>) async throws -> [StoreProductInfo] {
        guard !ids.isEmpty else { return [] }
        let products = try await Product.products(for: ids)
        var result: [StoreProductInfo] = []
        for product in products {
            let subscription = product.subscription
            let eligible = await subscription?.isEligibleForIntroOffer ?? false
            result.append(StoreProductInfo(id: product.id, displayName: product.displayName, displayPrice: product.displayPrice, period: subscription?.subscriptionPeriod.unit, periodCount: subscription?.subscriptionPeriod.value, introductoryOfferEligible: eligible))
        }
        return result
    }

    public func purchase(productID: String) async throws -> PurchaseOutcome {
        guard let product = try await Product.products(for: [productID]).first else { throw SubscriptionServiceError.unavailable }
        switch try await product.purchase() {
        case .success(.verified(let transaction)): await transaction.finish(); return .purchased
        case .success(.unverified): throw SubscriptionServiceError.failed("The App Store could not verify this transaction.")
        case .pending: return .pending
        case .userCancelled: return .userCancelled
        @unknown default: throw SubscriptionServiceError.failed("Unknown purchase result.")
        }
    }

    public func restorePurchases() async throws { try await AppStore.sync() }
    public func manageSubscriptions() async throws {
        #if os(macOS)
        guard let url = URL(string: "macappstore://showAccount") else { throw SubscriptionServiceError.unavailable }
        NSWorkspace.shared.open(url)
        #else
        throw SubscriptionServiceError.unavailable
        #endif
    }

    public func currentEntitlements(for catalog: SubscriptionCatalog) async -> EntitlementSnapshot {
        if let legacy = await legacyProvider.legacyEntitlement(), legacy.hasProAccess { return legacy }
        var best: EntitlementSnapshot?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, catalog.productIDs.contains(transaction.productID) else { continue }
            guard transaction.revocationDate == nil else { continue }
            let source: EntitlementSource = transaction.productID == catalog.bundleProductID ? .bundleSubscription : .standaloneSubscription
            best = EntitlementSnapshot(source: source, productID: transaction.productID, expirationDate: transaction.expirationDate)
        }
        return best ?? .free
    }

    public nonisolated func transactionUpdates() -> AsyncStream<EntitlementSnapshot> {
        AsyncStream { continuation in
            Task {
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await transaction.finish()
                continuation.yield(EntitlementSnapshot(source: .unknown, productID: transaction.productID, expirationDate: transaction.expirationDate, isRevoked: transaction.revocationDate != nil))
            }
            continuation.finish()
            }
        }
    }
}

public struct MockSubscriptionService: SubscriptionService {
    public var productsResult: Result<[StoreProductInfo], SubscriptionServiceError>
    public var entitlement: EntitlementSnapshot
    public var purchaseResults: [String: PurchaseOutcome]
    public init(products: [StoreProductInfo] = [], entitlement: EntitlementSnapshot = .free, purchaseResults: [String: PurchaseOutcome] = [:]) { self.productsResult = .success(products); self.entitlement = entitlement; self.purchaseResults = purchaseResults }
    public func products(for ids: Set<String>) async throws -> [StoreProductInfo] { try productsResult.get().filter { ids.contains($0.id) } }
    public func purchase(productID: String) async throws -> PurchaseOutcome { purchaseResults[productID] ?? .userCancelled }
    public func restorePurchases() async throws {}
    public func manageSubscriptions() async throws {}
    public func currentEntitlements(for catalog: SubscriptionCatalog) async -> EntitlementSnapshot { entitlement }
    public func transactionUpdates() -> AsyncStream<EntitlementSnapshot> { AsyncStream { $0.finish() } }
}

public enum DeepLink {
    public static let scheme = "esa-devtools"
    public static let version = "v1"
    public static func planSettings(appID: String) -> URL { URL(string: "\(scheme)://\(version)/plan/\(appID)")! }
    public static func appID(from url: URL) -> String? { guard url.scheme == scheme, url.host == version, url.pathComponents.count == 3, url.pathComponents[1] == "plan" else { return nil }; return url.pathComponents[2] }
}

public struct PlanView: View {
    public let title: LocalizedStringKey
    public let snapshot: EntitlementSnapshot
    public init(title: LocalizedStringKey, snapshot: EntitlementSnapshot) { self.title = title; self.snapshot = snapshot }
    public var body: some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); Text(snapshot.source == .legacyPurchase ? "Legacy purchase — Pro included" : snapshot.hasProAccess ? "Pro active" : "Free plan").foregroundStyle(.secondary) }.accessibilityElement(children: .combine) }
}
