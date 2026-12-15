#if os(macOS)
import SwiftUI

/// Menu entries for choosing the current state, a branch tip, a recent commit or any ref.
struct ArchitectureRevisionMenu: View {
    let repository: Repository
    let onSelect: (ArchitectureRevision) -> Void

    var body: some View {
        let current = ArchitectureRevision.current(of: repository)
        Button(current.title) { onSelect(current) }

        Menu("Branches") {
            ForEach(ArchitectureRevision.branches(of: repository)) { revision in
                Button(revision.title) { onSelect(revision) }
            }
        }

        Menu("Recent Commits") {
            ForEach(repository.commits.prefix(30)) { commit in
                let revision = ArchitectureRevision.commit(commit)
                Button(revision.title) { onSelect(revision) }
            }
        }

        Button("Other Revision…") {
            if let reference = TextInputPrompt.request(
                title: "Choose Revision",
                message: "Enter a commit hash, tag or branch name.",
                placeholder: "v1.0",
                actionTitle: "Analyze"
            ) {
                onSelect(.custom(reference))
            }
        }
    }
}
#endif
