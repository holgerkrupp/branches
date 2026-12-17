import Foundation
import Security

/// Storage for secrets. The app uses the Keychain; previews can substitute memory.
nonisolated protocol SecretStore: Sendable {
    func read(_ account: String) -> String?
    /// An empty or `nil` value removes the item.
    func write(_ value: String?, to account: String) throws
}

/// The Keychain calls, so that tests can stand in for the real one.
nonisolated struct KeychainAPI: Sendable {
    var copy: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus = { SecItemCopyMatching($0, $1) }
    var add: @Sendable (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
    var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus = { SecItemUpdate($0, $1) }
    var delete: @Sendable (CFDictionary) -> OSStatus = { SecItemDelete($0) }
}

/// Account setup travels to the user's other devices through iCloud Keychain;
/// everything else stays on this one.
nonisolated struct KeychainStore: SecretStore {
    private let service = "de.holgerkrupp.gitMenu"
    var api = KeychainAPI()

    static func isShared(_ account: String) -> Bool {
        ["github-token", "app-store-connect", "google-play", "git-hosts", "app-store-vendor"].contains(account)
            || account.hasPrefix("git-token:")
    }

    func read(_ account: String) -> String? {
        guard Self.isShared(account) else { return value(account, shared: false) }
        if let value = value(account, shared: true) {
            // What iCloud delivered replaces what this device had saved itself.
            try? remove(account, shared: false)
            return value
        }
        guard let value = value(account, shared: false) else { return nil }
        // Saved by an earlier version: the old item goes only once the new one is stored.
        if (try? store(value, account, shared: true)) != nil { try? remove(account, shared: false) }
        return value
    }

    func write(_ value: String?, to account: String) throws {
        let isShared = Self.isShared(account)
        guard let value, !value.isEmpty else {
            if isShared { try remove(account, shared: true) }
            try remove(account, shared: false)
            return
        }
        if isShared {
            do {
                try store(value, account, shared: true)
                try? remove(account, shared: false)
                return
            } catch let error as NSError where error.code == Int(errSecMissingEntitlement) {
                // Builds without a signing team have no access to iCloud Keychain.
            }
        }
        try store(value, account, shared: false)
    }

    private func query(_ account: String, shared: Bool) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
         kSecAttrSynchronizable: shared]
    }

    private func value(_ account: String, shared: Bool) -> String? {
        var request = query(account, shared: shared)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard api.copy(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func store(_ value: String, _ account: String, shared: Bool) throws {
        let query = query(account, shared: shared)
        let data: [CFString: Any] = [kSecValueData: Data(value.utf8)]
        var status = api.update(query as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = api.add(query.merging(data) { _, new in new } as CFDictionary)
        }
        try check(status)
    }

    private func remove(_ account: String, shared: Bool) throws {
        let status = api.delete(query(account, shared: shared) as CFDictionary)
        // Nothing to remove, or no iCloud Keychain to remove it from.
        if status == errSecItemNotFound || shared && status == errSecMissingEntitlement { return }
        try check(status)
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
