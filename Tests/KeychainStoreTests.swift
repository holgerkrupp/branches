import Foundation
import Security
import XCTest
@testable import KeychainStorage

/// Keeps items by account and whether they sync, like the real Keychain does.
private final class FakeKeychain: @unchecked Sendable {
    var items: [String: Data] = [:]
    var hasICloud = true

    static func key(_ account: String, shared: Bool) -> String { (shared ? "shared:" : "local:") + account }

    private func key(_ query: CFDictionary) -> (key: String, shared: Bool) {
        let query = query as NSDictionary
        let shared = query[kSecAttrSynchronizable] as! Bool
        return (Self.key(query[kSecAttrAccount] as! String, shared: shared), shared)
    }

    var api: KeychainAPI {
        KeychainAPI(
            copy: { query, result in
                let item = self.key(query)
                if item.shared && !self.hasICloud { return errSecMissingEntitlement }
                guard let data = self.items[item.key] else { return errSecItemNotFound }
                result.pointee = data as CFData
                return errSecSuccess
            },
            add: { attributes in
                let item = self.key(attributes)
                if item.shared && !self.hasICloud { return errSecMissingEntitlement }
                self.items[item.key] = (attributes as NSDictionary)[kSecValueData] as? Data
                return errSecSuccess
            },
            update: { query, attributes in
                let item = self.key(query)
                if item.shared && !self.hasICloud { return errSecMissingEntitlement }
                guard self.items[item.key] != nil else { return errSecItemNotFound }
                self.items[item.key] = (attributes as NSDictionary)[kSecValueData] as? Data
                return errSecSuccess
            },
            delete: { query in
                let item = self.key(query)
                if item.shared && !self.hasICloud { return errSecMissingEntitlement }
                return self.items.removeValue(forKey: item.key) == nil ? errSecItemNotFound : errSecSuccess
            })
    }
}

final class KeychainStoreTests: XCTestCase {
    private let keychain = FakeKeychain()
    private var store: KeychainStore { KeychainStore(api: keychain.api) }

    private func stored(_ account: String, shared: Bool) -> String? {
        keychain.items[FakeKeychain.key(account, shared: shared)].map { String(decoding: $0, as: UTF8.self) }
    }

    func testAccountTokensSyncAndOthersStayHere() throws {
        try store.write("a", to: "git-token:gitlab.com")
        try store.write("b", to: "mcp-token")
        XCTAssertEqual(stored("git-token:gitlab.com", shared: true), "a")
        XCTAssertNil(stored("git-token:gitlab.com", shared: false))
        XCTAssertEqual(stored("mcp-token", shared: false), "b")
        XCTAssertNil(stored("mcp-token", shared: true))
    }

    func testEarlierItemMovesOnFirstRead() {
        keychain.items[FakeKeychain.key("github-token", shared: false)] = Data("old".utf8)
        XCTAssertEqual(store.read("github-token"), "old")
        XCTAssertEqual(stored("github-token", shared: true), "old")
        XCTAssertNil(stored("github-token", shared: false))
    }

    func testSyncedItemWinsOverLocalOne() {
        keychain.items[FakeKeychain.key("github-token", shared: false)] = Data("old".utf8)
        keychain.items[FakeKeychain.key("github-token", shared: true)] = Data("new".utf8)
        XCTAssertEqual(store.read("github-token"), "new")
        XCTAssertNil(stored("github-token", shared: false))
    }

    func testWithoutICloudKeychainNothingIsLost() throws {
        keychain.hasICloud = false
        keychain.items[FakeKeychain.key("github-token", shared: false)] = Data("old".utf8)
        XCTAssertEqual(store.read("github-token"), "old")
        XCTAssertEqual(stored("github-token", shared: false), "old")
        try store.write("new", to: "github-token")
        XCTAssertEqual(store.read("github-token"), "new")
        try store.write(nil, to: "github-token")
        XCTAssertNil(store.read("github-token"))
    }

    func testRemovingClearsBoth() throws {
        keychain.items[FakeKeychain.key("app-store-connect", shared: false)] = Data("x".utf8)
        keychain.items[FakeKeychain.key("app-store-connect", shared: true)] = Data("y".utf8)
        try store.write(nil, to: "app-store-connect")
        XCTAssertTrue(keychain.items.isEmpty)
    }
}
