#if os(macOS)
import AppKit
import SwiftUI

/// Access for agents such as Claude Code through the Model Context Protocol.
struct AgentSettingsView: View {
    @Bindable var controller: MCPController

    @State private var confirmsNewToken = false

    var body: some View {
        Section {
            Toggle("Allow Agents on This Mac to Connect", isOn: $controller.isEnabled)
            if controller.isEnabled {
                LabeledContent("Status") { status }
                LabeledContent("Address") {
                    Text(verbatim: controller.address).textSelection(.enabled)
                }
            }
        } header: {
            Text("MCP Server")
        } footer: {
            Text("A connected agent can read your repositories, commits, plans, issues, release status and reviews, and may send them to its provider. Hidden items and your tokens and keys are never shared. Available while Branches is running.")
        }

        Section {
            Toggle("Edit To-Do Lists and Plan Notes", isOn: $controller.editsPlans)
            Toggle("Create, Comment On and Close Issues", isOn: $controller.writesIssues)
        } header: {
            Text("Allow Changes")
        } footer: {
            Text("Issue changes are published on the Git server with your account. Agents can never commit, push, merge or delete branches.")
        }
        .disabled(!controller.isEnabled)

        if controller.isEnabled {
            Section {
                HStack {
                    Button("Copy Claude Code Command") { copy(controller.claudeCommand) }
                    Button("Copy Token") { copy(controller.token) }
                    Spacer()
                    Button("New Token…") { confirmsNewToken = true }
                }
            } header: {
                Text("Connect")
            } footer: {
                Text("Other clients need the address and the header “Authorization: Bearer” followed by the token.")
            }
            .confirmationDialog("Replace the access token?", isPresented: $confirmsNewToken) {
                Button("Replace Token", role: .destructive) { controller.replaceToken() }
            } message: {
                Text("Connected agents lose access until you give them the new one.")
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch controller.status {
        case .off: Text("Off")
        case .starting: Text("Starting…")
        case .running: Label("Running", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func copy(_ text: String?) {
        guard let text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        // Keeps clipboard managers from storing the token.
        NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}
#endif
