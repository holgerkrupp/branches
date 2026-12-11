import SwiftUI

/// Shown in place of content the free version does not include.
struct LockedView: View {
    let reason: PaywallReason
    /// Set only while the user has not chosen their free one yet.
    var chooseTitle: String?
    var onChoose: () -> Void = {}

    @Environment(SubscriptionManager.self) private var subscriptionManager
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(reason.title, systemImage: "lock")
                .font(.headline)
            Text(reason.summary)
                .foregroundStyle(.secondary)
            AdaptiveStack {
                Button("Subscribe…") { subscriptionManager.presentPaywall(reason) }
                    .buttonStyle(.borderedProminent)
                if let chooseTitle {
                    Button(chooseTitle) { isConfirming = true }
                }
            }
        }
        .confirmationDialog("This choice is permanent", isPresented: $isConfirming, titleVisibility: .visible) {
            Button(chooseTitle ?? "Choose", action: onChoose)
        } message: {
            Text("The free version stays with it. Only Pro lets you use others.")
        }
    }
}

extension View {
    func linkReportAlert(_ releases: ReleaseStore) -> some View {
        alert(
            "App Store Links",
            isPresented: Binding(get: { releases.linkReport != nil }, set: { if !$0 { releases.linkReport = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(releases.linkReport ?? "")
        }
    }

    /// Fixes the free repository and app as soon as there is exactly one of each.
    func claimsFreePlan(
        _ subscriptionManager: SubscriptionManager,
        releases: ReleaseStore,
        hosted: [String],
        isLoaded: Bool = true
    ) -> some View {
        let linked = Set(releases.linkedApps.values)
        let state = [hosted.sorted().joined(separator: "\n"), linked.sorted().joined(separator: "\n"),
                     "\(isLoaded && subscriptionManager.hasCheckedEntitlements)"]
        return onChange(of: state, initial: true) {
            if isLoaded { subscriptionManager.claim(hosted: hosted, linkedApps: linked) }
        }
    }
}
