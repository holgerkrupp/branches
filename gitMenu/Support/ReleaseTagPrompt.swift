#if os(macOS)
import AppKit

/// Asks for a tag name: typed freely, or picked from recent App Store submissions.
@MainActor
enum ReleaseTagPrompt {
    private final class Delegate: NSObject, NSComboBoxDelegate {
        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard let comboBox = notification.object as? NSComboBox, comboBox.indexOfSelectedItem >= 0,
                  let item = comboBox.itemObjectValue(at: comboBox.indexOfSelectedItem) as? String else { return }
            // The field is filled after this call; keep only the tag name.
            DispatchQueue.main.async { comboBox.stringValue = ReleaseTagPrompt.tagName(in: item) }
        }
    }

    /// Tag names cannot contain spaces, so anything after one is description.
    static func tagName(in text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
    }

    static func request(
        commit: String,
        suggestions: [ReleaseTagSuggestion],
        existingTags: Set<String>,
        canPush: Bool
    ) -> (name: String, push: Bool)? {
        let alert = NSAlert()
        alert.messageText = "Tag Commit \(commit.prefix(7))"
        alert.informativeText = suggestions.isEmpty
            ? "Enter a tag name, for example v1.0. Link the repository to an App Store app to pick from its submissions."
            : "Enter a tag name or choose an App Store submission."
        alert.addButton(withTitle: "Add Tag")
        alert.addButton(withTitle: "Cancel")

        let comboBox = NSComboBox(frame: NSRect(x: 0, y: canPush ? 28 : 0, width: 390, height: 26))
        comboBox.placeholderString = "v1.0"
        comboBox.completes = false
        for suggestion in suggestions {
            let used = existingTags.contains(suggestion.tag) ? " (tag exists)" : ""
            comboBox.addItem(withObjectValue: "\(suggestion.tag)  —  \(suggestion.detail)\(used)")
        }
        let delegate = Delegate()
        comboBox.delegate = delegate

        let pushButton = NSButton(checkboxWithTitle: "Push tag to the remote", target: nil, action: nil)
        pushButton.frame = NSRect(x: 0, y: 0, width: 390, height: 20)

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 390, height: canPush ? 54 : 26))
        accessory.addSubview(comboBox)
        if canPush { accessory.addSubview(pushButton) }
        alert.accessoryView = accessory

        NSApp.activate()
        alert.window.initialFirstResponder = comboBox

        let response = withExtendedLifetime(delegate) { alert.runModal() }
        let name = tagName(in: comboBox.stringValue)
        guard response == .alertFirstButtonReturn, !name.isEmpty else { return nil }
        return (name, canPush && pushButton.state == .on)
    }
}
#endif
