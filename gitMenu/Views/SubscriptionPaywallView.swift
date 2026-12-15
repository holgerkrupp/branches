import StoreKit
import SwiftUI

/// Laid out like the paywalls of the sibling apps, with what a subscription has to show.
struct SubscriptionPaywallView: View {
    @Bindable var subscriptionManager: SubscriptionManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .symbolRenderingMode(.hierarchical)
                    .padding(.top, 28)

                Text("Unlock Branches Pro")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 340)

                VStack(alignment: .leading, spacing: 10) {
                    feature(
                        "infinity", "Unlimited hosted repositories",
                        "From GitHub, GitLab, Codeberg, your own server or any Git URL.")
                    feature(
                        "app.badge", "Every App Store app",
                        "Release status, unshipped commits, sales and reviews.")
                    feature(
                        "checkmark.icloud", "Available on your devices",
                        "Restore Pro with the same Apple Account.")
                    feature(
                        "arrow.triangle.2.circlepath", "Cancel anytime",
                        "Manage the subscription in your App Store account.")
                }
                .frame(maxWidth: 340, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Label("Always free", systemImage: "checkmark.circle")
                        .font(.caption.weight(.medium))
                    Text(alwaysFree)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 340, alignment: .leading)

                if let message = subscriptionManager.purchaseErrorMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }

                VStack(spacing: 8) {
                    purchaseButtons

                    Button("Restore Purchases", systemImage: "arrow.clockwise") {
                        Task { await subscriptionManager.restorePurchases() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(subscriptionManager.isProcessingPurchase)

                    Button("Not Now", role: .cancel) {
                        subscriptionManager.dismissPaywall()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    .padding(.top, 2)
                }

                VStack(spacing: 6) {
                    Text("Subscriptions renew automatically at the price shown until cancelled in your App Store account settings.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Link("Privacy Policy", destination: Self.privacyPolicyURL)
                        Link("Terms of Use (EULA)", destination: Self.termsOfUseURL)
                    }
                }
                .font(.caption2)
                .frame(maxWidth: 340)
                .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        .frame(width: 420)
        .frame(minHeight: 620)
        #else
        .padding(.horizontal, 24)
        .frame(maxWidth: 420)
        #endif
        .task {
            if subscriptionManager.products.isEmpty && !subscriptionManager.isLoadingProducts {
                await subscriptionManager.refreshProducts()
            }
        }
        .onChange(of: subscriptionManager.isUnlimited) { _, unlimited in
            if unlimited { dismiss() }
        }
    }

    private var subtitle: String {
        switch subscriptionManager.paywallReason {
        case .repositories: "Your first hosted repository is free. Add more by unlocking Pro."
        case .apps: "Your first linked App Store app is free. Follow more apps by unlocking Pro."
        case nil: "Use every hosted repository and every App Store app."
        }
    }

    private var alwaysFree: String {
        #if os(macOS)
        "All folders on this Mac, and the first hosted repository and App Store app you choose, remain available without Pro."
        #else
        "The first hosted repository and App Store app you choose remain available without Pro."
        #endif
    }

    @ViewBuilder
    private var purchaseButtons: some View {
        if subscriptionManager.products.isEmpty {
            purchaseButton(subscriptionManager.isLoadingProducts ? "Loading…" : "Subscribe") {}
                .disabled(true)
            if !subscriptionManager.isLoadingProducts {
                Text("The subscription is not available right now. Please try again later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(subscriptionManager.products, id: \.id) { product in
                let offer = subscriptionManager.introEligible.contains(product.id)
                    ? Self.trialDescription(for: product) : nil
                purchaseButton(offer == nil ? "Subscribe for \(Self.priceDescription(for: product))" : "Start Free Trial") {
                    Task { await subscriptionManager.purchase(product) }
                }
                .disabled(subscriptionManager.isProcessingPurchase)
                if let offer {
                    Text("\(offer) Then \(Self.priceDescription(for: product)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }
            }
        }
    }

    private func purchaseButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if subscriptionManager.isProcessingPurchase {
                    ProgressView().controlSize(.small)
                } else {
                    Text(title)
                }
            }
            .frame(maxWidth: 260)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    static let privacyPolicyURL = URL(string: "https://extremelysuccessfulapps.com/privacy.txt")!
    static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// Only what the App Store actually offers for this product.
    private static func trialDescription(for product: Product) -> String? {
        guard let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let count = offer.period.value * offer.periodCount
        let unit: String
        switch offer.period.unit {
        case .day: unit = "day"
        case .week: unit = "week"
        case .month: unit = "month"
        case .year: unit = "year"
        @unknown default: return nil
        }
        return "Free for \(count) \(unit)\(count == 1 ? "" : "s")."
    }

    private static func priceDescription(for product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else {
            return product.displayPrice
        }
        let unit: String
        switch period.unit {
        case .day: unit = period.value == 1 ? "day" : "\(period.value) days"
        case .week: unit = period.value == 1 ? "week" : "\(period.value) weeks"
        case .month: unit = period.value == 1 ? "month" : "\(period.value) months"
        case .year: unit = period.value == 1 ? "year" : "\(period.value) years"
        @unknown default: unit = "period"
        }
        return "\(product.displayPrice) per \(unit)"
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
