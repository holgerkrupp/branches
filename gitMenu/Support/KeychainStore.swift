import Foundation
import Security

/// Storage for secrets. The app uses the Keychain; previews can substitute memory.
nonisolated protocol SecretStore: Sendable {
    func read(_ account: String) -> String?
    /// An empty or `nil` value removes the item.
    func write(_ value: String?, to account: String) throws
}

nonisolated struct KeychainStore: SecretStore {
    private let service = "de.holgerkrupp.gitMenu"

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func read(_ account: String) -> String? {
        var request = query(account)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ value: String?, to account: String) throws {
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(query(account) as CFDictionary)
            try check(status == errSecItemNotFound ? errSecSuccess : status)
            return
        }

        let data: [CFString: Any] = [kSecValueData: Data(value.utf8)]
        var status = SecItemUpdate(query(account) as CFDictionary, data as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(data) { _, new in new } as CFDictionary, nil)
        }
        try check(status)
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
