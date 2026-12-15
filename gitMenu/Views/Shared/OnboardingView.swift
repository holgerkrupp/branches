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
    @AppStorage(MacLaunch.choiceKey) private var launchChoice = MacLaunchChoice.menuBarFirst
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
                if page > 0 { Button("Back", systemImage: "chevron.backward") { page -= 1 }.buttonStyle(.bordered) }
                Spacer()
                Button(page == 3 ? "Get Started" : page == 0 ? "Continue" : "Skip / Continue") {
                    if page == 3 {
                        AppPreferences.onboardingCompleted = true
                        onFinished()
                        // The Mac keeps this view when its window closes; start over when revisited.
                        page = 0
                    }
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
            MacLaunchChoicePicker(choice: $launchChoice)
                .pickerStyle(.radioGroup)
            Text("Menu bar first starts Branches without a window. Open the full app also opens the main window. The menu bar extra stays available with either choice, and you can change this later in Settings.")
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
            #if os(macOS)
            Text("To open the main window, click the Branches icon in the menu bar, then the Open Window button at the bottom of the panel.")
                .foregroundStyle(.secondary)
            #endif
        }
    }
}

#if os(macOS)
/// The startup choice, as offered in the welcome guide and in Settings.
struct MacLaunchChoicePicker: View {
    @Binding var choice: MacLaunchChoice

    var body: some View {
        Picker("When Branches starts", selection: $choice) {
            Text("Menu bar first").tag(MacLaunchChoice.menuBarFirst)
            Text("Open the full app").tag(MacLaunchChoice.fullApp)
        }
    }
}
#endif
