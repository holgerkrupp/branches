import SwiftUI

/// Shared first-use guidance. Credentials are collected only by the existing
/// validated settings controls and never become part of this view's state.
struct BranchesOnboardingView: View {
    let releases: ReleaseStore
    let onFinished: () -> Void
    let onGitConnected: () async -> Void
    let onAppStoreConnected: () async -> Void
    #if os(macOS)
    let onOpenBranches: () -> Void
    #endif

    @State private var page = 0
    #if os(macOS)
    @AppStorage(AppPreferences.macLaunchChoiceKey) private var launchChoiceRaw = ""
    #endif

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Label("Branches", systemImage: "arrow.triangle.branch")
                        .font(.largeTitle.weight(.bold))
                    Group {
                        switch page {
                        case 0: welcome
                        case 1: github
                        case 2: appStore
                        default: ready
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                }
                .padding(32)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            HStack {
                if page > 0 { Button("Back") { page -= 1 } }
                Spacer()
                Button(page == 3 ? "Get Started" : page == 0 ? "Continue" : "Skip / Continue") {
                    if page == 3 { AppPreferences.onboardingCompleted = true; onFinished() }
                    else { page += 1 }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .interactiveDismissDisabled()
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("See the work behind your releases.").font(.title2.weight(.semibold))
            Text("Branches brings repository and branch management, change review, work tracking, and App Store release planning into one focused workspace. Local repositories and local Git actions are available on Mac; iPhone and iPad provide the connected, read-and-review experience.")
                .foregroundStyle(.secondary)
            #if os(macOS)
            Picker("When Branches starts", selection: Binding(get: { launchChoiceRaw }, set: { launchChoiceRaw = $0 })) {
                Text("Menu bar first").tag(MacLaunchChoice.menuBarFirst.rawValue)
                Text("Open the full app").tag(MacLaunchChoice.fullApp.rawValue)
            }
            .pickerStyle(.radioGroup)
            Text("You can open the main window later from the Branches menu bar extra. The menu bar extra stays available with either choice.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Open Branches", action: onOpenBranches)
                .buttonStyle(.bordered)
            #endif
        }
    }

    private var github: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect GitHub").font(.title2.weight(.semibold))
            Text("Connect to browse repositories and branches, review changes, track issues, and use Branches’ GitHub actions. You can connect later in Settings.").foregroundStyle(.secondary)
            GitAccountsSettingsView(releases: releases, onSignedIn: onGitConnected)
        }
    }

    private var appStore: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect App Store Connect").font(.title2.weight(.semibold))
            Text("An App Store Connect connection lets Branches show your app listings, versions, localizations, builds, reviews, sales, and release readiness. You can connect later in Settings.").foregroundStyle(.secondary)
            AppStoreConnectSettingsView(releases: releases, onSaved: onAppStoreConnected)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ready to go").font(.title2.weight(.semibold))
            Label(releases.signedInHosts.isEmpty ? "GitHub is not connected" : "GitHub is connected", systemImage: releases.signedInHosts.isEmpty ? "circle" : "checkmark.circle.fill")
            Label(releases.hasAppStoreCredentials ? "App Store Connect is connected" : "App Store Connect is not connected", systemImage: releases.hasAppStoreCredentials ? "checkmark.circle.fill" : "circle")
            Text("You can change either connection later in Settings.").foregroundStyle(.secondary)
        }
    }
}
