import SwiftUI

extension KeyPress {
    /// Arrow events may carry hardware flags even when no shortcut modifier is held.
    var shortcutModifiers: EventModifiers { modifiers.intersection([.command, .control, .option, .shift]) }
}

enum EquinoxAccessibility {
    /// A calendar takes focus on opening so arrows work immediately, even after a mouse click.
    @MainActor static var showsKeyboardFocusOnEntry: Bool {
        let eventType = NSApp.currentEvent?.type
        return NSApp.isFullKeyboardAccessEnabled || eventType == .keyDown || eventType == .keyUp
    }

    static func onOffValue(_ isOn: Bool) -> String {
        isOn
            ? String(localized: "On", bundle: .equinox, comment: "Accessibility toggle value")
            : String(localized: "Off", bundle: .equinox, comment: "Accessibility toggle value")
    }
}

extension View {
    func settingsControlLabel(_ title: String, subtitle: String? = nil) -> some View {
        modifier(SettingsControlAccessibilityModifier(title: title, subtitle: subtitle))
    }

    func panelAccessibilityLabel(_ label: String, hint: String? = nil) -> some View {
        modifier(PanelAccessibilityModifier(label: label, hint: hint))
    }
}

private struct SettingsControlAccessibilityModifier: ViewModifier {
    let title: String
    let subtitle: String?

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(title)
            .accessibilityHint(subtitle ?? "")
    }
}

private struct PanelAccessibilityModifier: ViewModifier {
    let label: String
    let hint: String?

    func body(content: Content) -> some View {
        content
            .accessibilityLabel(label)
            .accessibilityHint(hint ?? "")
    }
}
