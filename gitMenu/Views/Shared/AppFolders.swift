import SwiftUI

/// The apps list: released apps first, then a folder for apps still waiting for their
/// first release and one for hidden apps.
struct AppFolders<Row: View>: View {
    let releases: ReleaseStore
    let apps: [AppStoreApp]
    /// Matches inside a closed folder would be missed.
    let isSearching: Bool
    @ViewBuilder let row: (AppStoreApp) -> Row

    @AppStorage("showsNewApps") private var showsNew = true
    @AppStorage("showsHiddenApps") private var showsHidden = false

    var body: some View {
        let hidden = apps.filter { releases.isAppHidden($0.id) }
        let visible = apps.filter { !releases.isAppHidden($0.id) }
        ForEach(visible.filter { !releases.isUnreleased($0.id) }, content: row)
        folder("New Apps", "folder.badge.plus", visible.filter { releases.isUnreleased($0.id) }, isExpanded: $showsNew)
        folder("Hidden", "folder", hidden, isExpanded: $showsHidden)
    }

    @ViewBuilder
    private func folder(_ title: String, _ symbol: String, _ members: [AppStoreApp], isExpanded: Binding<Bool>) -> some View {
        if !members.isEmpty {
            DisclosureGroup(isExpanded: Binding(
                get: { isSearching || isExpanded.wrappedValue },
                set: { isExpanded.wrappedValue = $0 }
            )) {
                ForEach(members, content: row)
            } label: {
                Label(title, systemImage: symbol)
                    .badge(members.count)
                    .selectionDisabled()
            }
        }
    }
}
