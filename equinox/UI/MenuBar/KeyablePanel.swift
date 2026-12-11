import AppKit

/// Allows keyboard focus for sheets while keeping the panel non-activating for the rest of the app.
final class KeyablePanel: NSPanel {
    var onCancelOperation: (() -> Bool)?
    var onOpenSettings: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if attachedSheet == nil, modifiers == .command,
           event.charactersIgnoringModifiers == "," || event.characters(byApplyingModifiers: .command) == ",",
           let onOpenSettings {
            onOpenSettings()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if onCancelOperation?() == true {
            return
        }
        super.cancelOperation(sender)
    }
}
