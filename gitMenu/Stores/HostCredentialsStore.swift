import Observation
import Foundation

@MainActor
@Observable
final class HostCredentialsStore {
    var accounts: [GitHostAccount] {
        didSet {
            storeTokens(replacing: oldValue)
            persist()
        }
    }

    private(set) var persistedData: Data {
        didSet { UserDefaults.standard.set(persistedData, forKey: "gitHostAccounts") }
    }

    @ObservationIgnored private let secrets: any SecretStore
    /// Set when the Keychain refused a token, so the old data is not overwritten.
    @ObservationIgnored private var keepsLegacyData = false

    init(persistedData: Data = Data(), secrets: any SecretStore = KeychainStore()) {
        self.secrets = secrets
        self.persistedData = persistedData
        if let decodedAccounts = try? JSONDecoder().decode([GitHostAccount].self, from: persistedData),
           !decodedAccounts.isEmpty {
            self.accounts = decodedAccounts
            loadTokens()
        } else {
            self.accounts = Self.defaultAccounts
            persist()
        }
    }

    func binding(for id: GitHostAccount.ID) -> GitHostAccount? {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        return accounts[index]
    }

    func update(_ account: GitHostAccount) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else {
            return
        }

        accounts[index] = account
    }

    func addCustomHost() {
        accounts.append(
            GitHostAccount(
                kind: .custom,
                hostURL: "",
                note: "Self-hosted Forgejo, Gitea, Bitbucket Server, or another Git provider."
            )
        )
    }

    func remove(_ accountID: GitHostAccount.ID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else {
            return
        }

        guard accounts[index].kind == .custom else {
            return
        }

        accounts.remove(at: index)
    }

    private static func secretName(_ account: GitHostAccount) -> String { "host-token-\(account.id.uuidString)" }

    /// Reads tokens from the Keychain and moves any still stored in user defaults there.
    private func loadTokens() {
        var loaded = accounts
        for index in loaded.indices {
            let account = loaded[index]
            if account.token.isEmpty {
                loaded[index].token = secrets.read(Self.secretName(account)) ?? ""
            } else {
                // The GitHub connection has its own Keychain item.
                let name = account.kind == .github ? "github-token" : Self.secretName(account)
                do { try secrets.write(account.token, to: name) } catch { keepsLegacyData = true }
            }
        }
        accounts = loaded
        persist()
    }

    private func storeTokens(replacing old: [GitHostAccount]) {
        guard !keepsLegacyData else { return }
        let previous = Dictionary(old.map { ($0.id, $0.token) }, uniquingKeysWith: { first, _ in first })
        for account in accounts where previous[account.id] != account.token {
            try? secrets.write(account.token, to: Self.secretName(account))
        }
        for account in old where !accounts.contains(where: { $0.id == account.id }) {
            try? secrets.write(nil, to: Self.secretName(account))
        }
    }

    private func persist() {
        guard !keepsLegacyData else { return }
        persistedData = (try? JSONEncoder().encode(accounts)) ?? Data()
    }

    private static let defaultAccounts: [GitHostAccount] = [
        GitHostAccount(
            kind: .github,
            hostURL: GitHostAccount.Kind.github.defaultURL,
            note: "Use a personal access token with repo read access."
        ),
        GitHostAccount(
            kind: .gitlab,
            hostURL: GitHostAccount.Kind.gitlab.defaultURL,
            note: "Use a personal or group access token for your GitLab instance."
        ),
        GitHostAccount(
            kind: .codeberg,
            hostURL: GitHostAccount.Kind.codeberg.defaultURL,
            note: "Use an access token with repository read permissions."
        )
    ]
}
