import Foundation
import Observation
import StoreKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Why the subscription is offered.
enum PaywallReason: String {
    case repositories
    case apps

    var title: String {
        switch self {
        case .repositories: "Use More Hosted Repositories"
        case .apps: "Link More App Store Apps"
        }
    }

    var summary: String {
        switch self {
        case .repositories: "The free version includes one repository added from a URL or a Git account."
        case .apps: "The free version includes the release status, sales and reviews of one linked App Store app."
        }
    }
}

enum BranchesEntitlement: Equatable, Sendable {
    case free
    case legacyPurchase
    case standaloneSubscription
    case bundleSubscription
    case gracePeriod
    case pending
    case unavailable
    case unknown
}

struct LegacyAcquisition: Sendable, Equatable {
    let originalAppVersion: String
    let originalPlatformIsMacOS: Bool
    let isProduction: Bool
}

@MainActor
protocol LegacyAcquisitionProviding: Sendable {
    func acquisition() async -> LegacyAcquisition?
}

struct AppTransactionAcquisitionProvider: LegacyAcquisitionProviding {
    func acquisition() async -> LegacyAcquisition? {
        guard case .verified(let transaction) = try? await AppTransaction.shared else { return nil }
        return LegacyAcquisition(
            originalAppVersion: transaction.originalAppVersion,
            originalPlatformIsMacOS: transaction.originalPlatform == .macOS,
            isProduction: transaction.environment == .production
        )
    }
}

@MainActor
@Observable
final class SubscriptionManager {
    static let remoteSubscriptionProductIDs = [
        "de.holgerkrupp.gitMenu.remote.monthly",
        "de.holgerkrupp.gitMenu.remote.yearly"
    ]
    /// Bundle IDs are supplied by the shared catalog when the bundle product is
    /// configured. An empty default is intentional: metadata is not entitlement proof.
    static let developerBundleProductIDs: Set<String> = []

    private enum StorageKey {
        /// Keychain accounts, so the choice outlasts reinstalling the app.
        static let freeRepository = "free-plan-repository"
        static let freeApp = "free-plan-app"
    }

    private let userDefaults: UserDefaults
    private let secrets: any SecretStore
    private let legacyProvider: any LegacyAcquisitionProviding
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var pendingUnlockAction: (@MainActor () -> Void)?

    private(set) var products: [Product] = []
    /// Products whose introductory offer this Apple Account may still use.
    private(set) var introEligible: Set<String> = []
    private(set) var hasActiveSubscription = false
    /// Paid for the app before it had a subscription.
    private(set) var entitlement: BranchesEntitlement = .unknown
    private(set) var isLoadingProducts = false
    private(set) var isProcessingPurchase = false
    private(set) var freeRepositoryKey: String?
    private(set) var freeAppID: String?
    /// Until the App Store has answered, nothing is fixed for good.
    private(set) var hasCheckedEntitlements = false
    var isPaywallPresented = false
    var paywallReason: PaywallReason?
    var purchaseErrorMessage: String?

    init(userDefaults: UserDefaults = .standard, secrets: any SecretStore = KeychainStore(), legacyProvider: (any LegacyAcquisitionProviding)? = nil) {
        self.userDefaults = userDefaults
        self.secrets = secrets
        self.legacyProvider = legacyProvider ?? AppTransactionAcquisitionProvider()
        freeRepositoryKey = secrets.read(StorageKey.freeRepository)
        freeAppID = secrets.read(StorageKey.freeApp)
    }

    /// Set by the "gitMenu Unlocked" scheme, never by the one used for the App Store.
    #if UNLOCKED
    private static let isUnlockedBuild = true
    #else
    private static let isUnlockedBuild = false
    #endif

    /// No limits apply.
    var isUnlimited: Bool {
        Self.isUnlockedBuild || entitlement == .legacyPurchase || hasActiveSubscription || entitlement == .standaloneSubscription || entitlement == .bundleSubscription || entitlement == .gracePeriod
    }

    var accessDescription: String {
        if Self.isUnlockedBuild {
            return "This is an unlocked build. No subscription is needed."
        }
        if entitlement == .legacyPurchase {
            return "You bought Branches before it had a subscription. Everything is unlocked."
        }
        if hasActiveSubscription {
            return "Branches Pro is active."
        }
        return "Free version: all local folders, one hosted repository and one App Store app."
    }

    // MARK: - Limits

    func canAddRepository(_ key: String?, existing: [String]) -> Bool {
        isUnlimited || FreePlan.canAdd(key, to: existing, chosen: freeRepositoryKey)
    }

    func isRepositoryLocked(_ key: String, existing: [String]) -> Bool {
        !isUnlimited && FreePlan.allowed(existing, chosen: freeRepositoryKey) != key
    }

    func canLinkApp(_ repositoryKey: String, appID: String?, linked: [String: String]) -> Bool {
        isUnlimited || FreePlan.canLink(repositoryKey, appID: appID, linked: linked, chosen: freeAppID)
    }

    /// An app without a link is locked in the free version, unless it is the free one.
    func isAppLocked(_ appID: String, linked: [String: String]) -> Bool {
        !isUnlimited && FreePlan.allowed(Set(linked.values), chosen: freeAppID) != appID
    }

