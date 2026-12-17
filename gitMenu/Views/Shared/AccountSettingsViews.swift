import SwiftUI
import UniformTypeIdentifiers

/// One section per Git server, all working the same way.
struct GitAccountsSettingsView: View {
    let releases: ReleaseStore
    /// Runs after signing in, to fetch the account's repositories.
    let onSignedIn: () async -> Void

    @State private var kind = GitProviderKind.gitlab
    @State private var address = ""
    @State private var addError: String?

    var body: some View {
        ForEach(releases.hosts) { host in
            GitHostSettingsSection(releases: releases, host: host, onSignedIn: onSignedIn)
        }

        Section {
            Picker("Server Type", selection: $kind) {
                ForEach(GitProviderKind.allCases) { Text($0 == .github ? "GitHub Enterprise" : $0.title).tag($0) }
            }
            TextField("Address", text: $address, prompt: Text("git.example.com"))
                .autocorrectionDisabled()
                .onSubmit(add)
            Button("Add Server", systemImage: "plus.circle", action: add)
                .disabled(address.isEmpty)
            if let addError {
                Label(addError, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("Self-Hosted Server")
        }
    }

    private func add() {
        if releases.addHost(kind: kind, address: address) {
            address = ""
            addError = nil
        } else {
            addError = "Enter the HTTPS address of a server that is not listed yet."
        }
    }
}

/// The token of one server: validated, kept in the Keychain, removable.
private struct GitHostSettingsSection: View {
    let releases: ReleaseStore
    let host: GitHost
    let onSignedIn: () async -> Void

    @State private var token = ""
    @State private var isWorking = false
    @State private var showsHelp = false

    var body: some View {
        Section {
            if let login = releases.login(for: host) {
                HStack {
                    Label(login.isEmpty ? "Signed in" : "Signed in as \(login)", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Sign Out") { releases.signOut(host) }
                }
            } else {
                SecureField("Access Token", text: $token)
                    .onSubmit(connect)
                HStack {
                    Button("Sign In", action: connect)
                        .disabled(token.isEmpty || isWorking)
                    if isWorking { ProgressView().controlSize(.small) }
                }
            }
            if let error = releases.hostErrors[host.name] {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }

            DisclosureGroup("Create a Token", isExpanded: $showsHelp) {
                Link(destination: host.tokenURL) {
                    Label("Open \(host.title)’s Token Page…", systemImage: "key")
                }
                ForEach(permissions, id: \.0) { name, value in
                    LabeledContent(name, value: value)
                }
                if host.name == "github.com" {
                    Link(destination: URL(string: "https://github.com/settings/tokens/new?description=Branches&scopes=repo")!) {
                        Label("Create a Classic Token Instead…", systemImage: "key.horizontal")
                    }
                }
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if !host.isPublic {
                Button("Remove Server", systemImage: "trash", role: .destructive) { releases.removeHost(host) }
            }
        } header: {
            Text(host.isPublic ? host.title : "\(host.title) — \(host.kind.title)")
        }
    }

    private var permissions: [(String, String)] {
        switch host.kind {
        case .github:
            return host.name == "github.com"
                ? [("Metadata", "Read-only"), ("Contents", "Read and write"), ("Issues", "Read and write"), ("Pull requests", "Read-only")]
                : [("Scope", "repo")]
        case .gitlab:
            return [("Scope", "api")]
        case .gitea:
            return [("user", "Read"), ("repository", "Read and write"), ("issue", "Read and write")]
        }
    }

    private var note: String {
        let access = "Write access is for tags, branches and issues. A read-only token still shows everything."
        switch host.kind {
        case .github:
            return host.name == "github.com"
                ? "The first link fills in these permissions; GitHub adds Metadata by itself. A fine-grained token covers one owner; a classic token with the “repo” scope also reaches organizations. " + access
                : access
        case .gitlab:
            return "The link fills in the name and scope. For read-only access, choose read_api instead. " + access
        case .gitea:
            return "Under Generate New Token, set these permissions. " + access
        }
    }

    private func connect() {
        let value = token
        isWorking = true
        Task {
            await releases.connect(host, token: value)
            if releases.login(for: host) != nil {
                token = ""
                await onSignedIn()
            }
            isWorking = false
        }
    }
}

/// Optional App Store Connect API key, kept in the Keychain.
struct AppStoreConnectSettingsView: View {
    let releases: ReleaseStore
    let onSaved: () async -> Void

    @State private var issuerID = ""
    @State private var keyID = ""
    @State private var privateKey = ""
    @State private var keyFileName = ""
    @State private var isImporting = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if let key = releases.appStoreKey {
                LabeledContent("Key ID", value: key.keyID)
                LabeledContent("Issuer ID") {
                    Text(key.issuerID).textSelection(.enabled)
                }
                HStack {
                    Label("Connected", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Remove Key", role: .destructive) {
                        perform { try releases.removeAppStoreCredentials() }
                    }
                }
            } else {
                TextField("Issuer ID", text: $issuerID)
                TextField("Key ID", text: $keyID)
                HStack {
                    Button("Choose .p8 Key…") { isImporting = true }
                        .fileImporter(isPresented: $isImporting, allowedContentTypes: [UTType(filenameExtension: "p8") ?? .data], onCompletion: importKey)
                    Text(keyFileName).foregroundStyle(.secondary)
                    Spacer()
                    if isWorking { ProgressView().controlSize(.small) }
                    Button("Validate and Save", action: save)
                        .disabled(issuerID.isEmpty || keyID.isEmpty || privateKey.isEmpty || isWorking)
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("App Store Connect API Key")
        } footer: {
            Text("Optional. Shows your apps, their release status, sales and reviews. The key is kept in the Keychain and reaches your other devices through iCloud Keychain.")
        }

        Section {
            Link(destination: Self.integrationsURL) {
                Label("Create an API Key…", systemImage: "key")
            }
            Text("Under Team Keys, generate a key, then download its .p8 file (Apple offers it only once). The Issuer ID is shown above the list, the Key ID next to the key. Creating team keys needs the Account Holder or Admin role.")
                .foregroundStyle(.secondary)
            LabeledContent("Everything", value: "Admin")
            LabeledContent("Sales reports", value: "Finance or Sales")
            LabeledContent("Replying to reviews", value: "Customer Support or App Manager")
            LabeledContent("Versions and builds", value: "App Manager or Developer")
            Link(destination: Self.rolesURL) {
                Label("Apple’s Role Permissions", systemImage: "questionmark.circle")
            }
        } header: {
            Text("Create a Key and Choose Its Access")
        }

        if releases.hasAppStoreCredentials {
            Section {
                TextField("Vendor Number", text: Binding(
                    get: { releases.insights.vendorNumber },
                    set: { releases.insights.vendorNumber = $0 }
                ))
            } header: {
                Text("Sales Reports")
            } footer: {
                Text("Shown in App Store Connect under Payments and Financial Reports.")
            }
        }
    }

    private static let integrationsURL = URL(string: "https://appstoreconnect.apple.com/access/integrations/api")!
    private static let rolesURL = URL(string: "https://developer.apple.com/support/roles/")!

    private func importKey(_ result: Result<URL, Error>) {
        perform {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            privateKey = try String(contentsOf: url, encoding: .utf8)
            keyFileName = url.lastPathComponent
            // Apple names the file AuthKey_<Key ID>.p8.
            let name = url.deletingPathExtension().lastPathComponent
            if keyID.isEmpty, name.hasPrefix("AuthKey_") { keyID = String(name.dropFirst(8)) }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        let credentials = AppStoreCredentials(
            issuerID: issuerID.trimmingCharacters(in: .whitespacesAndNewlines),
            keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
            privateKey: privateKey
        )
        isWorking = true
        errorMessage = nil
        Task {
            do {
                try await releases.saveAppStoreCredentials(credentials)
                privateKey = ""
                keyFileName = ""
                await onSaved()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}

/// Optional key of a Google Cloud service account, kept in the Keychain.
struct GooglePlaySettingsView: View {
    let releases: ReleaseStore
    let onSaved: () async -> Void

    @State private var isImporting = false
    @State private var isWorking = false
    @State private var confirmingRemoval = false
    @State private var errorMessage: String?

    var body: some View {
        Section {
            if let account = releases.googlePlayAccount {
                LabeledContent("Service Account") {
                    Text(account).textSelection(.enabled)
                }
                Label("Connected", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else {
                HStack {
                    Button("Choose JSON Key…", systemImage: "key") { isImporting = true }
                        .disabled(isWorking)
                        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json], onCompletion: importKey)
                    if isWorking { ProgressView().controlSize(.small) }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("Google Play Developer API")
        } footer: {
            Text("Optional. Shows the released version and the review state of apps that have a Google Play channel. Branches only reads. The key is kept in the Keychain and reaches your other devices through iCloud Keychain.")
        }

        if releases.googlePlayAccount != nil {
            Section {
                Button("Remove Key", systemImage: "trash", role: .destructive) { confirmingRemoval = true }
                    .confirmationDialog("Remove the Google Play key?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                        Button("Remove Key", role: .destructive, action: remove)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The key is removed from this device and iCloud Keychain. Your channels stay, and the service account is not deleted in Google Cloud.")
                    }
            }
        }

        Section("Create a Key") {
            Link(destination: URL(string: "https://console.cloud.google.com/apis/library/androidpublisher.googleapis.com")!) {
                Label("1. Enable the Google Play Android Developer API…", systemImage: "switch.2")
            }
            Link(destination: URL(string: "https://console.cloud.google.com/iam-admin/serviceaccounts")!) {
                Label("2. Create a service account and download a JSON key…", systemImage: "key")
            }
            Link(destination: URL(string: "https://play.google.com/console/users-and-permissions")!) {
                Label("3. Invite its email address in Play Console…", systemImage: "person.badge.plus")
            }
            Text("For your apps, the permission “View app information (read-only)” should be enough. It can take a while until Google applies a new invitation.")
                .foregroundStyle(.secondary)
        }
    }

    private func importKey(_ result: Result<URL, Error>) {
        errorMessage = nil
        let credentials: GooglePlayCredentials
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Key files are a few kilobytes.
            guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 < 100_000 else { throw GooglePlayError.invalidKeyFile }
            credentials = try GooglePlayCredentials(keyFile: Data(contentsOf: url))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        isWorking = true
        Task {
            do {
                try await releases.saveGooglePlayCredentials(credentials)
                await onSaved()
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func remove() {
        do {
            try releases.removeGooglePlayCredentials()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
