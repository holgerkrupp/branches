import CloudKit
import Foundation
#if os(macOS)
import Security
#endif
import SwiftData

/// Opens the library, synced through iCloud when this build is allowed to.
@MainActor
enum CloudLibrary {
    static let containerID = "iCloud.de.holgerkrupp.gitMenu"

    private(set) static var isSynced = false

    static func open() -> LibraryDatabase? {
        let folder = URL.applicationSupportDirectory.appendingPathComponent("gitMenu", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Library.store")

        // CloudKit stops the app if the entitlement is missing, so look first.
        if isEntitled, let database = try? LibraryDatabase(configuration: ModelConfiguration(
            schema: LibraryDatabase.schema, url: url, cloudKitDatabase: .private(containerID)
        )) {
            isSynced = true
            return database
        }
        return try? LibraryDatabase(configuration: ModelConfiguration(
            schema: LibraryDatabase.schema, url: url, cloudKitDatabase: .none
        ))
    }

    private static var isEntitled: Bool {
        #if os(iOS)
        // The entitlement cannot be inspected here; every build includes it.
        return true
        #else
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil)
        else { return false }
        return (value as? [String])?.contains(containerID) == true
        #endif
    }

    static func statusDescription() async -> String {
        guard isSynced else { return "Off: this build is not set up for iCloud. Your data stays on this Mac." }
        switch try? await CKContainer(identifier: containerID).accountStatus() {
        case .available: return "On. Repositories, App Store links and groups sync with your other Macs."
        case .noAccount: return "Sign in to iCloud in System Settings to sync."
        case .restricted: return "iCloud is restricted on this Mac."
        default: return "iCloud is currently unavailable."
        }
    }
}