    /// Linking without being asked never decides which app is the free one.
    func allowsAutomaticLink(_ repositoryKey: String, appID: String, linked: [String: String]) -> Bool {
        isUnlimited || freeAppID == appID && FreePlan.canLink(repositoryKey, appID: appID, linked: linked, chosen: freeAppID)
    }

    /// Only the first choice counts.
    func claimRepository(_ key: String) {
        guard !isUnlimited, freeRepositoryKey == nil else { return }
        freeRepositoryKey = key
        try? secrets.write(key, to: StorageKey.freeRepository)
    }

    func claimApp(_ appID: String) {
        guard !isUnlimited, freeAppID == nil else { return }
        freeAppID = appID
        try? secrets.write(appID, to: StorageKey.freeApp)
    }

    /// A free user's only hosted repository and only linked app are their free ones.
    func claim(hosted: [String], linkedApps: Set<String>) {
        guard hasCheckedEntitlements else { return }
        if hosted.count == 1 { claimRepository(hosted[0]) }
        if linkedApps.count == 1, let appID = linkedApps.first { claimApp(appID) }
    }

    // MARK: - Paywall

    func presentPaywall(_ reason: PaywallReason, onUnlock: (@MainActor () -> Void)? = nil) {
        paywallReason = reason
        pendingUnlockAction = onUnlock
        purchaseErrorMessage = nil
        isPaywallPresented = true
    }

    func dismissPaywall() {
        isPaywallPresented = false
        paywallReason = nil
        pendingUnlockAction = nil
        purchaseErrorMessage = nil
    }

    // MARK: - Store

    func start() {
        guard updatesTask == nil else { return }

        updatesTask = Task { [weak self] in
            guard let self else { return }

            await refreshEntitlements()
            await checkOriginalPurchase(refresh: false)
            hasCheckedEntitlements = true
            await refreshProducts()

            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else {
                    continue
                }

                await transaction.finish()
                await refreshEntitlements()
            }
        }
    }

    func refreshProducts() async {
        isLoadingProducts = true
        defer { isLoadingProducts = false }

        do {
            let loadedProducts = try await Product.products(for: Self.remoteSubscriptionProductIDs)
            products = loadedProducts.sorted { $0.price < $1.price }
            var eligible: Set<String> = []
            for product in products where await product.subscription?.isEligibleForIntroOffer == true {
                eligible.insert(product.id)
            }
            introEligible = eligible
        } catch {
            // The paywall already says that the subscription is not available.
            products = []
        }
    }

    func purchase(_ product: Product) async {
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    purchaseErrorMessage = "The App Store could not verify the purchase."
                    return
                }

                await transaction.finish()
                await refreshEntitlements()

                if isUnlimited {
                    completeUnlockFlow()
                }
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            purchaseErrorMessage = error.localizedDescription
        }
    }

    func restorePurchases() async {
        isProcessingPurchase = true
        defer { isProcessingPurchase = false }

        do {
            try await AppStore.sync()
            await refreshEntitlements()
            await checkOriginalPurchase(refresh: true)

            if isUnlimited {
                completeUnlockFlow()
            } else {
                purchaseErrorMessage = "No earlier purchase was found for this Apple Account."
            }
        } catch {
            purchaseErrorMessage = error.localizedDescription
        }
    }

    func openManageSubscriptions() {
        guard let url = URL(string: "https://apps.apple.com/account/subscriptions") else {
            return
        }

        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// The App Store remembers the first version an account downloaded.
    private func checkOriginalPurchase(refresh: Bool) async {
        // Refresh is deliberately only requested by Restore Purchases. A failed,
        // unavailable, or unverified response never grants legacy access.
        if refresh { _ = try? await AppTransaction.refresh() }
        guard let acquisition = await legacyProvider.acquisition(),
              FreePlan.boughtOneTimeVersion(
                originalVersion: acquisition.originalAppVersion,
                boughtOnMac: acquisition.originalPlatformIsMacOS,
                isProduction: acquisition.isProduction
              ) else { return }
        entitlement = .legacyPurchase
    }

    private func completeUnlockFlow() {
        let action = pendingUnlockAction
        isPaywallPresented = false
        paywallReason = nil
        pendingUnlockAction = nil
        purchaseErrorMessage = nil

        guard let action else {
            return
        }

        // Let the sheet dismiss before continuing.
        Task { @MainActor in
            await Task.yield()
            action()
        }
    }

    private func refreshEntitlements() async {
        var activeSubscription = false
        var bundleSubscription = false
        var grace = false
        var pending = false

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else {
                continue
            }

            guard Self.remoteSubscriptionProductIDs.contains(transaction.productID) || Self.developerBundleProductIDs.contains(transaction.productID) else {
                continue
            }

            if transaction.revocationDate != nil {
                continue
            }

            if let expirationDate = transaction.expirationDate, expirationDate <= Date() {
                continue
            }

            if Self.developerBundleProductIDs.contains(transaction.productID) { bundleSubscription = true }
            else { activeSubscription = true }
        }

        hasActiveSubscription = activeSubscription
        if entitlement != .legacyPurchase {
            entitlement = bundleSubscription ? .bundleSubscription : activeSubscription ? .standaloneSubscription : grace ? .gracePeriod : pending ? .pending : .free
        }
    }
}
