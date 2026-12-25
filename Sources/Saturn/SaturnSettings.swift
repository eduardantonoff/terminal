import AppKit

extension Console {
    @objc func saturnSettings() {
        let store = CredentialStore.saturn
        do {
            let saved = try store.exists()
            let alert = NSAlert()
            alert.window.appearance = displayAppearance
            alert.messageText = "Saturn · OpenAI API key"
            alert.informativeText =
                saved
                ? "Saved in macOS Keychain. Paste a new key to replace it."
                : "Paste your API key to save it in macOS Keychain."
            let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 345, height: 28))
            input.placeholderString = "OpenAI API key"
            input.setAccessibilityLabel("OpenAI API key")
            input.font = displayFont(13)
            alert.accessoryView = input
            alert.window.initialFirstResponder = input
            alert.addButton(withTitle: saved ? "Replace" : "Save")
            alert.addButton(withTitle: "Cancel")
            if saved { alert.addButton(withTitle: "Remove…") }
            defer { input.stringValue = "" }
            let result = alert.runModal()
            if result == .alertThirdButtonReturn && saved {
                let confirm = NSAlert()
                confirm.messageText = "Remove the Saturn key from Keychain?"
                confirm.addButton(withTitle: "Cancel")
                confirm.addButton(withTitle: "Remove")
                if confirm.runModal() == .alertSecondButtonReturn { try SaturnSession.shared.replace(with: nil) }
            } else if result == .alertFirstButtonReturn {
                let key = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    let warning = NSAlert()
                    warning.messageText = "Enter a single API key without spaces."
                    warning.runModal()
                    return
                }
                try SaturnSession.shared.replace(with: Data(key.utf8))
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
