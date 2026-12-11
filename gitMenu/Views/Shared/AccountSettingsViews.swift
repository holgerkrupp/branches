import SwiftUI
import UniformTypeIdentifiers

/// The GitHub token: validated, kept in the Keychain, removable.
struct GitHubAccountSettingsView: View {
    let releases: ReleaseStore
    /// Runs after signing in, to fetch the account's repositories.
    let onSignedIn: () async -> Void

    @State private var token = ""
    @State private var isWorking = false

    var body: some View {
        Section {
            if let login = releases.githubLogin {
                HStack {
                    Label("Signed in as \(login)", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button("Sign Out") { releases.signOutGitHub() }
                }
            } else {
                SecureField("Personal Access Token", text: $token)
                    .onSubmit(connect)
                HStack {
                    Button("Sign In", action: connect)
                        .disabled(token.isEmpty || isWorking)
                    if isWorking { ProgressView().controlSize(.small) }
                }
            }
            if let error = releases.githubError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        } header: {
            Text("GitHub Account")
        } footer: {
            Text("The token lists your repositories and reads their history and issues. It is kept in this device’s Keychain.")
        }

        Section {
            Link(destination: Self.fineGrainedTokenURL) {
                Label("Create a Fine-Grained Token…", systemImage: "key")
            }
            LabeledContent("Repository access", value: "All, or those you want to see")
            LabeledContent("Metadata", value: "Read-only")
            LabeledContent("Contents", value: "Read-only")
            LabeledContent("Issues", value: "Read-only")
            Link(destination: Self.classicTokenURL) {
                Label("Create a Classic Token Instead…", systemImage: "key.horizontal")
            }
        } header: {
            Text("Create a Token")
        } footer: {
            Text("The first link fills in these permissions; GitHub adds Metadata by itself. A fine-grained token covers one owner. A classic token with the “repo” scope also reaches organizations, but grants write access, which Branches does not use.")
        }
    }

    private static let fineGrainedTokenURL = URL(string: "https://github.com/settings/personal-access-tokens/new?name=Branches&description=Read-only+access+for+the+Branches+app&contents=read&issues=read")!
    private static let classicTokenURL = URL(string: "https://github.com/settings/tokens/new?description=Branches&scopes=repo")!

    private func connect() {
        let value = token
        isWorking = true
        Task {
            await releases.connectGitHub(token: value)
            if releases.githubLogin != nil {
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
            Text("Optional. Shows your apps, their release status, sales and reviews. The key is kept in this device’s Keychain.")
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
