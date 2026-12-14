import SwiftUI
import UniformTypeIdentifiers

/// The GitHub token: validated, kept in the Keychain, removable.
struct GitHubAccountSettingsView: View {
    let store: GitMenuStore

    @State private var token = ""
    @State private var isWorking = false

    var body: some View {
        let releases = store.releases

        GroupBox("GitHub") {
            VStack(alignment: .leading, spacing: 8) {
                if let login = releases.githubLogin {
                    HStack {
                        Label("Signed in as \(login)", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Sign Out") { releases.signOutGitHub() }
                    }
                } else {
                    Text("A personal access token with read access lists your repositories and their fork and archive state.")
                        .foregroundStyle(.secondary)
                    HStack {
                        SecureField("Personal access token", text: $token)
                            .onSubmit(connect)
                        Button("Sign In", action: connect)
                            .disabled(token.isEmpty || isWorking)
                        if isWorking { ProgressView().controlSize(.small) }
                    }
                }
                if let error = releases.githubError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private func connect() {
        let value = token
        isWorking = true
        Task {
            await store.releases.connectGitHub(token: value)
            if store.releases.githubLogin != nil {
                token = ""
                await store.releases.refreshGitHub(store.repositories)
            }
            isWorking = false
        }
    }
}

/// Optional App Store Connect API key, kept in the Keychain.
struct AppStoreConnectSettingsView: View {
    let store: GitMenuStore

    @State private var vendor = ""
    @State private var issuerID = ""
    @State private var keyID = ""
    @State private var privateKey = ""
    @State private var keyFileName = ""
    @State private var isImporting = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        let releases = store.releases

        GroupBox("App Store Connect (Optional)") {
            VStack(alignment: .leading, spacing: 8) {
                if let key = releases.appStoreKey {
                    HStack {
                        TextField("Sales and Trends vendor number", text: $vendor)
                        Button("Save Vendor") { releases.setReportingVendor(vendor) }
                            .disabled(vendor == releases.reportingVendor)
                    }
                    .onChange(of: key.issuerID, initial: true) { vendor = releases.reportingVendor }
                    HStack {
                        Label("Key \(key.keyID) · Issuer \(key.issuerID)", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Remove Key") {
                            perform { try releases.removeAppStoreCredentials() }
                        }
                    }
                } else {
                    Text("Shows release status for repositories you link to an app.")
                        .foregroundStyle(.secondary)
                    TextField("Issuer ID", text: $issuerID)
                    TextField("Key ID", text: $keyID)
                    HStack {
                        Button("Choose .p8 Key…") { isImporting = true }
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [UTType(filenameExtension: "p8") ?? .data]) { result in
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
                try await store.releases.saveAppStoreCredentials(credentials)
                privateKey = ""
                keyFileName = ""
                await store.releases.synchronize(store.visibleRepositories)
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
